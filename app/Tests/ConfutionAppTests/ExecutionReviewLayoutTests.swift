import AppKit
import SwiftUI
import Testing
@testable import ConfutionApp

@MainActor @Test func nativeExecutionLogRendersWithinFixedViewport() async throws {
    let state = AppState(detectAgents: false, configurationStore: MemoryConfigurationStorage())
    for index in 0..<1500 { state.executionLog("日志 \(index)：候选构建验证与差异检查。") }
    let host = NSHostingView(rootView: ExecutionLogPanel(app: state).frame(width: 710, height: 230))
    host.frame = NSRect(x: 0, y: 0, width: 710, height: 230)
    for _ in 0..<8 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
    func textViews(_ view: NSView) -> [NSTextView] {
        (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(textViews)
    }
    let text = try #require(textViews(host).first)
    #expect(text.isSelectable && !text.isEditable)
    #expect(text.string.contains("日志 1499"))
    #expect(text.enclosingScrollView?.frame.height == 150)
    #expect(text.frame.width > 600)
    let appRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let shots = appRoot.appendingPathComponent("shots")
    try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    if let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
        host.cacheDisplay(in: host.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: shots.appendingPathComponent("execution-log-review.png"))
    }
    if ProcessInfo.processInfo.environment["CONFUTION_LAYOUT_SHOTS"] == "1" {
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("review-layout-\(UUID())")
        defer { try? FileManager.default.removeItem(at: fixture) }
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        let source = fixture.appendingPathComponent("Feature.swift")
        try "struct Feature {\n    let title = \"原文\"\n}\n".write(to: source, atomically: true, encoding: .utf8)
        try "struct Backup {}\n".write(toFile: source.path + ".bak", atomically: true, encoding: .utf8)
        let review = CandidateReviewView(candidates: [source.path: "struct Feature {\n    let title = \"新结果\"\n    let enabled = true\n}\n"],
            root: fixture.path, isRunning: false) { _, _ in }
        try await renderReviewArtifact(review, size: NSSize(width: 1000, height: 680), to: shots.appendingPathComponent("candidate-diff-review.png"))
        let switching = CodeSwitchPanel(root: fixture.path, isRunning: false, onLog: { _ in }) { _, _, _, _ in }
        try await renderReviewArtifact(switching.padding(16), size: NSSize(width: 730, height: 330), to: shots.appendingPathComponent("code-switch-review.png"))
    }
}

@MainActor func renderReviewArtifact<Content: View>(_ content: Content, size: NSSize, to url: URL) async throws {
    let host = NSHostingView(rootView: content.environment(\.colorScheme, .dark)
        .foregroundStyle(Color.cfText).background(Color.cfBackground).frame(width: size.width, height: size.height))
    host.sizingOptions = []
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    defer { window.close() }
    for _ in 0..<20 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(30)) }
    let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: image)
    let data = try #require(image.representation(using: .png, properties: [:]))
    try data.write(to: url)
}
