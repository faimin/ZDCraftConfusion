import Foundation
import Testing
@testable import ConfutionApp

@Test func agentWorkspaceStagesProtectedSourceAndLeavesOriginalUntouched() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-source-\(UUID())")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let original = root.appendingPathComponent("Feature.swift")
    try "original".write(to: original, atomically: true, encoding: .utf8)
    let file = SourceFileRef(relativePath: "Sources/Feature.swift", absolutePath: original.path, size: 0)
    let staged = try AgentWorkspace(file: file, code: "let url = \"«U1»\"")
    defer { staged.remove() }
    #expect(staged.directory.path != root.path)
    #expect(try staged.readCandidate() == "let url = \"«U1»\"")
    try "let value = 2".write(to: staged.source, atomically: true, encoding: .utf8)
    #expect(try staged.readCandidate() == "let value = 2")
    #expect(try String(contentsOf: original, encoding: .utf8) == "original")
}

@Test func agentWorkspaceRejectsEscapingPathsAndSymlinkOutputs() throws {
    let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID()).swift")
    defer { try? FileManager.default.removeItem(at: outside) }
    try "unchanged".write(to: outside, atomically: true, encoding: .utf8)
    #expect(throws: (any Error).self) {
        try AgentWorkspace(file: SourceFileRef(relativePath: "../escape.swift", absolutePath: outside.path, size: 0), code: "bad")
    }
    let workspace = try AgentWorkspace(file: SourceFileRef(relativePath: "Feature.swift", absolutePath: outside.path, size: 0), code: "initial")
    defer { workspace.remove() }
    try FileManager.default.removeItem(at: workspace.source)
    try FileManager.default.createSymbolicLink(at: workspace.source, withDestinationURL: outside)
    #expect(throws: (any Error).self) { try workspace.readCandidate() }
}

@Test func agentCandidateKeepsSourceSeparateFromProseAndIncompleteBlocks() throws {
    let workspace = try AgentWorkspace(file: SourceFileRef(relativePath: "Feature.swift", absolutePath: "/unused/Feature.swift", size: 0), code: "let value = 1")
    defer { workspace.remove() }
    for response in ["Done", "```swift\nlet value = 2", "```diff\n+let value = 2\n```",
                     "```swift\nlet value = 2\n```\n```swift\nlet value = 3\n```",
                     "```swift\n\n```"] {
        #expect(throws: (any Error).self) { try workspace.candidate(response: response) }
    }
    #expect(try workspace.candidate(response: "```swift\nlet value = 1\n```") == "let value = 1", "Whole-file no-op is checked after fragment merging")
    #expect(try workspace.candidate(response: "```swift\nlet value = \"保持内容\"\n```") == "let value = \"保持内容\"")
    #expect(try workspace.candidate(response: "```swift\r\nlet value = 2\r\n```").contains("let value = 2"))
    let markdown = "let value = \"\"\"\n```\nchanged\n```\n\"\"\""
    #expect(try workspace.candidate(response: "```swift\n\(markdown)\n```") == markdown)
}
