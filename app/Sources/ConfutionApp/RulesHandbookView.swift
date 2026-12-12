import SwiftUI

/// One bundled document is shared by the reader and the system share menu.
struct RulesHandbookView: View {
    @Environment(\.dismiss) private var dismiss
    private let url = Bundle.module.url(forResource: "Original-Obfuscation-Handbook.zh-Hans", withExtension: "md")
    private let blocks: [String]

    init() {
        let url = Bundle.module.url(forResource: "Original-Obfuscation-Handbook.zh-Hans", withExtension: "md")
        let document = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            ?? "策略手册未能读取，请检查应用资源是否完整。"
        blocks = document.components(separatedBy: "\n\n").filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("原版混淆与重构策略手册").font(.headline)
                Spacer()
                if let url {
                    ShareLink(item: url) { Label("分享文档", systemImage: "square.and.arrow.up") }
                }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(blocks.indices, id: \.self) { index in
                        block(blocks[index])
                    }
                }
                .textSelection(.enabled)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 600, idealWidth: 860, minHeight: 480, idealHeight: 680)
    }

    @ViewBuilder private func block(_ text: String) -> some View {
        if text.hasPrefix("#") {
            let level = text.prefix(while: { $0 == "#" }).count
            Text(String(text.dropFirst(level)).trimmingCharacters(in: .whitespaces))
                .font(level == 1 ? .title : (level == 2 ? .title2 : .headline)).bold()
        } else if text.hasPrefix("|") || text.hasPrefix("```") {
            ScrollView(.horizontal) {
                Text(text.replacingOccurrences(of: "```text\n", with: "").replacingOccurrences(of: "```", with: ""))
                    .font(.system(size: 12, design: .monospaced)).padding(10)
            }
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
        } else {
            Text(.init(text)).font(.system(size: 13)).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
