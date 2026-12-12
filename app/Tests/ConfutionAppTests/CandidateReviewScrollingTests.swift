import AppKit
import SwiftUI
import Testing
@testable import ConfutionApp

/// Long lines well below the initial viewport must determine horizontal extent.
/// Merely adding `.horizontal` to a lazy stack did not provide that guarantee.
@MainActor @Test(arguments: [false, true])
func candidateReviewCanReachFarRightOfOffscreenLongLines(readOnly: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("diff-scroll-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("Long.swift")
    let prefix = (1...600).map { "let value\($0) = \($0)" }.joined(separator: "\n")
    let longLine = "let 内容 = \"" + String(repeating: "long_segment_", count: 180) + "VISIBLE_END\""
    try (prefix + "\n" + longLine).write(to: source, atomically: true, encoding: .utf8)
    let review = CandidateReviewView(candidates: [source.path: prefix + "\n" + longLine + " // changed"],
        root: root.path, isRunning: false, readOnly: readOnly) { _, _ in Issue.record("Preview must not apply") }
    let size = NSSize(width: 1000, height: 680)
    let host = NSHostingView(rootView: review.environment(\.colorScheme, .dark).frame(width: size.width, height: size.height))
    host.sizingOptions = []
    let window = NSWindow(contentRect: .init(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    host.frame = .init(origin: .zero, size: size)
    defer { window.close() }
    for _ in 0..<30 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
    let scrolls = reviewScrollViews(in: host)
    let scroll = try #require(scrolls.filter { $0.hasHorizontalScroller }.max {
        ($0.documentView?.frame.width ?? 0) < ($1.documentView?.frame.width ?? 0)
    })
    let document = try #require(scroll.documentView)
    #expect(document.frame.width > scroll.contentSize.width + 2_000)
    #expect(document.frame.height > scroll.contentSize.height + 2_000)
    scroll.contentView.scroll(to: NSPoint(x: document.frame.width - scroll.contentSize.width,
        y: document.frame.height - scroll.contentSize.height))
    scroll.reflectScrolledClipView(scroll.contentView)
    #expect(scroll.contentView.bounds.minX > 2_000)
    #expect(scroll.contentView.bounds.minY > 2_000)
    let text = try #require(document as? NSTextView)
    let layout = try #require(text.layoutManager)
    let container = try #require(text.textContainer)
    let end = (text.string as NSString).range(of: "VISIBLE_END", options: .backwards)
    let glyphs = layout.glyphRange(forCharacterRange: end, actualCharacterRange: nil)
    let endingRect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        .offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
    #expect(document.visibleRect.intersects(endingRect))
    if ProcessInfo.processInfo.environment["CONFUTION_DIFF_SCROLL_SHOTS"] == "1" {
        let appRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shot = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: shot)
        let data = try #require(shot.representation(using: .png, properties: [:]))
        try data.write(to: appRoot.appendingPathComponent("shots/diff-scroll-\(readOnly ? "failed" : "candidate").png"))
    }
}

@MainActor @Test(arguments: [true, false])
func originalAndCandidateSourcePreviewsKeepCorrectNumbersAndHorizontalRange(original: Bool) async throws {
    let longLine = "\tlet 中文 = \"" + String(repeating: "code_segment", count: 100) + "SOURCE_END\""
    let diff = try CandidateDiff.compare(original: "first\n" + longLine,
        candidate: "inserted\nfirst\n" + longLine)
    let content = CandidateCodeView(rows: diff.rows.filter { original ? $0.kind != .addition : $0.kind != .deletion },
        mode: original ? .original : .candidate)
    let host = NSHostingView(rootView: content.frame(width: 500, height: 240))
    host.sizingOptions = []
    host.frame = .init(x: 0, y: 0, width: 500, height: 240)
    for _ in 0..<10 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
    let scroll = try #require(reviewScrollViews(in: host).first)
    let text = try #require(scroll.documentView as? NSTextView)
    #expect(text.string.contains(original ? "  1  first" : "  2  first"))
    #expect(text.string.contains(longLine))
    #expect(!text.isEditable && text.isSelectable)
    #expect(text.frame.width > scroll.contentSize.width + 2_000)
    scroll.contentView.scroll(to: NSPoint(x: text.frame.width - scroll.contentSize.width, y: 0))
    scroll.reflectScrolledClipView(scroll.contentView)
    #expect(scroll.contentView.bounds.minX > 2_000)
}

@MainActor private func reviewScrollViews(in view: NSView) -> [NSScrollView] {
    (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(reviewScrollViews)
}
