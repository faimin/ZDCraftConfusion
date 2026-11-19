import Foundation
import Testing
@testable import ConfutionCore

struct RefactorCandidateTests {
    @Test func extractsPlainOrSingleFencedSourceWithoutInventingValidation() throws {
        let source = "struct Example {}\n"
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "refactor-v1")
        for output in [source, "```swift\n\(source)```\n"] {
            let candidate = try RefactorCandidate.extract(output: output, relativePath: "Example.swift", originalSHA256: "original-hash", provenance: provenance)
            #expect(candidate.replacement.replacement == Data(source.utf8))
            #expect(candidate.replacement.expectedOriginalSHA256 == "original-hash")
            #expect(candidate.provenance == provenance)
            #expect(!candidate.isSyntaxVerified)
        }
    }

    @Test func rejectsAmbiguousEmptyBinaryAndOversizedOutput() throws {
        let provenance = CandidateProvenance(providerID: UUID(), modelID: "fixture", templateVersion: "v1")
        for output in ["", " \n", "a\0b", "Explanation\n```swift\nlet a = 1\n```", "```swift\nlet a = 1\n```\n```swift\nlet b = 2\n```", "```swift\nunterminated"] {
            #expect(throws: (any Error).self) {
                _ = try RefactorCandidate.extract(output: output, relativePath: "A.swift", originalSHA256: "hash", provenance: provenance)
            }
        }
        #expect(throws: (any Error).self) {
            _ = try RefactorCandidate.extract(output: "12345", relativePath: "A.swift", originalSHA256: "hash", provenance: provenance, maxOutputBytes: 4)
        }
    }
}
