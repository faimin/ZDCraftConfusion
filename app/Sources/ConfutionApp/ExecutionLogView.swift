import AppKit
import SwiftUI

/// TextKit draws visible glyphs inside a fixed scroll region instead of a
/// growing SwiftUI Text. Appending normally updates only the new characters.
struct ExecutionLogView: NSViewRepresentable {
    let text: String
    var followsOutput = true
    var placeholder = "等待开始…"

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        let view = NSTextView()
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 8, height: 8)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.setAccessibilityLabel("执行日志，可选择和复制")
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let display = text.isEmpty ? placeholder : text
        let old = view.string
        guard old != display else { return }
        let origin = scroll.contentView.bounds.origin
        let selection = view.selectedRange()
        let color = text.isEmpty ? NSColor.secondaryLabelColor : NSColor.labelColor
        if !old.isEmpty, display.hasPrefix(old), old != placeholder {
            view.textStorage?.append(NSAttributedString(string: String(display.dropFirst(old.count)),
                attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular), .foregroundColor: color]))
        } else {
            view.string = display
            view.textColor = color
        }
        if followsOutput { view.scrollToEndOfDocument(nil) }
        else {
            view.setSelectedRange(NSRange(location: min(selection.location, view.string.utf16.count),
                length: min(selection.length, max(0, view.string.utf16.count - selection.location))))
            scroll.contentView.scroll(to: origin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
}
