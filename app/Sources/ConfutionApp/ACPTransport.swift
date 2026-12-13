import Darwin
import Foundation
import Synchronization

/// Owns an ACP process group and its descriptors. Pipes are polled on dispatch
/// threads on private queues (never the shared utility pool); Swift actors only suspend. State, including stop/spawn/exit races,
/// is protected by Mutex, and each descriptor has exactly one owning queue.
final class ACPTransport: Sendable {
    private struct State {
        var stopping = false
        var stopDeadline: ContinuousClock.Instant?
        var queuedBytes = 0
        var cleanup: Task<Void, Never>?
        var completion: Task<Void, Never>?
    }
    private let state = Mutex(State())
    private let inputQueue = DispatchQueue(label: "confution.acp.stdin", qos: .utility)
    private let pid: pid_t
    private let input: FileHandle
    let stdout: AsyncStream<String>
    let stderr: AsyncStream<String>

    init(executable: String, arguments: [String], cwd: String, environment: [String: String]) throws {
        let incoming = Pipe(), outgoing = Pipe(), errors = Pipe()
        let handles = [incoming.fileHandleForReading, incoming.fileHandleForWriting,
                       outgoing.fileHandleForReading, outgoing.fileHandleForWriting,
                       errors.fileHandleForReading, errors.fileHandleForWriting]
        var launched = false
        defer { if !launched { handles.forEach { try? $0.close() } } }
        let descriptor = incoming.fileHandleForWriting.fileDescriptor
        guard fcntl(descriptor, F_SETNOSIGPIPE, 1) != -1,
              fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK) != -1 else {
            throw ACPError.processEnded
        }
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw ACPError.processEnded }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw ACPError.processEnded }
        defer { posix_spawnattr_destroy(&attributes) }
        var status: Int32 = 0
        func check(_ value: Int32) { if status == 0 { status = value } }
        check(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)))
        check(posix_spawnattr_setpgroup(&attributes, 0))
        check(posix_spawn_file_actions_addchdir_np(&actions, cwd))
        check(posix_spawn_file_actions_adddup2(&actions, incoming.fileHandleForReading.fileDescriptor, STDIN_FILENO))
        check(posix_spawn_file_actions_adddup2(&actions, outgoing.fileHandleForWriting.fileDescriptor, STDOUT_FILENO))
        check(posix_spawn_file_actions_adddup2(&actions, errors.fileHandleForWriting.fileDescriptor, STDERR_FILENO))
        for handle in handles { check(posix_spawn_file_actions_addclose(&actions, handle.fileDescriptor)) }
        guard status == 0 else { throw ACPError.rpcError(message: String(cString: strerror(status))) }
        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let env = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for pointer in argv + env { if let pointer { free(pointer) } } }
        var child: pid_t = 0
        status = argv.withUnsafeBufferPointer { argv in
            env.withUnsafeBufferPointer { env in
                posix_spawn(&child, executable, &actions, &attributes, argv.baseAddress!, env.baseAddress!)
            }
        }
        guard status == 0 else { throw ACPError.rpcError(message: String(cString: strerror(status))) }
        launched = true
        pid = child
        input = incoming.fileHandleForWriting
        try? incoming.fileHandleForReading.close()
        try? outgoing.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()
        let (outputStream, outputContinuation) = AsyncStream<String>.makeStream()
        let (errorStream, errorContinuation) = AsyncStream<String>.makeStream()
        stdout = outputStream
        stderr = errorStream
        let outputReader = read(outgoing.fileHandleForReading, into: outputContinuation)
        let errorReader = read(errors.fileHandleForReading, into: errorContinuation)
        let launchedPID = child
        let completion = Task.detached { [self] in
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue(label: "confution.acp.wait", qos: .utility).async {
                    var status: Int32 = 0
                    while waitpid(launchedPID, &status, 0) == -1, errno == EINTR {}
                    continuation.resume()
                }
            }
            // A wrapper may exit while its child keeps running or owns a pipe.
            stop()
            let cleanup = state.withLock { $0.cleanup }
            await cleanup?.value
            await finishInput()
            await outputReader.value
            await errorReader.value
        }
        state.withLock { $0.completion = completion }
    }

    func write(_ data: Data) async throws {
        try Task.checkCancellation()
        // Bound queued protocol input as well as observing OS pipe backpressure.
        let accepted = state.withLock { state in
            guard !state.stopping, data.count <= 32 * 1024 * 1024 - state.queuedBytes else { return false }
            state.queuedBytes += data.count
            return true
        }
        guard accepted else { throw ACPError.rpcError(message: "智能体输入已关闭或超过 32 MiB 队列上限") }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                inputQueue.async { [self] in
                    defer { state.withLock { $0.queuedBytes -= data.count } }
                    do {
                        try data.withUnsafeBytes { buffer in
                            var offset = 0
                            while offset < buffer.count {
                                guard !state.withLock({ $0.stopping }) else { throw CancellationError() }
                                var descriptor = pollfd(fd: input.fileDescriptor, events: Int16(POLLOUT), revents: 0)
                                let ready = poll(&descriptor, 1, 50)
                                if ready == 0 { continue }
                                if ready < 0, errno == EINTR { continue }
                                guard ready > 0 else { throw ACPError.processEnded }
                                let count = Darwin.write(input.fileDescriptor, buffer.baseAddress!.advanced(by: offset), min(buffer.count - offset, 64 * 1024))
                                if count < 0, errno == EAGAIN || errno == EINTR { continue }
                                guard count > 0 else { throw ACPError.processEnded }
                                offset += count
                            }
                        }
                        continuation.resume()
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: { self.stop() }
    }

    func stop() {
        state.withLock { state in
            guard !state.stopping else { return }
            state.stopping = true
            state.stopDeadline = .now.advanced(by: .seconds(1))
            kill(-pid, SIGTERM)
            state.cleanup = Task.detached { [pid] in
                try? await Task.sleep(for: .milliseconds(500))
                kill(-pid, SIGKILL)
            }
        }
    }

    func shutdown() async {
        stop()
        await waitForExit()
    }

    func waitForExit() async {
        let completion = state.withLock { $0.completion }
        await completion?.value
    }

    private func finishInput() async {
        await withCheckedContinuation { continuation in
            inputQueue.async { [input] in
                try? input.close()
                continuation.resume()
            }
        }
    }

    private func read(_ handle: FileHandle, into stream: AsyncStream<String>.Continuation) -> Task<Void, Never> {
        Task.detached { [self] in
            await withCheckedContinuation { continuation in
                DispatchQueue(label: "confution.acp.reader", qos: .utility).async { [self] in
                    defer { try? handle.close(); stream.finish(); continuation.resume() }
                    var buffer = Data()
                    var bytes = [UInt8](repeating: 0, count: 16_384)
                    while true {
                        if state.withLock({ $0.stopDeadline.map { .now >= $0 } ?? false }) { break }
                        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
                        let ready = poll(&descriptor, 1, 50)
                        if ready == 0 { continue }
                        if ready < 0 { if errno == EINTR { continue }; break }
                        let count = Darwin.read(handle.fileDescriptor, &bytes, bytes.count)
                        if count <= 0 { if count < 0 && errno == EINTR { continue }; break }
                        buffer.append(contentsOf: bytes.prefix(count))
                        while let newline = buffer.firstIndex(of: 10) {
                            stream.yield(String(decoding: buffer.prefix(upTo: newline), as: UTF8.self))
                            buffer.removeSubrange(buffer.startIndex...newline)
                        }
                    }
                    if !buffer.isEmpty { stream.yield(String(decoding: buffer, as: UTF8.self)) }
                }
            }
        }
    }
}
