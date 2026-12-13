import Foundation
@testable import ConfutionApp

/// Wait for an observable lifecycle transition. The enclosing test's time
/// limit bounds a hang; unrelated MainActor work must not abort a valid run.
@MainActor
func waitForRefactorTest(
    _ state: AppState,
    until condition: @MainActor () throws -> Bool
) async throws {
    do {
        while try !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try Task.checkCancellation()
    } catch {
        state.stopRun()
        // A fresh task can await cancellation cleanup even when this test has
        // been cancelled. Never remove fixtures while workers still use them.
        await Task { @MainActor in
            while state.isRunning { try? await Task.sleep(for: .milliseconds(10)) }
        }.value
        throw error
    }
}
