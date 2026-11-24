import Foundation

/// UI-owned access lifetime. A stale completion must never release a newer grant.
@MainActor
final class VersionSwitchLifetime {
    private var token: UUID?
    private var release: (() -> Void)?

    func begin(release: @escaping () -> Void) -> UUID {
        invalidate()
        let next = UUID()
        token = next
        self.release = release
        return next
    }

    func isCurrent(_ value: UUID) -> Bool { token == value }

    func finish(_ value: UUID) {
        guard isCurrent(value) else { return }
        invalidate()
    }

    func invalidate() {
        let cleanup = release
        release = nil
        token = nil
        cleanup?()
    }
}
