import SwiftUI
import UniformTypeIdentifiers
import ConfutionCore

struct WorkbenchView: View {
    @Bindable var model: WorkbenchModel
    @State private var selection: ToolModule? = .project
    @State private var choosingProject = false

    var body: some View {
        NavigationSplitView {
            List(ToolModule.allCases, selection: $selection) { module in
                Label(module.title, systemImage: module.symbol).tag(module)
            }
            .navigationTitle("Confution")
            .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                header
                Divider()
                if selection == .project { projectPanel }
                 else if selection == .recovery { recoveryPanel }
                 else if selection == .steganography { StegoPanelView(projectRoot: model.project) }
                 else if selection == .injection, let snapshot = model.session.snapshot, !model.session.isScanning {
                     InjectionPanelView(snapshot: snapshot, changeStore: model.changes)
                 }
                else if selection == .models {
                    TabView {
                        ProviderSettingsView().tabItem { Label("服务连接", systemImage: "network") }
                        InstalledModelsView().tabItem { Label("本机模型文件", systemImage: "externaldrive") }
                    }
                }
                else if selection == .fullRefactor, let snapshot = model.session.snapshot, !model.session.isScanning {
                    RefactorPanelView(snapshot: snapshot, changeStore: model.changes)
                }
                else if selection == .incremental, let snapshot = model.session.snapshot, !model.session.isScanning {
                    IncrementalPanelView(snapshot: snapshot, changeStore: model.changes)
                }
                else if selection == .flutter, let snapshot = model.session.snapshot, !model.session.isScanning {
                    FlutterPanelView(snapshot: snapshot, changeStore: model.changes)
                }
                else if (selection == .swiftClasses || selection == .methods), let snapshot = model.session.snapshot, !model.session.isScanning {
                    SwiftSymbolPanelView(snapshot: snapshot, kind: selection == .swiftClasses ? .classes : .methods, changeStore: model.changes)
                }
                else if selection == .pods, let root = model.project, !model.session.isScanning {
                    PodRenamePanelView(root: root, store: model.changes)
                }
                else {
                    ContentUnavailableView((selection ?? .project).title, systemImage: (selection ?? .project).symbol,
                        description: Text("待实现 · 已纳入完整功能计划，当前版本不会执行此操作。"))
                }
                Divider()
                DisclosureGroup("任务日志（最近 200 条）") {
                    WorkbenchLogView(model: model)
                }.padding()
            }
            .navigationTitle((selection ?? .project).title)
            .toolbar {
                Button("选择项目", systemImage: "folder.badge.plus") { choosingProject = true }
                    .keyboardShortcut("o")
                if model.session.isScanning {
                    Button("取消扫描", systemImage: "stop.circle") { model.session.cancel() }
                }
            }
        }
        .fileImporter(isPresented: $choosingProject, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): Task { await model.scan(url) }
            case .failure(let error): model.errorMessage = error.localizedDescription
            }
        }
        .task { await model.loadPreferences(); await model.refreshRecovery() }
        .sheet(item: $model.recoverySelection) { summary in
            VStack(alignment: .leading, spacing: 16) {
                Text("确认恢复原始文件").font(.title2)
                Text(summary.root.path).textSelection(.enabled)
                Text("以下文件将恢复为事务开始前的内容。若目录身份或文件内容变化，将停止而不覆盖。旧版未记录目录身份的事务只可查看，不能自动恢复。")
                List(summary.paths, id: \.self) { Text($0) }
                HStack {
                    Button("取消", role: .cancel) { model.recoverySelection = nil }
                    Spacer()
                    Button("确认恢复", role: .destructive) {
                        model.recoverySelection = nil
                        Task { await model.restore(summary) }
                    }
                }
            }.padding(24).frame(width: 620, height: 400)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("原生代码工具工作台").font(.title2.bold())
                Spacer()
                Text("基础阶段").font(.caption).padding(6).background(.quaternary, in: Capsule())
            }
            Text(model.project?.path ?? "选择一个项目目录开始扫描，不修改任何源文件。")
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            if let error = model.errorMessage ?? model.session.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }.padding(20)
    }

    private var projectPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            DisclosureGroup("扫描设置与 JSON 导入/导出") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("扩展名与排除目录名可在 JSON 中编辑；目录名按每层精确匹配。删除默认排除项会扩大扫描范围，但仍不跟随符号链接。导入不会替换已有快照。")
                        .font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $model.scanSettingsJSON)
                        .font(.system(.caption, design: .monospaced)).frame(height: 130)
                        .accessibilityLabel("版本化扫描设置 JSON")
                    HStack {
                        Button("生成 JSON 供复制") { model.exportScanSettings() }
                        Button("导入上方 JSON") { model.importScanSettings() }
                        Button("保存设置与项目书签") { Task { await model.savePreferences() } }
                        if let recent = model.recentProject {
                            Button("重新打开已授权项目") { Task { await model.scan(recent) } }
                        }
                        if let root = model.project {
                            Button("按当前设置重新扫描") { Task { await model.scan(root) } }
                        }
                    }
                    Text(model.scanSettingsStatus).font(.caption).textSelection(.enabled)
                }.disabled(model.session.isScanning || model.loadingPreferences)
            }
            if model.session.isScanning {
                ProgressView("正在扫描…").padding()
            } else if let snapshot = model.session.snapshot {
                HStack {
                    Text("\(snapshot.files.count) 个源码文件").font(.headline)
                    Spacer()
                    Text("跳过 \(snapshot.skippedPaths.count) 项").foregroundStyle(.secondary)
                }
                Table(snapshot.files) {
                    TableColumn("相对路径", value: \.relativePath)
                    TableColumn("字节") { file in Text(file.byteCount.formatted()).monospacedDigit() }
                    TableColumn("SHA-256") { file in Text(file.sha256.prefix(16)).font(.system(.caption, design: .monospaced)) }
                }
            } else {
                ContentUnavailableView("尚无扫描结果", systemImage: "folder.badge.questionmark",
                    description: Text("支持 Swift、Objective-C、Dart；默认排除依赖与构建目录，不跟随符号链接。"))
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var recoveryPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("任务与恢复").font(.title2)
            if let job = model.lastJob {
                LabeledContent("最近扫描", value: job.status.rawValue)
                Text("任务已保存到本机应用支持目录。").foregroundStyle(.secondary)
            }
            Text("未恢复事务：\(model.transactions.count)")
            Text("候选应用前需单独审阅和确认。已有事务可查看范围并恢复；旧版缺少目录身份的日志保留备份，但拒绝自动恢复。批量失败可能部分提交，请先检查事务。")
                .foregroundStyle(.secondary)
            Button("刷新事务列表") { Task { await model.refreshRecovery() } }
            Text("持久任务历史").font(.headline)
            List(model.history) { job in
                HStack {
                    Text(job.projectRoot.lastPathComponent)
                    Spacer()
                    Text(job.status.rawValue).foregroundStyle(.secondary)
                }
            }
            Text("可恢复事务").font(.headline)
            VersionSwitchView(store: model.changes)
            List(model.transactions, id: \.self) { id in
                Button(id.uuidString) { Task { await model.selectRecovery(id) } }
                    .font(.system(.caption, design: .monospaced))
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
