import Foundation
import Testing
@testable import ConfutionCore

struct SourceTextDiffTests {
    @Test func rendersExactReplacementAndMissingFinalNewlines() throws {
        let result = try SourceTextDiff.render(original: Data("same\nold".utf8), target: Data("same\nnew\n".utf8))
        #expect(result == .text("@@ -1,2 +1,2 @@\n same\n-old\n\\ No newline at end of file\n+new\n"))
        #expect(try SourceTextDiff.render(original: Data(), target: Data("a\n".utf8)) == .text("@@ -0,0 +1,1 @@\n+a\n"))
        #expect(try SourceTextDiff.render(original: Data("a\n".utf8), target: Data()) == .text("@@ -1,1 +0,0 @@\n-a\n"))
    }

    @Test func reportsBinaryInvalidUTF8AndUnchangedWithoutLossyDecoding() throws {
        #expect(try SourceTextDiff.render(original: Data([0]), target: Data()) == .binary)
        #expect(try SourceTextDiff.render(original: Data(), target: Data([255])) == .binary)
        #expect(try SourceTextDiff.render(original: Data("a\r\n".utf8), target: Data("a\r\n".utf8)) == .unchanged)
    }

    @Test func boundsInputAndRenderedOutput() throws {
        #expect(throws: GitStatusError.limitExceeded) {
            _ = try SourceTextDiff.render(original: Data(repeating: 97, count: 100), target: Data(), maxInputBytes: 20)
        }
        #expect(throws: GitStatusError.limitExceeded) {
            _ = try SourceTextDiff.render(original: Data("a\nb\n".utf8), target: Data("c\nd\n".utf8), maxOutputBytes: 20)
        }
    }
}
