import Foundation
import Testing
@testable import ConfutionApp

@Test func candidateDiffShowsChangedLinesWithBothSourceLineNumbers() throws {
    let diff = try CandidateDiff.compare(original: "header\nold\nfooter\n", candidate: "header\nnew\nfooter\n")
    #expect(diff.additions == 1)
    #expect(diff.deletions == 1)
    #expect(diff.rows.map(\.text) == ["header", "old", "new", "footer", ""])
    #expect(diff.rows.map(\.kind) == [.context, .deletion, .addition, .context, .context])
    try #require(diff.rows.count == 5)
    #expect(diff.rows[1].oldLine == 2 && diff.rows[1].newLine == nil)
    #expect(diff.rows[2].oldLine == nil && diff.rows[2].newLine == 2)
    #expect(diff.rows[3].oldLine == 3 && diff.rows[3].newLine == 3)
}

@Test func candidateDiffPreservesBlankUnicodeAndFinalNewlineChanges() throws {
    let original = "中文\n\n结尾"
    let candidate = "中文\n\n结尾\n"
    let diff = try CandidateDiff.compare(original: original, candidate: candidate)
    #expect(diff.additions == 1 && diff.deletions == 0)
    #expect(diff.rows.filter { $0.kind != .addition }.map(\.text).joined(separator: "\n") == original)
    #expect(diff.rows.filter { $0.kind != .deletion }.map(\.text).joined(separator: "\n") == candidate)
}

@Test func candidateDiffLargeUnrelatedInputsUseBoundedAccurateFallback() throws {
    let original = (0..<12_000).map { "original \($0)" }.joined(separator: "\n")
    let candidate = (0..<12_000).map { "candidate \($0)" }.joined(separator: "\n")
    let diff = try CandidateDiff.compare(original: original, candidate: candidate)
    #expect(diff.usedSimplifiedComparison)
    #expect(diff.additions == 12_000 && diff.deletions == 12_000)
    #expect(diff.rows.filter { $0.kind != .addition }.map(\.text).joined(separator: "\n") == original)
    #expect(diff.rows.filter { $0.kind != .deletion }.map(\.text).joined(separator: "\n") == candidate)
}

@Test func candidatePreviewReadsExactOriginalAndRejectsMissingOrOutsideRoot() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("Review.swift").path
    try Data("let original = 1\n".utf8).write(to: URL(fileURLWithPath: path))
    let preview = try CandidateFilePreview.load(path: path, candidate: "let original = 2\n", root: directory.path)
    #expect(preview.originalData == Data("let original = 1\n".utf8))
    #expect(preview.original == "let original = 1\n")
    #expect(preview.diff.additions == 1 && preview.diff.deletions == 1)
    #expect(throws: (any Error).self) {
        try CandidateFilePreview.load(path: directory.appendingPathComponent("Missing.swift").path,
            candidate: "missing", root: directory.path)
    }
    #expect(throws: (any Error).self) {
        try CandidateFilePreview.load(path: path, candidate: "outside", root: directory.appendingPathComponent("Nested").path)
    }
    #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == preview.originalData)
}

@Test func candidateDiffRejectsExcessiveInputInsteadOfBlockingReview() {
    #expect(throws: (any Error).self) {
        try CandidateDiff.compare(original: String(repeating: "large", count: 2_000_000), candidate: "small")
    }
}

@Test func candidateDiffHandlesRepeatedLinesMovesAndEmptyFilesWithoutLosingContent() throws {
    let original = "same\na\nsame\nb\nsame"
    let candidate = "same\nb\nsame\na\nsame"
    let diff = try CandidateDiff.compare(original: original, candidate: candidate)
    #expect(diff.rows.filter { $0.kind != .addition }.map(\.text) == ["same", "a", "same", "b", "same"])
    #expect(diff.rows.filter { $0.kind != .deletion }.map(\.text) == ["same", "b", "same", "a", "same"])
    let inserted = try CandidateDiff.compare(original: "", candidate: "first")
    #expect(inserted.additions == 1 && inserted.deletions == 0)
    #expect(inserted.rows.first?.text == "first")
    let removed = try CandidateDiff.compare(original: "last", candidate: "")
    #expect(removed.additions == 0 && removed.deletions == 1)
    #expect(removed.rows.first?.text == "last")
    #expect(try CandidateDiff.compare(original: "", candidate: "").rows.isEmpty)
}

@Test func candidateDiffShowsCanonicalUnicodeByteChanges() throws {
    let diff = try CandidateDiff.compare(original: "let text = \"e\u{301}\"", candidate: "let text = \"\u{e9}\"")
    #expect(diff.additions == 1 && diff.deletions == 1)
}
