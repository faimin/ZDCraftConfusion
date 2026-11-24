import Foundation
import Testing
import ConfutionCore
@testable import ConfutionApp

struct VersionSwitchReviewTests {
    @Test func textUnchangedAndBinaryHaveDistinctReviewStates() {
        let text = VersionSwitchReview(original: Data("before".utf8), replacement: Data("after".utf8))
        #expect(text.canConfirm)
        let unchanged = VersionSwitchReview(original: Data("same".utf8), replacement: Data("same".utf8))
        #expect(unchanged.canConfirm)
        #expect(unchanged.message != text.message)
        let binary = VersionSwitchReview(original: Data([0]), replacement: Data([1]))
        #expect(!binary.canConfirm)
        #expect(binary.message != unchanged.message)
    }
    @Test func oversizedUTF8CannotBeConfirmedAsAReviewableDiff() {
        let review = VersionSwitchReview(original: Data(repeating: 65, count: 1_048_577), replacement: Data("candidate".utf8))
        #expect(!review.canConfirm)
    }
}
