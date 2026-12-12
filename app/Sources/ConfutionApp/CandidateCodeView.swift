import AppKit
import SwiftUI

/// TextKit measures the entire bounded document, including long offscreen lines.
/// The native scroll region can reach every glyph without wrapping source code.
struct CandidateCodeView: NSViewRepresentable {
    enum Mode { case difference, original, candidate }
    let rows: [CandidateDiff.Row]
    var mode = Mode.difference
    var emptyMessage = "（空文件）"

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .legacy
        scroll.autohidesScrollers = false
        scroll.drawsBackground = false
        let view = NSTextView()
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 8, height: 8)
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.setAccessibilityLabel("代码预览，可上下左右滚动、选择和复制")
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byClipping
        paragraph.lineSpacing = 3
        paragraph.tabStops = []
        paragraph.defaultTabInterval = ("    " as NSString).size(withAttributes: [.font: font]).width
        let base: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
        ]
        let rendered = NSMutableAttributedString(string: "")
        let showsDifferences = mode == .difference
        let digits = max(3, rows.map { max($0.oldLine ?? 0, $0.newLine ?? 0) }.max().map { String($0).count } ?? 3)
        func number(_ line: Int?) -> String {
            let value = line.map(String.init) ?? ""
            return String(repeating: " ", count: max(0, digits - value.count)) + value
        }
        for row in rows {
            let marker = row.kind == .addition ? "+" : (row.kind == .deletion ? "−" : " ")
            let prefix = showsDifferences
                ? "\(number(row.oldLine))  \(number(row.newLine))  \(marker) "
                : "\(number(mode == .candidate ? row.newLine : row.oldLine))  "
            let line = NSMutableAttributedString(string: prefix + row.text + "\n", attributes: base)
            line.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                range: NSRange(location: 0, length: prefix.utf16.count))
            if showsDifferences, row.kind != .context {
                let color: NSColor = row.kind == .addition ? .systemGreen : .systemRed
                line.addAttribute(.foregroundColor, value: color,
                    range: NSRange(location: prefix.utf16.count - 2, length: 1))
                line.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.12),
                    range: NSRange(location: 0, length: line.length))
            }
            rendered.append(line)
        }
        if rows.isEmpty { rendered.append(NSAttributedString(string: emptyMessage, attributes: base)) }
        if view.textStorage?.isEqual(to: rendered) != true {
            view.textStorage?.setAttributedString(rendered)
            view.setSelectedRange(NSRange(location: 0, length: 0))
            scroll.contentView.scroll(to: .zero)
        }
        guard let layout = view.layoutManager, let container = view.textContainer else { return }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        view.setFrameSize(NSSize(width: max(scroll.contentSize.width, ceil(used.maxX) + 26),
            height: max(scroll.contentSize.height, ceil(used.maxY) + 20)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}
