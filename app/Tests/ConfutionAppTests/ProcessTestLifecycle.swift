import Darwin
import Foundation
import Testing
@testable import ConfutionApp

/// Shared CI runners do not provide a stable wall-clock benchmark environment.
/// Functional expectations and test time limits always remain active. Run the
/// strict latency checks explicitly on an otherwise idle machine.
enum ProcessTestTiming {
    static let enabled = ProcessInfo.processInfo.environment["CONFUTION_RUN_TIMING_CHECKS"] == "1"
}

/// Independent of the product cancellation path: a broken stop must fail and
/// release its long-running fixtures instead of hanging the test runner.
/// Markers belong exclusively to this test; publish children before parents.
func withTestProcessRescue(markers: [URL], body: () async throws -> Void) async rethrows {
    let rescue = Task.detached {
        // The rescue budget begins after readiness, independent of startup
        // latency. Never orphan a child by killing its wrapper before all
        // markers have been published.
        while !Task.isCancelled {
            let pids = markers.compactMap { marker -> pid_t? in
                guard let text = try? String(contentsOf: marker, encoding: .utf8),
                      let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                      pid > 0 else { return nil }
                return pid
            }
            if pids.count == markers.count {
                do { try await Task.sleep(for: .seconds(30)) } catch { return false }
                guard !Task.isCancelled else { return false }
                var intervened = false
                for pid in pids where kill(pid, 0) == 0 {
                    intervened = true
                    kill(pid, SIGKILL)
                }
                return intervened
            }
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return false }
        }
        return false
    }
    func finish() async {
        rescue.cancel()
        if await rescue.value {
            Issue.record("Fixture required emergency cleanup; product cancellation did not release its processes")
        }
    }
    do { try await body() }
    catch {
        await finish()
        throw error
    }
    await finish()
}

/// Always cancel and join owned workers before removing their temporary files,
/// including when Swift Testing cancels the test at its overall time limit.
func withOwnedTestTask<Value: Sendable, Failure: Error>(
    _ task: Task<Value, Failure>, body: () async throws -> Void
) async rethrows {
    try await withTaskCancellationHandler {
        do { try await body() }
        catch {
            task.cancel()
            _ = await task.result
            throw error
        }
        task.cancel()
        _ = await task.result
    } onCancel: { task.cancel() }
}

/// A valid published PID is the readiness signal; elapsed time is not one.
func waitForTestPID(at marker: URL) async throws -> pid_t {
    while true {
        try Task.checkCancellation()
        if let text = try? String(contentsOf: marker, encoding: .utf8),
           let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 {
            return pid
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

func waitForTestProcessExit(_ pid: pid_t) async throws {
    while true {
        try Task.checkCancellation()
        if kill(pid, 0) == -1 {
            if errno == ESRCH { return }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM)
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

func withACPTestClient(_ client: ACPClient, body: () async throws -> Void) async rethrows {
    try await withACPTestClients([client], body: body)
}

/// Keep every client alive while exercising concurrency, then cancel and join
/// them all before fixture removal, including on the overall test time limit.
func withACPTestClients(_ clients: [ACPClient], body: () async throws -> Void) async rethrows {
    try await withTaskCancellationHandler {
        do { try await body() }
        catch {
            await shutdownACPTestClients(clients)
            throw error
        }
        await shutdownACPTestClients(clients)
    } onCancel: { Task { await shutdownACPTestClients(clients) } }
}

private func shutdownACPTestClients(_ clients: [ACPClient]) async {
    await withTaskGroup(of: Void.self) { group in
        for client in clients { group.addTask { await client.shutdown() } }
    }
}
