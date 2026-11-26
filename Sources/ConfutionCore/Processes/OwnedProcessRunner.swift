import Foundation
import Darwin

public enum OwnedProcessError: Error, Sendable { case unavailable, ioFailure, outputLimit, timedOut, invalidConfiguration }

public struct OwnedProcessResult: Sendable {
    public let output: Data
    public let exitCode: Int32
}

/// Owns spawn, signaling and waitpid on one task. No Foundation Process reaper
/// can release the PID between the ownership check and a cancellation signal.
/// Optional group isolation also signals members before reaping the leader.
/// Processes that leave the group are not owned; this is not a sandbox.
public enum OwnedProcessRunner {
    /// ESRCH means no group remains. EPERM is deliberately indeterminate:
    /// Darwin may report it for zombie-only groups as well as permission denial.
    static func checkGroupSignal(result: Int32, error: Int32) throws {
        guard result == 0 || (result == -1 && error == ESRCH) else { throw OwnedProcessError.ioFailure }
    }

    public static func run(executable: URL, arguments: [String], directory: URL,
                           environment: [String: String] = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"],
                           maxOutputBytes: Int = 16_777_216, timeout: Duration = .seconds(15),
                           isolateProcessGroup: Bool = false) async throws -> OwnedProcessResult {
        try Task.checkCancellation()
        guard executable.isFileURL, directory.isFileURL, maxOutputBytes > 0, timeout > .zero,
              !executable.path.contains("\0"), !directory.path.contains("\0"),
              arguments.allSatisfy({ !$0.contains("\0") }),
              environment.allSatisfy({ !$0.key.isEmpty && !$0.key.contains("=") && !$0.key.contains("\0") && !$0.value.contains("\0") }) else {
            throw OwnedProcessError.invalidConfiguration
        }
        var descriptors: [Int32] = [-1, -1]
        guard pipe(&descriptors) == 0 else { throw OwnedProcessError.ioFailure }
        // The host may have closed stdin/stdout/stderr. Spawn actions must not
        // accidentally close a newly redirected standard descriptor.
        let input = fcntl(descriptors[0], F_DUPFD_CLOEXEC, 3)
        let output = fcntl(descriptors[1], F_DUPFD_CLOEXEC, 3)
        close(descriptors[0]); close(descriptors[1])
        guard input >= 0, output >= 0 else {
            if input >= 0 { close(input) }
            if output >= 0 { close(output) }
            throw OwnedProcessError.ioFailure
        }
        var outputOpen = true
        defer { close(input); if outputOpen { close(output) } }
        guard fcntl(input, F_SETFD, FD_CLOEXEC) == 0, fcntl(output, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(input, F_SETFL, O_NONBLOCK) == 0 else { throw OwnedProcessError.ioFailure }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw OwnedProcessError.unavailable }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_addclose(&actions, input) == 0,
              posix_spawn_file_actions_addclose(&actions, output) == 0,
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0,
              posix_spawn_file_actions_addchdir_np(&actions, directory.path) == 0 else { throw OwnedProcessError.unavailable }

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { throw OwnedProcessError.unavailable }
        defer { posix_spawnattr_destroy(&attributes) }
        let flags = Int16(POSIX_SPAWN_CLOEXEC_DEFAULT) | (isolateProcessGroup ? Int16(POSIX_SPAWN_SETPGROUP) : 0)
        guard posix_spawnattr_setflags(&attributes, flags) == 0 else { throw OwnedProcessError.unavailable }
        if isolateProcessGroup {
            guard posix_spawnattr_setpgroup(&attributes, 0) == 0 else { throw OwnedProcessError.unavailable }
        }
        let argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
        let env = environment.sorted(by: { $0.key < $1.key }).map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for pointer in argv + env { if let pointer { free(pointer) } } }
        var pid: pid_t = 0
        let code = argv.withUnsafeBufferPointer { args in
            env.withUnsafeBufferPointer { vars in
                posix_spawn(&pid, executable.path, &actions, &attributes, args.baseAddress!, vars.baseAddress!)
            }
        }
        guard code == 0 else { throw OwnedProcessError.unavailable }
        close(output); outputOpen = false
        var reaped = false
        defer {
            if !reaped {
                // An exited but unreaped child still reserves its PID. No await
                // and no other reaper occur between this signal and waitpid.
                kill(isolateProcessGroup ? -pid : pid, SIGKILL)
                if isolateProcessGroup { kill(pid, SIGKILL) }
                var status: Int32 = 0
                while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            }
        }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        var exitCode: Int32?
        while true {
            try Task.checkCancellation()
            if ContinuousClock.now >= deadline { throw OwnedProcessError.timedOut }
            let count = buffer.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
            if count > 0 {
                guard count <= maxOutputBytes, data.count <= maxOutputBytes - count else { throw OwnedProcessError.outputLimit }
                data.append(contentsOf: buffer.prefix(count))
            } else if count < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR {
                throw OwnedProcessError.ioFailure
            }
            if !reaped {
                if isolateProcessGroup {
                    var info = siginfo_t()
                    let observed = waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT)
                    if observed == -1 {
                        if errno == ECHILD { reaped = true }
                        if errno != EINTR { throw OwnedProcessError.ioFailure }
                    } else if info.si_pid == pid {
                        // WNOWAIT reserves the leader PID until all group signals
                        // have been sent. Never use this group ID after waitpid.
                        let signaled = kill(-pid, SIGKILL)
                        let signalError = errno
                        var status: Int32 = 0
                        var waited: pid_t
                        repeat { waited = waitpid(pid, &status, 0) } while waited == -1 && errno == EINTR
                        reaped = true
                        guard waited == pid else { throw OwnedProcessError.ioFailure }
                        try checkGroupSignal(result: signaled, error: signalError)
                        exitCode = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
                    }
                } else {
                    var status: Int32 = 0
                    let result = waitpid(pid, &status, WNOHANG)
                    if result == pid {
                        reaped = true
                        // Darwin wait status: normal exit has low 7 bits zero.
                        exitCode = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
                    } else if result == -1 && errno != EINTR {
                        // ECHILD means ownership was lost; never signal a reused PID.
                        reaped = true
                        throw OwnedProcessError.ioFailure
                    }
                }
            }
            if count == 0, let exitCode { return OwnedProcessResult(output: data, exitCode: exitCode) }
            if count <= 0 { try await Task.sleep(for: .milliseconds(10)) }
        }
    }
}
