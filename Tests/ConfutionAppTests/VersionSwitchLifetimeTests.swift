import Foundation
import Testing
@testable import ConfutionApp

@MainActor
struct VersionSwitchLifetimeTests {
    @Test func invalidationRejectsLatePreparationAndReleasesScopeOnce() {
        var releases = 0
        let lifetime = VersionSwitchLifetime()
        let token = lifetime.begin(release: { releases += 1 })
        #expect(lifetime.isCurrent(token))
        lifetime.invalidate()
        #expect(!lifetime.isCurrent(token))
        #expect(releases == 1)
        lifetime.invalidate()
        #expect(releases == 1)
    }

    @Test func oldCompletionCannotInvalidateNewScope() {
        var first = 0, second = 0
        let lifetime = VersionSwitchLifetime()
        let old = lifetime.begin(release: { first += 1 })
        let current = lifetime.begin(release: { second += 1 })
        lifetime.finish(old)
        #expect(first == 1)
        #expect(second == 0)
        #expect(lifetime.isCurrent(current))
        lifetime.finish(current)
        #expect(second == 1)
    }
}
