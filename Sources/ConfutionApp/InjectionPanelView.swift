import SwiftUI
import ConfutionCore

struct InjectionPanelView: View {
    let snapshot: ProjectSnapshot
    @State private var model: InjectionPanelModel
    @State private var path = ""
    @State private var seed = "42"
    @State private var complexity = 2
    @State private var percent = 100
    @State private var excludedPrefix = ""
    @State private var plannedPaths: [String] = []
    @State private var includeObjectiveC = false
    @State private var acceptsRisk = false

    init(snapshot: ProjectSnapshot, changeStore: ChangeStore) {
        self.snapshot = snapshot
        // Owned controller does not capture the changing snapshot; each action receives it.
        _model = State(initialValue: InjectionPanelModel(changeStore: changeStore))
    }

    var body: some View {
        @Bindable var review = model.review
        VStack(alignment: .leading, spacing: 12) {
            Text("Swift／OC 文件级注入").font(.title2)
            Text("默认文件末尾追加未调用声明，保留原始字节；可选 Swift 显式 return 方法体局部函数插入（会改变源码行号诊断）。OC 仅自包含 .m 文件级，不支持预处理/依赖。无跨文件语义或防检测保证；重复标记保守拒绝。")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Swift 文件", selection: $path) {
                Text("请选择").tag("")
                ForEach(snapshot.files.filter { $0.relativePath.hasSuffix(".swift") || $0.relativePath.hasSuffix(".m") }) { file in
                    Text(file.relativePath).tag(file.relativePath)
                }
            }
            TextField("可复现 seed（UInt64）", text: $seed)
            Toggle("Swift 显式 return 方法体内插入未调用局部函数（不支持 OC/隐式返回）", isOn: $model.useMethodBody)
                .disabled(model.busy)
            Toggle("比例计划包含 Objective-C .m（仅文件级追加）", isOn: $includeObjectiveC)
                .disabled(model.busy || model.useMethodBody)
            Stepper("复杂度：\(complexity) 个未调用函数", value: $complexity, in: 1...16)
            Stepper("计划比例：\(percent)%（向上取整）", value: $percent, in: 0...100, step: 5)
            TextField("排除路径前缀（可选，如 Generated/）", text: $excludedPrefix)
            HStack {
                Button("生成比例计划") {
                    if let value = UInt64(seed) {
                        plannedPaths = (try? SwiftInjectionPlan.select(paths: snapshot.files.map(\.relativePath),
                            percent: percent, seed: value, excludingPrefixes: excludedPrefix.isEmpty ? [] : [excludedPrefix],
                            includeObjectiveC: includeObjectiveC && !model.useMethodBody)) ?? []
                    }
                }.disabled(UInt64(seed) == nil || model.busy)
                Menu("计划文件（\(plannedPaths.count)）") {
                    ForEach(plannedPaths, id: \.self) { item in Button(item) { path = item } }
                }.disabled(plannedPaths.isEmpty)
            }
            Text("比例计划可生成最多 32 文件的批量候选；必须审阅并显式确认才会备份应用。").font(.caption)
            HStack {
                Button("生成计划内全部候选") {
                    if let value = UInt64(seed) { Task { await model.generateBatch(snapshot: snapshot, paths: plannedPaths, seed: value, complexity: complexity) } }
                }.disabled(plannedPaths.isEmpty || plannedPaths.count > 32 || model.busy)
                Button("审阅全部候选应用…") { Task { await review.prepareBatchApplication(root: snapshot.root) } }
                    .disabled(review.candidates.isEmpty || model.busy)
            }
            if review.candidates.count > 1 {
                Menu("审阅候选文件") {
                    ForEach(review.candidates, id: \.replacement.relativePath) { candidate in
                        Button(candidate.replacement.relativePath) { Task { await review.show(candidate, root: snapshot.root) } }
                    }
                }
            }
            HStack {
                Button("生成并预览") {
                    if let value = UInt64(seed) {
                        Task { await model.generate(snapshot: snapshot, path: path, seed: value, complexity: complexity) }
                    }
                }.disabled(path.isEmpty || UInt64(seed) == nil || model.busy)
                if model.busy { ProgressView(); Button("取消") { model.reset() } }
            }
            Text(model.status).font(.callout)
            Text(review.status).font(.caption).foregroundStyle(.secondary)
            if let preview = review.preview {
                Text(preview.relativePath).font(.headline)
                ScrollView([.horizontal, .vertical]) {
                    Text(renderDiff(preview))
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }.frame(minHeight: 150)
                Button("审阅备份应用…") {
                    acceptsRisk = false
                    Task { await review.prepareApplication(root: snapshot.root) }
                }.disabled(model.busy || review.syntaxResults[preview.relativePath]?.status != .passed)
            }
            Spacer(minLength: 0)
        }.padding(20)
        .disabled(review.isApplying)
        .onDisappear { model.reset() }
        .onChange(of: snapshot) { _, _ in model.reset(); path = ""; plannedPaths = [] }
        .onChange(of: seed) { _, _ in plannedPaths = [] }
        .onChange(of: percent) { _, _ in plannedPaths = [] }
        .onChange(of: excludedPrefix) { _, _ in plannedPaths = [] }
        .onChange(of: includeObjectiveC) { _, _ in plannedPaths = [] }
        .onChange(of: model.useMethodBody) { _, _ in plannedPaths = []; includeObjectiveC = false }
        .sheet(item: $review.applicationApproval, onDismiss: { review.discardApplication() }) { approval in
            VStack(alignment: .leading, spacing: 16) {
                Text("确认单文件应用").font(.title2)
                Text(approval.root.path).textSelection(.enabled)
                Text(approval.preview.relativePath)
                Text("应用会在本机持续保留原文和候选的明文备份，用于恢复与版本切换，不会自动清理。")
                    .font(.caption)
                Toggle("已审阅 Diff，接受明文保留，理解仅通过语法检查，工程构建和行为尚未验证", isOn: $acceptsRisk)
                HStack {
                    Button("取消", role: .cancel) { review.discardApplication() }
                    Button("备份并应用", role: .destructive) {
                        Task { await review.confirmApplication(approval, acknowledgesRisk: acceptsRisk) }
                    }.disabled(!acceptsRisk || review.isApplying)
                }
            }.padding(24).frame(width: 620)
                .interactiveDismissDisabled(review.isApplying)
        }
        .sheet(item: $review.batchApplicationApproval, onDismiss: { review.discardApplication() }) { approval in
            BatchCandidateApplicationSheet(approval: approval, committing: review.isApplying,
                cancel: { review.discardApplication() },
                confirm: { Task { await review.confirmBatchApplication(approval, acknowledgesRisk: true) } })
        }
    }

    private func renderDiff(_ preview: ChangePreview) -> String {
        if case .text(let text) = try? SourceTextDiff.render(original: preview.original, target: preview.replacement) { return text }
        return "Diff 无法显示"
    }
}
