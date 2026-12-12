import Darwin
import Foundation
import Synchronization

/// Each invocation owns a POSIX process group, including children created by
/// shell wrappers. Blocking pipe and waitpid operations use dispatch threads,
/// while Swift tasks suspend. Mutex protects spawn/cancel/exit races.
enum ManagedSubprocess {
    private final class Job: Sendable {
        struct State {
            var pid: pid_t?
            var cancelled = false
            var timedOut = false
            var cleanup: Task<Void, Never>?
        }
        let state = Mutex(State())

        func stop(timedOut: Bool = false) {
            state.withLock { value in
                if timedOut { value.timedOut = true } else { value.cancelled = true }
                guard let pid = value.pid, value.cleanup == nil else { return }
                kill(-pid, SIGTERM)
                value.cleanup = Task.detached {
                    try? await Task.sleep(for: .milliseconds(500))
                    self.state.withLock { value in
                        if value.pid == pid { kill(-pid, SIGKILL) }
                    }
                }
            }
        }
    }

    static func run(
        executable: String, arguments: [String], workingDirectory: String?,
        environment: [String: String]?, stdinData: Data?, timeoutSeconds: Double,
        retainOutput: Bool = true,
        onStdoutLine: (@Sendable (String) -> Void)? = nil,
        onStderrLine: (@Sendable (String) -> Void)? = nil
    ) async -> (status: Int32, stdout: String, stderr: String) {
        let job = Job()
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return (-1, "", "Cancelled") }
            let output = Pipe()
            let errors = Pipe()
            let input = stdinData == nil ? nil : Pipe()
            // A tool can exit before consuming its prompt. Suppress SIGPIPE
            // on this descriptor so FileHandle reports EPIPE instead of
            // terminating the whole application (no global signal changes).
            if let input {
                guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
                    return (-1, "", "无法配置工具输入管道")
                }
            }
            var actions: posix_spawn_file_actions_t?
            var attributes: posix_spawnattr_t?
            guard posix_spawn_file_actions_init(&actions) == 0 else {
                return (-1, "", "无法初始化进程")
            }
            defer { posix_spawn_file_actions_destroy(&actions) }
            guard posix_spawnattr_init(&attributes) == 0 else {
                return (-1, "", "无法初始化进程属性")
            }
            defer { posix_spawnattr_destroy(&attributes) }
            var setupStatus: Int32 = 0
            func check(_ status: Int32) { if setupStatus == 0 { setupStatus = status } }
            // Concurrent jobs must not inherit each other's pipe writers:
            // otherwise an unrelated child can prevent stdin EOF forever.
            check(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)))
            // pgroup=0 creates a new group whose identifier is the child's pid.
            check(posix_spawnattr_setpgroup(&attributes, 0))
            if let workingDirectory {
                check(posix_spawn_file_actions_addchdir_np(&actions, workingDirectory))
            }
            check(posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, STDOUT_FILENO))
            check(posix_spawn_file_actions_adddup2(&actions, errors.fileHandleForWriting.fileDescriptor, STDERR_FILENO))
            if let input {
                check(posix_spawn_file_actions_adddup2(&actions, input.fileHandleForReading.fileDescriptor, STDIN_FILENO))
            } else {
                check(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
            }
            var handles = [output.fileHandleForReading, output.fileHandleForWriting,
                           errors.fileHandleForReading, errors.fileHandleForWriting]
            if let input { handles += [input.fileHandleForReading, input.fileHandleForWriting] }
            for handle in handles {
                check(posix_spawn_file_actions_addclose(&actions, handle.fileDescriptor))
            }
            guard setupStatus == 0 else { return (-1, "", String(cString: strerror(setupStatus))) }

            let argv = ([executable] + arguments).map { strdup($0) } + [nil]
            let env = (environment ?? ProcessInfo.processInfo.environment)
                .map { strdup("\($0.key)=\($0.value)") } + [nil]
            defer {
                for pointer in argv + env { if let pointer { free(pointer) } }
            }
            var pid: pid_t = 0
            let launchStatus = job.state.withLock { state -> Int32 in
                guard !state.cancelled else { return ECANCELED }
                let result = argv.withUnsafeBufferPointer { argvBuffer in
                    env.withUnsafeBufferPointer { envBuffer in
                        posix_spawn(&pid, executable, &actions, &attributes,
                                    argvBuffer.baseAddress!, envBuffer.baseAddress!)
                    }
                }
                if result == 0 { state.pid = pid }
                return result
            }
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            try? input?.fileHandleForReading.close()
            guard launchStatus == 0 else {
                handles.forEach { try? $0.close() }
                return (-1, "", String(cString: strerror(launchStatus)))
            }
            let launchedPID = pid
            async let outData = read(output.fileHandleForReading, retainOutput: retainOutput, onLine: onStdoutLine)
            async let errData = read(errors.fileHandleForReading, retainOutput: retainOutput, onLine: onStderrLine)
            if let input, let stdinData {
                DispatchQueue.global(qos: .utility).async {
                    try? input.fileHandleForWriting.write(contentsOf: stdinData)
                    try? input.fileHandleForWriting.close()
                }
            }
            let timeout = Task {
                guard timeoutSeconds > 0 else { return }
                do { try await Task.sleep(for: .seconds(timeoutSeconds)) }
                catch { return }
                job.stop(timedOut: true)
            }
            let status: Int32 = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    var waitStatus: Int32 = 0
                    var result: pid_t
                    repeat { result = waitpid(launchedPID, &waitStatus, 0) }
                    while result == -1 && errno == EINTR
                    let exitStatus: Int32 = result == -1 ? -1 :
                        ((waitStatus & 0x7f) == 0 ? (waitStatus >> 8) & 0xff : 128 + (waitStatus & 0x7f))
                    continuation.resume(returning: exitStatus)
                }
            }
            let stdout = String(data: await outData, encoding: .utf8) ?? ""
            let stderr = String(data: await errData, encoding: .utf8) ?? ""
            timeout.cancel()
            // A wrapper may exit and close its pipes while a TERM-ignoring
            // descendant continues with redirected output. Keep group ownership
            // until escalation finishes, even when there is no more pipe data.
            let cleanup = job.state.withLock { state -> Task<Void, Never>? in
                if state.cleanup == nil { state.pid = nil }
                return state.cleanup
            }
            await cleanup?.value
            let result = job.state.withLock { state -> (Int32, String, String) in
                state.pid = nil
                if state.timedOut { return (-2, stdout, "执行超时。\n" + stderr) }
                if state.cancelled { return (-1, stdout, "Cancelled\n" + stderr) }
                return (status, stdout, stderr)
            }
            return result
        } onCancel: {
            job.stop()
        }
    }

    private static func read(_ handle: FileHandle, retainOutput: Bool, onLine: (@Sendable (String) -> Void)?) async -> Data {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var data = Data()
                var buffer = Data()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    if retainOutput { data.append(chunk) }
                    if let onLine {
                        buffer.append(chunk)
                        while let newline = buffer.firstIndex(of: 10) {
                            onLine(String(decoding: buffer.prefix(upTo: newline), as: UTF8.self))
                            buffer.removeSubrange(buffer.startIndex...newline)
                        }
                    }
                }
                if let onLine, !buffer.isEmpty { onLine(String(decoding: buffer, as: UTF8.self)) }
                try? handle.close()
                continuation.resume(returning: data)
            }
        }
    }
}
