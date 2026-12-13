import AppKit
import Foundation
import Observation
import SwiftUI

/// Appearance mode. The original ships dark/light theme modules
/// (`ui.themes.dark_theme` / `ui.themes.light_theme`, inner binary strings
/// ev_8ce86a29) behind `AppConfigManager.get_theme`/`set_theme`
/// (@0x1003de9a8, ev_f5e12042), and its `default_config` decodes to
/// `{"theme": "dark", ...}` — so dark is the default here too. `system`
/// is this rebuild's addition (follow the macOS appearance).
enum AppThemeMode: String, CaseIterable, Hashable {
    case dark
    case light
    case system

    var label: String {
        switch self {
        case .dark: return "深色模式"
        case .light: return "亮色模式"
        case .system: return "跟随系统"
        }
    }

    var symbol: String {
        switch self {
        case .dark: return "moon.fill"
        case .light: return "sun.max.fill"
        case .system: return "circle.lefthalf.filled"
        }
    }

    /// Concrete scheme to force, or nil to follow the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

enum Section: String, CaseIterable {
    case full = "全量混淆"
    case incremental = "增量混淆"
    case flutter = "Flutter重构"
    case pod = "修改Pod名"
    case swiftRename = "Swift类重命名"
    case oc = "OC方法名混淆"
    case injection = "代码注入混淆"
    case stego = "数据隐写"
    case settings = "Settings"
    case help = "Help"
}

enum SettingsTab: String, CaseIterable {
    case models = "模型与智能体"
    case local = "本机模型"
    case general = "通用"
    case about = "关于"
}

enum FullTab: String, CaseIterable {
    case basic = "基础配置"
    case advanced = "高级设置"
    case execution = "执行控制"
    case codeSwitch = "代码切换"
}

struct LogEntry: Identifiable {
    let id = UUID()
    let time: String
    let text: String
}

struct NameMapping: Identifiable, Sendable {
    let id = UUID()
    var oldName: String
    var newName: String
}

@MainActor
@Observable
final class AppState {
    static let themeDefaultsKey = "confution.themeMode"

    var section: Section = .full
    var fullTab: FullTab = .basic
    var settingsTab: SettingsTab = .models
    var agentOptionsByConfig: [UUID: AgentModelOptions] = [:]
    var agentOptionsStatus: [UUID: String] = [:]
    var agentOptionsLoading: Set<UUID> = []

    /// Appearance (深色/亮色/跟随系统). Defaults to dark — the original's
    /// `default_config` theme value — and the choice is persisted in
    /// UserDefaults so relaunching keeps it. Writes go through
    /// `setThemeMode` (a plain didSet is not reliable through @Observable
    /// bindings).
    var themeMode: AppThemeMode = .dark
    @ObservationIgnored private let themeStore: UserDefaults
    @ObservationIgnored private let configurationStore: any ConfigurationStorage
    @ObservationIgnored let projectCompiler: ProjectCompilation
    @ObservationIgnored private let refactorProgressStore: RefactorProgressStore
    @ObservationIgnored private var progressClearTask: Task<Void, Never>?
    @ObservationIgnored private var progressCheckpointEpoch = 0

    func setThemeMode(_ mode: AppThemeMode, persist: Bool = true) {
        themeMode = mode
        if persist {
            themeStore.set(mode.rawValue, forKey: Self.themeDefaultsKey)
            log("外观已切换为：\(mode.label)")
        }
    }

    /// One-tap dark/light flip for the sidebar button: toggles to the
    /// explicit opposite of what is currently on screen.
    func toggleThemeQuick(currentIsLight: Bool) {
        setThemeMode(currentIsLight ? .dark : .light)
    }

    // Bounded recent display logs (extension requested for long-running tasks).
    var logs: [LogEntry] = []
    var discardedLogEntries = 0

    // 全量混淆 / 基础配置
    var projectPath: String = ""
    var resumeProgress: Bool = false
    var skipFiles: Int = 0
    var progress: Double = 0
    var scannedFiles: [SourceFileRef] = []
    var filteredCount: Int = 0
    var lastScanText: String = "尚未扫描"

    // 高级设置
    var blacklistRules: [String] = ConfutionConstants.defaultBlacklistRules
    var blacklistInput: String = ""
    var blacklistSelectedIndex: Int? = nil
    var unprotectedDirs: [String] = []
    var unprotectedInput: String = ""
    var unprotectedSelectedDirectory: String?
    var compilationRecoveryIssues: [String] = []
    var isCheckingCompilationRecovery = false

    // 代码切换
    var codeSwitchUseMainDir: Bool = true
    var codeSwitchCustomDirectory: String = ""
    var codeSwitchTargetDirectory: String = ""

    // API 管理
    var apiConfigs: [APIConfig] = [
        APIConfig(name: "本机智能体", provider: "本机智能体", apiURL: ""),
        APIConfig(name: "OpenAI 兼容", provider: "OpenAI 兼容（自定义）",
            apiURL: ConfutionConstants.extendedDefaultURLs["OpenAI 兼容（自定义）"] ?? "")
    ]
    var selectedConfigID: UUID?
    var activeConfigID: UUID?
    var runningTargetSummary: String?
    private var queriedModels: [String] = []
    private var queriedConnection: APIConfig?
    var modelQueryResult: [String] {
        get {
            guard let config = selectedConfig(), let origin = queriedConnection,
                  Self.sameModelConnection(config, origin) else { return [] }
            return queriedModels
        }
        set { queriedModels = newValue; queriedConnection = selectedConfig() }
    }

    // 本机智能体 (extension: ACP + direct CLI exec, like Zed / Craft Anything)
    var agents: [DetectedAgent] = []
    var agentsDetecting: Bool = false
    var agentsLastDetectedAt: Date? = nil
    var agentsStatusText: String = "尚未检测"
    var installedAgentCount: Int { agents.filter(\.isInstalled).count }
    var selectedAgentName: String = "OpenCode"
    var permissionPolicy: String = "自动允许"
    var customAgentCommand: String = ""
    var permissionRequests: [AgentPermissionRequest] = []
    @ObservationIgnored var permissionContinuations: [UUID: CheckedContinuation<Bool, Never>] = [:]
    @ObservationIgnored var activePermissionSessions: Set<UUID> = []

    // 本机模型 (extension)
    var ggufFiles: [String] = []
    var llamaCLIPath: String = ""
    var localEndpointStatus: String = "未检测（Ollama: 127.0.0.1:11434 / LM Studio: 127.0.0.1:1234）"

    // 执行控制
    var isRunning: Bool = false
    var executionOutput: String = ""
    var executionOutputTruncated = false
    var apiStatsText: String = "API使用统计：等待开始..."
    var currentStatusText: String = "当前状态：空闲"
    var candidates: [String: String] = [:]
    var failedRefactorResults: [String: FailedRefactorResult] = [:]
    var candidateSourceRoot: String = ""
    var candidateOutputUseMainDirectory = true
    var candidateOutputDirectory = ""
    var buildSettings = BuildValidationSettings()
    var candidateBuildStatus = "默认尝试完整编译；找不到工程时跳过并标注未验证"
    var failedFiles: [String] = []
    var selectedFailedFiles: Set<String> = []
    var failedSourceRoot: String = ""
    private var failedSource: String = "full"
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var activeRunBuildSettings: BuildValidationSettings?
    @ObservationIgnored private var activeRunners: [UUID: LineStreamProcess] = [:]
    @ObservationIgnored private var activeACPClients: [UUID: ACPClient] = [:]
    private let apiClient = APIClient()

    // 增量混淆
    var gitBaseCommit: String = ""
    var gitStartIndex: Int = 0 { didSet { if gitStartIndex != oldValue { gitRangeNeedsApply = true } } }
    var gitEndIndex: Int = 0 { didSet { if gitEndIndex != oldValue { gitRangeNeedsApply = true } } }
    private var gitRangeNeedsApply = false
    var gitForceRescan: Bool = false
    var gitChanged: [String] = []
    var gitSelected: String? = nil
    var gitDiffText: String = "请选择文件查看diff"
    var gitSelectedFiles: Set<String> = []
    private var gitScanContext: String?
    private var gitScanGeneration = UUID()

    // Flutter
    var flutterPath: String = ""
    var flutterFiles: [SourceFileRef] = []
    var flutterFiltered: Int = 0
    var flutterMaxInputTokens: Int = ConfutionConstants.flutterMaxInputTokensDefault

    // Pod 改名
    var podProjectPath: String = ""
    var podfilePathText: String = "Podfile: 未扫描"
    var podsDirText: String = "Pods目录: 未扫描"
    var pods: [PodScanner.PodInfo] = []
    var podOnlyLocal: Bool = true
    var podShowRemote: Bool = false
    var podSmartStrategy: String = "添加前缀"
    var podSmartParameter: String = "MC"
    var showPodSmartDialog: Bool = false

    // Swift 类重命名
    var swiftPath: String = ""
    var swiftClasses: [SwiftClassScanner.FoundClass] = []
    var swiftWordListsDirectory: String = ""
    var swiftMapping: [NameMapping] = []
    var swiftClassFileText: String = ""
    var swiftMappingFileText: String = ""
    var swiftPrefix: String = ConfutionConstants.swiftClassPrefixDefault
    var swiftStrategy: String = "混合风格"
    var swiftStatusText: String = "未检测"
    var swiftLogText: String = "扫描日志将显示在这里..."

    // OC 方法名混淆
    var ocPath: String = ""
    var ocMethods: [String] = []
    var ocMapping: [NameMapping] = []
    var ocFuncListText: String = ""
    var ocMappingText: String = ""
    var ocPrefix: String = ConfutionConstants.ocMethodPrefixDefault
    var ocFilterPrefixesText: String = ConfutionConstants.ocAutoScanFilterPrefixes.joined(separator: "\n")

    // 代码注入混淆
    var injectionPath: String = ""
    var injRatio: Int = ConfutionConstants.injectionRatioDefault
    var injComplexity: Int = ConfutionConstants.injectionComplexityDefault
    var injPosition: String = "方法开始"
    var injDeadCode: Bool = true
    var injFlatten: Bool = true
    var injRandomized: Bool = true
    var injProcessObjC: Bool = true
    var injFilterText: String = ConfutionConstants.injectionDefaultFilterPatterns.joined(separator: "\n")
    var injectionLogText: String = "处理日志将在这里显示..."
    var injectionPreviewText: String = "代码预览将在这里显示..."
    var injectionStatsText: String = "统计信息将在这里显示..."

    // 数据隐写
    var stegoSourcePath: String = ""
    var stegoCarrierDir: String = ""
    var stegoCarriers: [CarrierRef] = []
    var stegoChunkSize: Int = ConfutionConstants.stegoUIChunkDefault
    var stegoVersion: String = "1.0.0"
    var stegoCompress: Bool = true
    var stegoEncrypt: Bool = true
    var stegoKey: String = ""
    var stegoLogText: String = "处理日志将在这里显示..."
    var stegoResultText: String = "结果信息将在这里显示..."

    var statusText: String = "就绪"

    init(detectAgents: Bool = true, themeStore: UserDefaults = .standard,
         configurationStore: (any ConfigurationStorage)? = nil,
         refactorProgressStore: RefactorProgressStore? = nil,
         projectCompiler: ProjectCompilation? = nil) {
        self.themeStore = themeStore
        self.projectCompiler = projectCompiler ?? (detectAgents ? .shared : ProjectCompilation(
            journalRoot: FileManager.default.temporaryDirectory.appendingPathComponent("confution-compilation-\(UUID())", isDirectory: true)))
        self.refactorProgressStore = refactorProgressStore ?? RefactorProgressStore(
            directory: detectAgents ? RefactorProgressStore.defaultDirectory : nil)
        self.configurationStore = configurationStore ?? (detectAgents
            ? KeychainConfigurationStorage() as any ConfigurationStorage
            : MemoryConfigurationStorage() as any ConfigurationStorage)
        if let raw = themeStore.string(forKey: Self.themeDefaultsKey),
           let saved = AppThemeMode(rawValue: raw) {
            themeMode = saved
        }
        log("✅ 已加载OC混淆默认方法名过滤规则")
        log("✅ 缓存信息已刷新")
        agents = AgentDiscovery.detect()
        agentsLastDetectedAt = Date()
        agentsStatusText = Self.agentSummaryText(for: agents)
        if let first = agents.first(where: { $0.isInstalled }) {
            selectedAgentName = first.name
        }
        if let preferred = agents.first(where: { $0.isInstalled && $0.hasTransport }) {
            selectedAgentName = preferred.name
            apiConfigs[0].agentName = preferred.name
            activeConfigID = apiConfigs[0].id
        }
        selectedConfigID = apiConfigs.first?.id
        llamaCLIPath = LocalModels.llamaCLIPath() ?? ""
        do {
            if let data = try self.configurationStore.load() {
                let saved = try JSONDecoder().decode(WorkspaceConfiguration.self, from: data)
                guard (1...6).contains(saved.version) else { throw APIClientError.other("配置版本不受支持") }
                saved.restore(into: self)
                log("✅ 已恢复本机保存的配置")
            }
        } catch {
            log("⚠️ 无法恢复配置：\(error.localizedDescription)")
        }
        if detectAgents {
            isCheckingCompilationRecovery = true
            Task { @MainActor [weak self] in
                await self?.recoverInterruptedCompilation()
                await self?.probeAgentVersions()
                await self?.scanLocalModels()
            }
        }
    }

    func recoverInterruptedCompilation() async {
        isCheckingCompilationRecovery = true
        let report = await projectCompiler.recoverInterruptedValidations()
        compilationRecoveryIssues = report.issues
        isCheckingCompilationRecovery = false
        if !report.restoredFiles.isEmpty { executionLog("已恢复中断编译的原文：\(report.restoredFiles.count) 个文件") }
        for issue in report.issues { executionLog("❌ 编译恢复需要处理：" + issue) }
    }

    private func recordCompilationRecoveryIssues(_ issues: [String]) {
        // A later successful or cancelled result must not clear an unresolved
        // journal. Only an explicit recovery pass may reopen the write gate.
        for issue in issues where !compilationRecoveryIssues.contains(issue) {
            compilationRecoveryIssues.append(issue)
            executionLog("❌ 编译恢复需要处理：" + issue)
        }
    }

    private func canModifyFiles() -> Bool {
        guard !isRunning else { return false }
        guard !isCheckingCompilationRecovery, compilationRecoveryIssues.isEmpty else {
            log("⚠️ 请先完成中断编译的恢复，避免覆盖尚未恢复的原文件")
            return false
        }
        return true
    }

    /// All file jobs share the same execution gate and cancellation handle.
    private func startFileWork(title: String, work: @escaping @Sendable () throws -> SourceFileOperations.Report,
                               completion: @escaping @MainActor (SourceFileOperations.Report) -> Void) {
        guard canModifyFiles() else { return }
        isRunning = true
        currentStatusText = "当前状态：" + title
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isRunning = false; runTask = nil }
            let worker = Task.detached(priority: .userInitiated) { try work() }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                completion(result)
                currentStatusText = result.cancelled ? "当前状态：已停止" : (result.failures == 0 ? "当前状态：已完成" : "当前状态：完成（有错误）")
            } catch {
                log("❌ \(title)：\(error.localizedDescription)")
                currentStatusText = Task.isCancelled ? "当前状态：已停止" : "当前状态：操作失败"
            }
        }
    }

    // MARK: - Logging

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func log(_ text: String) {
        logs.append(LogEntry(time: Self.timeFormatter.string(from: Date()),
            text: RecentLogText.tail(text, limit: RecentLogText.maximumEntryBytes)))
        if logs.count > RecentLogText.maximumEntries {
            let excess = logs.count - RecentLogText.maximumEntries
            logs.removeFirst(excess)
            discardedLogEntries += excess
        }
    }

    func clearLogs() { logs.removeAll(); discardedLogEntries = 0 }

    func appendExecutionOutput(_ text: String) {
        guard !text.isEmpty else { return }
        let combined = executionOutput + text
        if combined.utf8.count > RecentLogText.maximumBytes { executionOutputTruncated = true }
        executionOutput = RecentLogText.tail(combined)
    }

    func clearExecutionLogs() { executionOutput = ""; executionOutputTruncated = false }

    func refreshCurrentPage() {
        switch section {
        case .full:
            if fullTab == .execution { refreshFailedFiles() }
            else { scanProject() }
        case .flutter: scanFlutter()
        case .pod: scanPods()
        case .swiftRename: scanSwiftClasses()
        case .oc: scanOCMethods()
        case .incremental: scanGitChanges()
        default: log("已刷新")
        }
    }

    func saveConfiguration() {
        do {
            try configurationStore.save(JSONEncoder().encode(WorkspaceConfiguration(state: self)))
            log("✅ 配置已保存到本机钥匙串")
        } catch {
            log("❌ 保存失败：\(error.localizedDescription)")
        }
    }

    // MARK: - Panels

    func pickDirectory(current: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if !current.isEmpty { panel.directoryURL = URL(fileURLWithPath: current) }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    func pickFile(current: String = "") -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if !current.isEmpty { panel.directoryURL = URL(fileURLWithPath: (current as NSString).deletingLastPathComponent) }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    // MARK: - Scanning (全量)

    func browseAndScanProject() {
        guard let path = pickDirectory(current: projectPath) else { return }
        projectPath = path
        scanProject()
    }

    func scanProject() {
        guard !projectPath.isEmpty else { log("⚠️ 请先选择源码目录"); return }
        let root = projectPath
        let rules = blacklistRules
        let skip = skipFiles
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await Task.detached(priority: .userInitiated) {
                FileScanner.scanSourceFiles(root: root, blacklistRules: rules)
            }.value
            scannedFiles = result.files
            filteredCount = result.filtered
            lastScanText = "共找到 \(result.files.count) 个源文件（跳过前 \(skip) 个后处理 \(max(0, result.files.count - skip)) 个）"
            log("已过滤黑名单文件: \(result.filtered)")
            log("共找到 \(result.files.count) 个源文件")
            statusText = "已扫描 \(result.files.count) 个文件"
            progress = 0
        }
    }

    func clearProgress() {
        guard !isRunning else { log("请先停止任务，再清除进度"); return }
        progress = 0
        resumeProgress = false
        progressCheckpointEpoch += 1
        let root = !projectPath.isEmpty ? projectPath : (!flutterPath.isEmpty ? flutterPath : candidateSourceRoot)
        let previous = progressClearTask
        progressClearTask = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            do {
                try await refactorProgressStore.clear(root: root)
                log("混淆进度已清除")
            } catch { log("无法清除混淆进度：\(error.localizedDescription)") }
        }
    }

    /// Awaitable entry point also used by tests and callers that immediately
    /// start another run. The next run awaits any pending UI clear operation.
    func clearProgressCheckpoints(root: String) async {
        guard !isRunning else { log("请先停止任务，再清除进度"); return }
        await progressClearTask?.value
        guard !isRunning else { log("请先停止任务，再清除进度"); return }
        progressCheckpointEpoch += 1
        progress = 0
        resumeProgress = false
        do {
            try await refactorProgressStore.clear(root: root)
            log("混淆进度已清除")
        } catch { log("无法清除混淆进度：\(error.localizedDescription)") }
    }

    // MARK: - 高级设置 (blacklist)

    func addBlacklistRule(_ rule: String) {
        let trimmed = rule.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !blacklistRules.contains(trimmed) else { return }
        blacklistRules.append(trimmed)
        blacklistInput = ""
        log("已添加黑名单规则: \(trimmed)")
    }

    func deleteSelectedBlacklist() {
        guard let idx = blacklistSelectedIndex, blacklistRules.indices.contains(idx) else { return }
        let removed = blacklistRules.remove(at: idx)
        blacklistSelectedIndex = nil
        log("已删除黑名单规则: \(removed)")
    }

    func clearBlacklist() {
        blacklistRules.removeAll()
        log("黑名单已清空")
    }

    func validateBlacklist() {
        var invalid: [String] = []
        for rule in blacklistRules {
            if (try? NSRegularExpression(pattern: rule)) == nil { invalid.append(rule) }
        }
        if invalid.isEmpty {
            log("✅ 全部 \(blacklistRules.count) 条黑名单规则验证通过")
        } else {
            log("⚠️ 以下规则不是合法正则: \(invalid.joined(separator: "；"))")
        }
    }

    // MARK: - Agents / local models

    static func agentSummaryText(for agents: [DetectedAgent]) -> String {
        let installed = agents.filter(\.isInstalled)
        if installed.isEmpty {
            return "未检测到任何已安装的智能体（共核对 \(agents.count) 个候选；可安装下方任一项或填自定义命令）"
        }
        return "已安装 \(installed.count) 个：\(installed.map(\.name).joined(separator: "、"))（共核对 \(agents.count) 个候选）"
    }

    /// Probes `--version` for every installed agent in parallel (5s
    /// timeout each) so one slow CLI cannot stall the whole list.
    func probeAgentVersions() async {
        let targets = agents.filter(\.isInstalled)
        guard !targets.isEmpty else { agentsDetecting = false; return }
        let found = await withTaskGroup(of: (String, String).self) { group in
            for agent in targets {
                group.addTask { (agent.name, await AgentDiscovery.probeVersion(of: agent)) }
            }
            var results: [(String, String)] = []
            for await result in group { results.append(result) }
            return results
        }
        for (name, version) in found where !version.isEmpty {
            if let idx = agents.firstIndex(where: { $0.name == name }) {
                agents[idx].version = version
            }
        }
        // Detection finishes with probing; clearing here (not only in
        // redetectAgents' task) keeps the flag from depending on which
        // of two overlapping probes happens to finish last.
        agentsDetecting = false
    }

    /// Re-runs discovery and updates the list immediately; versions fill
    /// in asynchronously. The summary is logged with counts so a click
    /// always produces visible feedback (previously only a bare
    /// "已重新检测" line, with the list above the button off-screen).
    func redetectAgents() {
        guard !agentsDetecting else { return }
        agentsDetecting = true
        agents = AgentDiscovery.detect()
        agentsLastDetectedAt = Date()
        agentsStatusText = Self.agentSummaryText(for: agents)
        if selectedAgent()?.isInstalled != true,
           let first = agents.first(where: { $0.isInstalled }) {
            selectedAgentName = first.name
        }
        let installed = agents.filter(\.isInstalled)
        log(installed.isEmpty
            ? "⚠️ 本机智能体检测完成：未发现已安装的智能体（已核对 \(agents.count) 个候选，见 设置的模型与智能体页未安装列表中的安装提示）"
            : "✅ 本机智能体检测完成：已安装 \(installed.count) 个（\(installed.map(\.name).joined(separator: "、"))），未安装 \(agents.count - installed.count) 个")
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.probeAgentVersions()
            self.agentsDetecting = false
        }
    }

    func selectedAgent() -> DetectedAgent? {
        agents.first { $0.name == selectedAgentName }
    }

    func scanLocalModels() async {
        let found = await Task.detached(priority: .userInitiated) { LocalModels.scanGGUFFiles() }.value
        ggufFiles = found
        if llamaCLIPath.isEmpty { llamaCLIPath = LocalModels.llamaCLIPath() ?? "" }
        log(found.isEmpty
            ? "本机模型扫描：未在常见目录发现 GGUF 文件（可用下方按钮选择任意 .gguf 文件）"
            : "本机模型扫描：发现 \(found.count) 个 GGUF 文件")
    }

    func probeLocalEndpoints() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ollama = await apiClient.listModels(config: APIConfig(
                name: "probe", provider: "Ollama（本机）", apiURL: "http://127.0.0.1:11434/api/generate"))
            let lmStudio = await apiClient.listModels(config: APIConfig(
                name: "probe", provider: "LM Studio（本机）", apiURL: "http://127.0.0.1:1234/v1/chat/completions"))
            var parts: [String] = []
            parts.append(ollama.isEmpty ? "Ollama 未运行或无模型" : "Ollama 模型：\(ollama.joined(separator: "、"))")
            parts.append(lmStudio.isEmpty ? "LM Studio 未运行或无模型" : "LM Studio 模型：\(lmStudio.joined(separator: "、"))")
            localEndpointStatus = parts.joined(separator: "；")
            log(localEndpointStatus)
        }
    }

    func queryModels() {
        guard let config = selectedConfig() else { log("⚠️ 没有可用的 API 配置"); return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let models = await apiClient.listModels(config: config)
            guard acceptModelQuery(models, for: config) else { return }
            log(models.isEmpty
                ? "查询模型：未返回列表（本地端点可能未运行，或该服务商不支持模型列表接口）"
                : "查询到 \(models.count) 个模型：\(models.prefix(8).joined(separator: "、"))")
        }
    }

    private static func sameModelConnection(_ lhs: APIConfig, _ rhs: APIConfig) -> Bool {
        lhs.id == rhs.id && lhs.provider == rhs.provider && lhs.apiURL == rhs.apiURL && lhs.apiKey == rhs.apiKey
    }

    @discardableResult
    func acceptModelQuery(_ models: [String], for origin: APIConfig) -> Bool {
        guard selectedConfigID == origin.id,
              let current = apiConfigs.first(where: { $0.id == origin.id }),
              Self.sameModelConnection(current, origin) else { return false }
        queriedConnection = origin
        queriedModels = models
        return true
    }

    func selectedConfig() -> APIConfig? {
        if let id = selectedConfigID, let c = apiConfigs.first(where: { $0.id == id }) {
            return c
        }
        return apiConfigs.first(where: { $0.enabled }) ?? apiConfigs.first
    }

    func providerDidChange(_ config: APIConfig) {
        if let idx = apiConfigs.firstIndex(where: { $0.id == config.id }) {
            let url = ConfutionConstants.providerDefaultURLs[config.provider]
                ?? ConfutionConstants.extendedDefaultURLs[config.provider]
            if let url { apiConfigs[idx].apiURL = url }
        }
    }

    // MARK: - Refactor pipeline (全量 / 增量 / Flutter)

    func buildRefactorPrompt(files: [SourceFileRef]) -> String {
        let root = candidateSourceRoot.isEmpty ? projectPath : candidateSourceRoot
        return RefactorRules.agentPrompt(files: files, protection: SymbolProtection.collect(root: root, unprotectedDirectories: unprotectedDirs))
    }

    nonisolated static func stripCodeFences(_ text: String) -> String {
        // Original _extract_code_blocks @0x100e46908 returns the first block,
        // including when the model surrounds it with explanatory text.
        if let regex = try? NSRegularExpression(pattern: #"```(?:objc|swift|text|objective-c|dart)\s*(.*?)```"#, options: .dotMatchesLineSeparators),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            if let firstNewline = t.firstIndex(of: "\n") { t = String(t[t.index(after: firstNewline)...]) }
            if t.hasSuffix("```") { t = String(t.dropLast(3)) }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func stopRun() {
        runTask?.cancel()
        activePermissionSessions.removeAll()
        denyAllPermissions()
        for runner in activeRunners.values { runner.terminate() }
        for client in activeACPClients.values {
            Task { await client.shutdown() }
        }
        // Keep Start disabled until children finish cancellation and restore sources.
        currentStatusText = "当前状态：正在停止…"
        executionLog("🛑 已请求停止处理")
    }

    /// Execution messages belong beside Start as well as in the global log.
    func executionLog(_ text: String) {
        log(text)
        appendExecutionOutput(text + "\n")
    }

    private func cannotStart(_ reason: String) {
        currentStatusText = "当前状态：未开始"
        executionLog("⚠️ " + reason)
    }

    func startRefactor(source: String) {
        startRefactor(source: source, retryPaths: nil)
    }

    private func startRefactor(source: String, retryPaths: Set<String>?) {
        guard canModifyFiles() else { return }
        clearExecutionLogs()
        let root = retryPaths != nil ? failedSourceRoot
            : (source == "flutter" ? flutterPath : (source == "incremental" ? rootForIncremental() : projectPath))
        guard !root.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            cannotStart("请先在基础配置选择项目目录")
            return
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root, isDirectory: &isDirectory), isDirectory.boolValue,
              FileManager.default.isReadableFile(atPath: root) else {
            cannotStart("项目目录不存在或无法读取，请重新选择：\(root)")
            return
        }
        let target: RefactorTarget
        do { target = try executionTarget() }
        catch { cannotStart(error.localizedDescription); return }
        let config = target.config
        activeRunBuildSettings = buildSettings
        let rules = blacklistRules
        let skip = max(0, skipFiles)
        let incrementalNames = gitChanged.filter { gitSelectedFiles.contains($0) }
        let refreshIncrementalSelection = source == "incremental" && retryPaths == nil &&
            (gitRangeNeedsApply || gitForceRescan || gitScanContext != root + "\n" + gitBaseCommit)
        let incrementalForce = gitForceRescan, incrementalBase = gitBaseCommit
        let incrementalStart = gitStartIndex, incrementalEnd = gitEndIndex
        isRunning = true
        runningTargetSummary = "\(config.displayName) · \(config.targetDescription)"
        progress = 0
        apiStatsText = "API使用统计：准备中，尚未调用模型"
        currentStatusText = "当前状态：正在扫描项目…"
        executionLog("准备AI重构：\(config.displayName) / \(config.targetDescription)")
        executionLog(retryPaths == nil ? "正在扫描当前目录，重新应用黑名单与跳过设置…"
            : "正在核对失败文件，仅重试指定项目；原有失败记录和候选会保留…")

        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                isRunning = false
                runTask = nil
                runningTargetSummary = nil
                activeRunBuildSettings = nil
            }
            var selectedIncrementalNames = incrementalNames
            if refreshIncrementalSelection {
                var names = gitChanged
                if incrementalForce || gitScanContext != root + "\n" + incrementalBase {
                    names = Array(Set(await GitScanner.changedFiles(projectPath: root, baseCommit: incrementalBase))).sorted()
                }
                guard !Task.isCancelled else {
                    currentStatusText = "当前状态：已停止"
                    return
                }
                if incrementalStart >= 0, incrementalEnd >= incrementalStart, incrementalStart < names.count {
                    selectedIncrementalNames = Array(names[incrementalStart...min(incrementalEnd, names.count - 1)])
                    executionLog("开始前已应用索引范围 \(incrementalStart)...\(min(incrementalEnd, names.count - 1))：\(selectedIncrementalNames.count) 个文件")
                } else {
                    selectedIncrementalNames = []
                    executionLog("⚠️ 索引范围无效，未选择文件（使用从 0 开始的闭区间）")
                }
                if rootForIncremental() == root, gitBaseCommit == incrementalBase {
                    gitChanged = names
                    gitScanContext = root + "\n" + incrementalBase
                    gitSelectedFiles = Set(selectedIncrementalNames)
                    if gitStartIndex == incrementalStart, gitEndIndex == incrementalEnd { gitRangeNeedsApply = false }
                }
            }
            let scan = await Task.detached(priority: .userInitiated) {
                if source == "flutter" { return FileScanner.scanDartFiles(root: root, blacklistRules: rules) }
                return FileScanner.scanSourceFiles(root: root, blacklistRules: rules)
            }.value
            guard !Task.isCancelled else {
                currentStatusText = "当前状态：已停止"
                executionLog("🛑 已停止准备，未调用模型")
                return
            }
            let files: [SourceFileRef]
            if let retryPaths {
                files = scan.files.filter { retryPaths.contains($0.relativePath) }
                let unavailable = retryPaths.subtracting(files.map(\.relativePath))
                if !unavailable.isEmpty {
                    executionLog("以下失败文件不存在、不可处理或已被黑名单过滤，保留记录：\(unavailable.sorted().joined(separator: "、"))")
                }
            } else if source == "incremental" {
                let selected = Set(selectedIncrementalNames)
                files = scan.files.filter { selected.contains($0.relativePath) }
            } else {
                files = Array(scan.files.dropFirst(skip))
                if source == "flutter", flutterPath == root {
                    flutterFiles = scan.files
                    flutterFiltered = scan.filtered
                } else if source != "flutter", projectPath == root {
                    scannedFiles = scan.files
                    filteredCount = scan.filtered
                    lastScanText = "共找到 \(scan.files.count) 个源文件（跳过前 \(skip) 个后处理 \(files.count) 个）"
                }
            }
            executionLog("扫描完成：\(scan.files.count) 个源文件，黑名单过滤 \(scan.filtered) 个，本次处理 \(files.count) 个")
            guard !files.isEmpty else {
                apiStatsText = "API使用统计：未调用模型"
                cannotStart(retryPaths != nil ? "没有可重试的文件，失败记录已保留，请检查原目录和黑名单"
                    : (source == "incremental" ? "没有选中的可处理文件，请检查增量选择与黑名单" : "没有可处理的文件，请检查目录、黑名单和跳过数量（\(skip)）"))
                return
            }
            // Commit a fresh run only after preparation succeeds. Refresh,
            // cancellation during scanning and invalid starts never erase results.
            if retryPaths == nil {
                candidates.removeAll()
                failedRefactorResults.removeAll()
                candidateSourceRoot = root
                failedFiles.removeAll()
                selectedFailedFiles.removeAll()
                failedSourceRoot = root
                failedSource = source
            }
            currentStatusText = "当前状态：正在分析公开接口…"
            executionLog("🚀 开始AI重构处理…（共 \(files.count) 个文件）")
            if config.isLocalAgentProvider {
                await runAgentRefactor(target: target, files: files, root: root)
            } else if config.provider == "本地 GGUF 模型" {
                let ggufSnapshot = target.ggufFiles
                let llamaSnapshot = target.llamaCLI
                await runPerFileRefactor(config: config, files: files, root: root) { _, _, prompt in
                    let modelPath = try LocalModels.resolveGGUFPath(selected: config.model, discovered: ggufSnapshot)
                    guard !llamaSnapshot.isEmpty else {
                        throw APIClientError.other("未找到 llama-cli 或 GGUF 模型文件，请先在 设置的模型与智能体页检测本机模型")
                    }
                    return try await LocalModels.runGGUF(
                        llamaCLI: llamaSnapshot, modelPath: modelPath, prompt: prompt,
                        maxTokens: min(config.maxOutputTokens, ConfutionConstants.maxTokensPerRequest))
                }
            } else {
                let client = apiClient
                await runPerFileRefactor(config: config, files: files, root: root) { _, _, prompt in
                    return try await client.callWithRetry(config: config, prompt: prompt) { msg in
                        Task { @MainActor in self.executionLog(msg) }
                    }
                }
            }
        }
    }

    private func rootForIncremental() -> String {
        !projectPath.isEmpty ? projectPath : (!flutterPath.isEmpty ? flutterPath : "")
    }

    private enum RefactorFileOutcome: Sendable {
        case success(code: String, detail: String, sourceData: Data)
        case failure(String, FailedRefactorResult?)
        case cancelled
    }

    func runPerFileRefactor(
        config: APIConfig,
        files: [SourceFileRef],
        root: String,
        returnsSource: Bool = false,
        delivery: RefactorRules.Delivery = .apiResponse,
        generate: @escaping @Sendable (SourceFileRef, String, String) async throws -> String
    ) async {
        await progressClearTask?.value
        guard !isCheckingCompilationRecovery, compilationRecoveryIssues.isEmpty else {
            currentStatusText = "当前状态：编译恢复需要处理，已停止"
            return
        }
        let checkpointEpoch = progressCheckpointEpoch
        let shouldResume = resumeProgress
        let runBlacklist = blacklistRules
        let totalFiles = files.count
        let runBuildSettings = activeRunBuildSettings ?? buildSettings
        executionLog("正在分析公开接口与符号保护…")
        let excludedDirectories = unprotectedDirs
        let protection = await Task.detached(priority: .userInitiated) {
            SymbolProtection.collect(root: root, unprotectedDirectories: excludedDirectories)
        }.value
        executionLog("已分析公开接口：\(protection.identifiers.count) 个受保护符号；启用注释清理、URL保护、语言专属重构规则和结果校验")
        let checkpointContext: String?
        do {
            checkpointContext = try RefactorProgressStore.context(config: config, build: runBuildSettings,
                blacklist: runBlacklist, unprotectedDirectories: excludedDirectories,
                protection: protection, returnsSource: returnsSource, delivery: delivery)
        } catch {
            checkpointContext = nil
            executionLog("无法建立进度上下文：\(error.localizedDescription)")
        }
        var pendingFiles: [SourceFileRef] = []
        var resumed = 0
        do {
            if !shouldResume { try await refactorProgressStore.clear(root: root) }
            for file in files {
                try Task.checkCancellation()
                if shouldResume, let checkpointContext,
                   let source = try? Data(contentsOf: URL(fileURLWithPath: file.absolutePath)),
                   let candidate = try await refactorProgressStore.candidate(root: root, context: checkpointContext,
                        relativePath: file.relativePath, source: source) {
                    try Task.checkCancellation()
                    candidates[file.absolutePath] = candidate
                    failedRefactorResults.removeValue(forKey: file.absolutePath)
                    failedFiles.removeAll { $0 == file.relativePath }
                    selectedFailedFiles.remove(file.relativePath)
                    resumed += 1
                    executionLog("\(file.relativePath)：已从校验通过的进度恢复候选，跳过模型请求")
                } else { pendingFiles.append(file) }
            }
        } catch is CancellationError {
            currentStatusText = "当前状态：已停止"
            return
        } catch {
            // A damaged checkpoint must never prevent processing the real file.
            executionLog("无法恢复进度，本次重新处理：\(error.localizedDescription)")
            pendingFiles = files
            resumed = 0
        }
        let files = pendingFiles
        progress = totalFiles == 0 ? 0 : Double(resumed) / Double(totalFiles)
        let range = ConfutionConstants.concurrentLimitRange
        let configuredLimit = min(max(config.concurrentLimit, range.lowerBound), range.upperBound)
        // Each agent file has its own workspace, process and approval queue entry.
        // GGUF stays serial to avoid duplicating model memory.
        let serialRuntime = config.provider == "本地 GGUF 模型"
        let limit = serialRuntime ? 1 : configuredLimit
        executionLog("文件处理并发：\(limit)；同一文件的代码块按顺序处理")
        if serialRuntime && configuredLimit > 1 {
            executionLog("GGUF 模型逐文件执行，避免重复加载模型；本机智能体与 HTTP 服务按配置并发")
        }
        var consecutiveFailures = 0
        var done = resumed
        var succeeded = resumed
        var failed = 0
        var stoppedForFailures = false
        var stoppedForCancellation = false
        var stoppedForRecovery = false
        await withTaskGroup(of: (SourceFileRef, RefactorFileOutcome).self) { group in
            var next = 0
            while next < min(limit, files.count) && !Task.isCancelled {
                let file = files[next]
                group.addTask {
                    let outcome = await self.prepareRefactorCandidate(config: config, file: file,
                        root: root, protection: protection, returnsSource: returnsSource, delivery: delivery,
                        runBuildSettings: runBuildSettings, generate: generate)
                    return (file, outcome)
                }
                next += 1
            }
            while let (file, outcome) = await group.next() {
                // Recovery conflicts take precedence over cancellation, so the
                // original-byte journal remains visible even after Stop.
                if !compilationRecoveryIssues.isEmpty {
                    if !stoppedForRecovery { executionLog("🛑 原始源码未能恢复，已停止生成并取消其余文件；请先处理编译恢复记录") }
                    stoppedForRecovery = true
                    group.cancelAll()
                    if case .failure(let message, let retained) = outcome {
                        if let retained { failedRefactorResults[file.absolutePath] = retained }
                        if !failedFiles.contains(file.relativePath) { failedFiles.append(file.relativePath) }
                        failed += 1
                        done += 1
                        executionLog("❌ \(file.relativePath) 处理失败：\(message)")
                    }
                    continue
                }
                if Task.isCancelled || stoppedForFailures {
                    group.cancelAll()
                    continue
                }
                switch outcome {
                case .success(let code, let detail, let sourceData):
                    if let checkpointContext, progressCheckpointEpoch == checkpointEpoch {
                        do {
                            try await refactorProgressStore.save(root: root, context: checkpointContext,
                                relativePath: file.relativePath, source: sourceData, candidate: code)
                        } catch {
                            executionLog("\(file.relativePath)：候选已生成，但进度保存失败：\(error.localizedDescription)")
                        }
                    }
                    if !compilationRecoveryIssues.isEmpty {
                        stoppedForRecovery = true
                        group.cancelAll()
                        continue
                    }
                    if Task.isCancelled {
                        stoppedForCancellation = true
                        group.cancelAll()
                        continue
                    }
                    candidates[file.absolutePath] = code
                    failedRefactorResults.removeValue(forKey: file.absolutePath)
                    failedFiles.removeAll { $0 == file.relativePath }
                    selectedFailedFiles.remove(file.relativePath)
                    succeeded += 1
                    consecutiveFailures = 0
                    if !detail.isEmpty { executionLog("\(file.relativePath)：\(detail)") }
                    if candidates.count == 1 {
                        executionLog("已生成候选结果，可在完成后点「应用候选到文件」写入（写入前会备份原文件）")
                    }
                case .failure(let message, let retained):
                    if let retained { failedRefactorResults[file.absolutePath] = retained }
                    if !failedFiles.contains(file.relativePath) { failedFiles.append(file.relativePath) }
                    failed += 1
                    consecutiveFailures += 1
                    executionLog("❌ \(file.relativePath) 处理失败：\(message)")
                    if consecutiveFailures == ConfutionConstants.consecutiveFailureWarning {
                        executionLog("⚠️ 已连续 \(consecutiveFailures) 个文件处理失败，继续失败将自动停止任务")
                    }
                    if consecutiveFailures >= ConfutionConstants.consecutiveFailureStop {
                        stoppedForFailures = true
                        group.cancelAll()
                        executionLog("🚨 连续 \(consecutiveFailures) 个文件处理失败，🛑 自动停止任务")
                    }
                case .cancelled:
                    // A provider may cancel itself without cancelling the run.
                    // Stop queuing files in either case; cancellation isn't a failure.
                    stoppedForCancellation = true
                    group.cancelAll()
                    return
                }
                done += 1
                progress = totalFiles == 0 ? 0 : Double(done) / Double(totalFiles)
                apiStatsText = "API使用统计：\(config.name) 已完成 \(done)/\(totalFiles)"
                if !stoppedForFailures && next < files.count {
                    let file = files[next]
                    group.addTask {
                        let outcome = await self.prepareRefactorCandidate(config: config, file: file,
                            root: root, protection: protection, returnsSource: returnsSource, delivery: delivery,
                            runBuildSettings: runBuildSettings, generate: generate)
                        return (file, outcome)
                    }
                    next += 1
                }
            }
        }
        apiStatsText = "API使用统计：\(config.name) 本次成功 \(succeeded)/\(totalFiles)，本次失败 \(failed)，待重试 \(failedFiles.count)"
        if stoppedForRecovery || !compilationRecoveryIssues.isEmpty {
            currentStatusText = "当前状态：编译恢复需要处理，已停止"
        } else if Task.isCancelled || stoppedForCancellation {
            currentStatusText = "当前状态：已停止"
            executionLog("🛑 任务已取消：本次生成 \(succeeded) 个候选，未完成 \(totalFiles - done) 个文件；失败记录已保留")
        } else if stoppedForFailures {
            currentStatusText = "当前状态：连续失败，已停止"
        } else {
            currentStatusText = failedFiles.isEmpty ? "当前状态：已完成" : (succeeded == 0 ? "当前状态：本次全部失败，请查看日志" : "当前状态：已完成（仍有失败文件）")
            executionLog("处理完成：本次成功生成 \(succeeded) 个候选，失败 \(failed) 个；失败列表剩余 \(failedFiles.count) 个")
        }
        if !failedFiles.isEmpty { executionLog("失败文件可在执行控制页查看并重试") }
    }

    private func prepareRefactorCandidate(
        config: APIConfig, file: SourceFileRef, root: String,
        protection: SymbolProtection, returnsSource: Bool, delivery: RefactorRules.Delivery,
        runBuildSettings: BuildValidationSettings,
        generate: @escaping @Sendable (SourceFileRef, String, String) async throws -> String
    ) async -> RefactorFileOutcome {
        guard !Task.isCancelled, compilationRecoveryIssues.isEmpty else { return .cancelled }
        currentStatusText = "当前状态：处理 \(file.relativePath)"
        do {
            try Task.checkCancellation()
            let sourceData = try Data(contentsOf: URL(fileURLWithPath: file.absolutePath))
            guard let text = String(data: sourceData, encoding: .utf8) else {
                throw APIClientError.other("源码不是 UTF-8 文本")
            }
            let isDart = file.absolutePath.hasSuffix(".dart")
            let withoutComments = isDart ? text : OriginalCommentProcessor.removeComments(text,
                nestedBlockComments: file.absolutePath.hasSuffix(".swift"))
            var sensitive = OriginalSensitiveDataProcessor()
            let protectedCode = sensitive.protect(withoutComments, filePath: file.absolutePath)
            let limit = isDart ? ConfutionConstants.flutterMaxInputTokensDefault : config.maxInputTokens
            let chunks = try await SourceChunker.prepare(code: protectedCode, file: file, tokenLimit: limit)
            if chunks.count > 1 { executionLog("\(file.relativePath)：按声明拆为\(chunks.count)个代码块，输入上限\(limit) Tokens") }
            var responses: [String] = []
            for (index, chunk) in chunks.enumerated() {
                try Task.checkCancellation()
                if chunks.count > 1 { currentStatusText = "当前状态：\(file.relativePath)（\(index + 1)/\(chunks.count)块）" }
                let prompt = RefactorRules.prompt(file: file, code: chunk.code, protection: protection,
                    fragmentContext: chunk.wholeFile ? nil : chunk.context, delivery: delivery)
                currentStatusText = "当前状态：等待模型响应 \(file.relativePath)（\(index + 1)/\(chunks.count)块）"
                executionLog("调用 \(config.displayName)：\(file.relativePath)（\(index + 1)/\(chunks.count)块）")
                let response = try await generate(file, chunk.code, prompt)
                try Task.checkCancellation()
                guard let cleaned = RefactorResponse.code(from: response, isDart: isDart,
                    returnsSource: returnsSource, original: chunk.code) else {
                    throw APIClientError.other("模型返回内容中未找到有效源码")
                }
                guard !cleaned.isEmpty else { throw APIClientError.other("模型返回为空") }
                responses.append(cleaned)
            }
            let cleaned = try SourceChunker.merge(original: protectedCode, chunks: chunks, replacements: responses)
            if cleaned.isEmpty { throw APIClientError.other("模型返回为空") }
            // Protected declarations may legitimately be unchanged fragments.
            // Judge whether refactoring happened only after the full file merges.
            if config.isLocalAgentProvider,
               cleaned.trimmingCharacters(in: .whitespacesAndNewlines) == protectedCode.trimmingCharacters(in: .whitespacesAndNewlines) {
                throw APIClientError.other("智能体未返回有效修改，完整源码未改变；未生成候选")
            }
            for mapping in sensitive.mappings where !cleaned.contains(mapping.anchor) {
                throw APIClientError.other("模型删除了敏感数据锚点 \(mapping.anchor)，未接受该结果")
            }
            let restored = sensitive.restore(cleaned)
            currentStatusText = "当前状态：正在校验 \(file.relativePath)"
            executionLog("已收到模型结果，正在校验：\(file.relativePath)")
            let check = await RefactorValidation.validate(code: restored, file: file, root: root, buildSettings: runBuildSettings, compiler: projectCompiler)
            recordCompilationRecoveryIssues(check.recoveryIssues)
            guard check.recoveryIssues.isEmpty else {
                // Keep the model response available without performing another
                // filesystem write while the source journal is unresolved.
                return .failure(check.detail, .init(code: restored, detail: check.detail, backupPath: nil))
            }
            try Task.checkCancellation()
            guard check.accepted else {
                var backupPath: String?
                var detail = check.detail
                do {
                    let savedPath = try FailedRefactorResult.saveBackup(code: restored, sourcePath: file.absolutePath, root: root)
                    backupPath = savedPath
                    detail += "\n按原版策略保留重构结果：\(savedPath)；未接受为可应用候选，可在失败列表预览差异、修复后重试"
                } catch is CancellationError {
                    return .cancelled
                } catch {
                    detail += "\n失败结果备份未能保存：\(error.localizedDescription)；本次结果仍保留在失败列表，可预览差异"
                }
                return .failure(detail, .init(code: restored, detail: detail, backupPath: backupPath))
            }
            return .success(code: restored, detail: check.detail, sourceData: sourceData)
        } catch is CancellationError {
            return .cancelled
        } catch {
            if Task.isCancelled { return .cancelled }
            return .failure(error.localizedDescription, nil)
        }
    }

    private func runAgentRefactor(target: RefactorTarget, files: [SourceFileRef], root: String) async {
        executionLog("本机智能体按配置并行处理独立临时副本，结果经统一校验后进入候选列表")
        let delivery: RefactorRules.Delivery = target.command.isEmpty && target.agent?.execKind == "aider" ? .agentFileEdit : .agentResponse
        await runPerFileRefactor(config: target.config, files: files, root: root, returnsSource: true, delivery: delivery) { file, code, prompt in
            try await self.generateUsingLocalAgent(target: target, file: file, code: code, prompt: prompt)
        }
    }

    private func generateUsingLocalAgent(target: RefactorTarget, file: SourceFileRef, code: String, prompt: String) async throws -> String {
        try Task.checkCancellation()
        guard target.permissionPolicy != "自动拒绝" else {
            throw APIClientError.other("权限策略为自动拒绝，未启动智能体；请在设置的通用页更改")
        }
        let workspace = try AgentWorkspace(file: file, code: code)
        defer { workspace.remove() }
        let permissionSession = UUID()
        activePermissionSessions.insert(permissionSession)
        defer {
            endPermissionSession(permissionSession)
            activeRunners.removeValue(forKey: permissionSession)
            activeACPClients.removeValue(forKey: permissionSession)
        }
        let root = workspace.directory.path
        let output = AgentOutputBuffer()
        let response = AgentResponseBuffer()
        // At most ten UI publishes a second, even for very chatty agents.
        let outputPump = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) }
                catch { break }
                self?.appendExecutionOutput(output.take())
            }
        }
        defer { outputPump.cancel(); appendExecutionOutput(output.take()) }
        let appendOut: @Sendable (String) -> Void = { text in
            if !text.isEmpty { output.append("[\(file.relativePath)] \(text)\(text.hasSuffix("\n") ? "" : "\n")") }
        }
        if !target.command.isEmpty {
            let launch = try acpLaunch(for: target)
            let client = ACPClient(cwd: root, fullAccess: target.permissionPolicy == "自动允许") { title, detail in
                await self.requestPermission(title: title, detail: "\(file.relativePath)\n\(detail)", sessionID: permissionSession, policy: target.permissionPolicy)
            }
            activeACPClients[permissionSession] = client
            var consumer: Task<Void, Never>?
            do {
                let stream = try await client.start(executable: launch.executable, arguments: launch.arguments, environment: launch.environment)
                consumer = Task {
                    for await chunk in stream {
                        appendOut(chunk)
                        if !chunk.contains("\n") { appendOut("") }
                    }
                }
                _ = try await client.runPrompt(prompt, model: target.config.model, effort: target.config.agentEffort ?? "")
                response.replace(await client.assistantResponse())
                await client.shutdown()
                await consumer?.value
            } catch {
                await client.shutdown()
                await consumer?.value
                throw error
            }
            try Task.checkCancellation()
            return try workspace.candidate(response: response.text)
        }

        guard let agent = target.agent, agent.isInstalled else {
            throw APIClientError.other("未检测到所选本机智能体，请先在 设置的模型与智能体页检测")
        }

        if agent.execKind != nil {
            guard await requestPermission(title: "启动 \(agent.name) · \(file.relativePath)",
                detail: "此直连 CLI 使用非交互模式。本次批准允许该文件任务以 Full access 执行，不能逐次审批其工具调用；如需逐次审批，请配置支持 ACP 的入口。",
                sessionID: permissionSession, policy: target.permissionPolicy) else {
                throw APIClientError.other("已拒绝智能体本轮执行权限，未生成候选")
            }
            try Task.checkCancellation()
        }

        if agent.execKind == "codex", let cli = agent.cliPath {
            executionLog("使用 \(agent.name) 直连：codex exec（一次性会话，沿用本机配置与登录；接收完整源码后生成候选）")
            let runner = LineStreamProcess()
            activeRunners[permissionSession] = runner
            let code = await DirectCLI.runCodexExec(binary: cli, cwd: root, prompt: prompt, model: target.config.model, effort: target.config.agentEffort ?? "", runner: runner, onResponse: response.replace, onText: appendOut)
            guard code == 0 else { throw APIClientError.other("Codex退出码 \(code)，请查看输出") }
            try Task.checkCancellation()
            return try workspace.candidate(response: response.text)
        }
        if agent.execKind == "claude", let cli = agent.cliPath {
            executionLog("使用 \(agent.name) 直连：claude -p（沿用本机登录状态）")
            let runner = LineStreamProcess()
            activeRunners[permissionSession] = runner
            let code = await DirectCLI.runClaudeExec(binary: cli, cwd: root, prompt: prompt, model: target.config.model, effort: target.config.agentEffort ?? "", runner: runner, onResponse: response.replace, onText: appendOut)
            guard code == 0 else { throw APIClientError.other("Claude Code退出码 \(code)，请查看输出") }
            try Task.checkCancellation()
            return try workspace.candidate(response: response.text)
        }
        if agent.execKind == "aider", let cli = agent.cliPath {
            executionLog("使用 \(agent.name) 直连：aider --message-file（处理临时副本，不自动提交）")
            let code = await DirectCLI.runAiderExec(
                binary: cli, cwd: root, prompt: prompt,
                files: [file.relativePath], model: target.config.model, effort: target.config.agentEffort ?? "", onText: appendOut)
            guard code == 0 else { throw APIClientError.other("Aider退出码 \(code)，请查看输出") }
            try Task.checkCancellation()
            return try workspace.candidate(response: response.text, allowUnchangedFile: true)
        }
        guard agent.hasTransport else {
            throw APIClientError.other("\(agent.name)暂无已确认的直连协议，请填写该智能体的自定义ACP命令")
        }

        // ACP transport (opencode acp / codex-acp / claude-code-acp / gemini / goose)
        let launch = try acpLaunch(for: target)
        let client = ACPClient(cwd: root, fullAccess: target.permissionPolicy == "自动允许") { title, detail in
            await self.requestPermission(title: title, detail: "\(agent.name) · \(file.relativePath)\n\(detail)", sessionID: permissionSession, policy: target.permissionPolicy)
        }
        activeACPClients[permissionSession] = client
        var consumer: Task<Void, Never>?
        do {
            let stream = try await client.start(executable: launch.executable, arguments: launch.arguments, environment: launch.environment)
            consumer = Task {
                for await chunk in stream { appendOut(chunk) }
            }
            _ = try await client.runPrompt(prompt, model: target.config.model, effort: target.config.agentEffort ?? "")
            response.replace(await client.assistantResponse())
            await client.shutdown()
            await consumer?.value
        } catch {
            await client.shutdown()
            await consumer?.value
            throw error
        }
        try Task.checkCancellation()
        return try workspace.candidate(response: response.text)
    }

    func applyCandidates() {
        let paths = Set(candidates.keys)
        var originals: [String: Data] = [:]
        for path in paths { originals[path] = try? Data(contentsOf: URL(fileURLWithPath: path)) }
        applyReviewedCandidates(paths: paths, expectedCandidates: candidates, originals: originals)
    }

    /// A successful preview is a snapshot, not permission to overwrite later edits.
    func applyReviewedCandidates(paths: Set<String>, expectedCandidates: [String: String], originals: [String: Data]) {
        guard canModifyFiles(), !paths.isEmpty else { return }
        guard previewIsCurrent(paths: paths, expectedCandidates: expectedCandidates, originals: originals) else { return }
        let selected = expectedCandidates.filter { paths.contains($0.key) }
        let root = candidateSourceRoot.isEmpty ? projectPath : candidateSourceRoot
        let settings = buildSettings
        let useMain = candidateOutputUseMainDirectory
        let outputDirectory = candidateOutputDirectory
        isRunning = true
        candidateBuildStatus = settings.performsBuildValidation
            ? "正在构建验证所选 \(paths.count) 个候选…" : "完整编译验证已关闭，正在核对所选候选…"
        currentStatusText = "当前状态：候选校验中…"
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isRunning = false; runTask = nil }
            let result = await projectCompiler.validateCandidates(candidates: selected, root: root, settings: settings)
            recordCompilationRecoveryIssues(result.recoveryIssues)
            candidateBuildStatus = result.detail
            executionLog(result.detail)
            guard result.accepted, compilationRecoveryIssues.isEmpty, !Task.isCancelled else {
                currentStatusText = "当前状态：未应用候选，请检查构建日志"
                return
            }
            guard previewIsCurrent(paths: paths, expectedCandidates: expectedCandidates, originals: originals) else { return }
            let applied = writeCandidates(paths: paths, rootPath: root, useMainDirectory: useMain,
                outputDirectory: outputDirectory, originals: originals)
            currentStatusText = applied == paths.count ? "当前状态：候选应用完成"
                : (applied == 0 ? "当前状态：候选未应用，请检查写入日志" : "当前状态：部分候选未应用，请检查写入日志")
        }
    }

    private func previewIsCurrent(paths: Set<String>, expectedCandidates: [String: String], originals: [String: Data]) -> Bool {
        for path in paths {
            guard let expected = expectedCandidates[path], let current = candidates[path],
                  Data(expected.utf8) == Data(current.utf8), let original = originals[path],
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)), data == original else {
                executionLog("⚠️ 文件或候选已变化，未应用，请重新预览差异：\((path as NSString).lastPathComponent)")
                candidateBuildStatus = "预览已过期，请重新预览"
                return false
            }
        }
        return true
    }

    func validateCandidateBuild() {
        guard canModifyFiles(), !candidates.isEmpty else { return }
        let snapshot = candidates
        let root = candidateSourceRoot.isEmpty ? projectPath : candidateSourceRoot
        let settings = buildSettings
        isRunning = true
        candidateBuildStatus = settings.performsBuildValidation ? "正在合并所有候选执行构建…" : "完整编译验证已关闭"
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isRunning = false; runTask = nil }
            let result = await projectCompiler.validateCandidates(candidates: snapshot, root: root, settings: settings)
            recordCompilationRecoveryIssues(result.recoveryIssues)
            candidateBuildStatus = result.detail
            executionLog(result.detail)
        }
    }

    func performCodeSwitch(root: String, entries: [CodeSwitchService.Entry], paths: Set<String>, direction: CodeSwitchService.Direction) {
        guard canModifyFiles(), !paths.isEmpty else { return }
        isRunning = true
        currentStatusText = "当前状态：正在切换代码版本…"
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isRunning = false; runTask = nil }
            let work = Task.detached(priority: .userInitiated) {
                CodeSwitchService.perform(root: root, entries: entries, selectedPaths: paths, direction: direction)
            }
            let report = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            for line in report.logs { executionLog(line) }
            for line in report.failures { executionLog("❌ " + line) }
            currentStatusText = Task.isCancelled ? "当前状态：代码切换已停止"
                : "当前状态：已切换 \(report.changedPaths.count) 个，未切换 \(report.failures.count) 个"
            // Any previously reviewed candidate now needs a fresh diff against
            // the switched source; applyReviewedCandidates verifies its bytes.
            candidateBuildStatus = "代码版本已切换，应用候选前请重新预览和构建验证"
        }
    }

    private func writeCandidates(paths: Set<String>, rootPath: String, useMainDirectory: Bool,
                                 outputDirectory: String, originals: [String: Data]) -> Int {
        guard !candidates.isEmpty else { executionLog("⚠️ 没有可应用的候选结果"); return 0 }
        var applied = 0
        for (path, text) in candidates where paths.contains(path) {
            do {
                let source = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
                guard !rootPath.isEmpty else { throw APIClientError.other("无法确定候选代码的源码目录") }
                let root = URL(fileURLWithPath: rootPath).standardizedFileURL.resolvingSymlinksInPath()
                let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
                guard source.path.hasPrefix(prefix) else {
                    throw APIClientError.other("候选文件不在源码目录内")
                }
                guard let original = originals[path], try Data(contentsOf: source) == original else {
                    throw APIClientError.other("源码已变化，请重新预览后应用")
                }
                let destination: URL
                if useMainDirectory {
                    destination = source
                } else {
                    guard !outputDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw APIClientError.other("请先选择自定义输出目录")
                    }
                    let outputRoot = URL(fileURLWithPath: outputDirectory).standardizedFileURL.resolvingSymlinksInPath()
                    destination = outputRoot.appendingPathComponent(String(source.path.dropFirst(prefix.count)))
                        .standardizedFileURL.resolvingSymlinksInPath()
                    let outputPrefix = outputRoot.path.hasSuffix("/") ? outputRoot.path : outputRoot.path + "/"
                    guard destination.path.hasPrefix(outputPrefix) else {
                        throw APIClientError.other("输出文件越过了自定义目录")
                    }
                }
                let fm = FileManager.default
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: destination.path) {
                    // A failed backup must prevent replacing the original.
                    let backup = URL(fileURLWithPath: destination.path + ConfutionConstants.backupSuffix)
                    if fm.fileExists(atPath: backup.path) {
                        let existing = try Data(contentsOf: destination)
                        try existing.write(to: backup, options: .atomic)
                    } else {
                        try fm.copyItem(at: destination, to: backup)
                    }
                }
                try text.write(to: destination, atomically: true, encoding: .utf8)
                candidates.removeValue(forKey: path)
                applied += 1
                do {
                    let removed = try FailedRefactorResult.removeHistory(sourcePath: path, root: rootPath)
                    if removed > 0 { executionLog("已清理 \((path as NSString).lastPathComponent) 的 \(removed) 份失败历史备份") }
                } catch {
                    executionLog("⚠️ 结果已应用，部分失败历史未清理：\(error.localizedDescription)")
                }
            } catch {
                executionLog("❌ 写入 \((path as NSString).lastPathComponent) 失败：\(error.localizedDescription)")
            }
        }
        executionLog("已写入 \(applied) 个候选，剩余 \(candidates.count) 个；覆盖已有文件前已备份为 .confution-bak")
        return applied
    }

    func retryFailedFiles() {
        guard !isRunning else { log("⚠️ 请等待处理和停止清理完成后再重试"); return }
        retryFailedFiles(paths: Set(failedFiles))
    }

    func retrySelectedFailedFiles() {
        guard !isRunning else { log("⚠️ 请等待处理和停止清理完成后再重试"); return }
        retryFailedFiles(paths: selectedFailedFiles.intersection(failedFiles))
    }

    private func retryFailedFiles(paths: Set<String>) {
        guard !paths.isEmpty else { executionLog("⚠️ 没有选中可重试的失败文件"); return }
        guard !failedSourceRoot.isEmpty else {
            executionLog("⚠️ 失败记录缺少原项目目录，已保留记录；请重新开始任务")
            return
        }
        startRefactor(source: failedSource, retryPaths: paths)
    }

    func refreshFailedFiles() {
        // The failed list is task state, not a view of log text or scanned files.
        // Preserve order and selection even while a retry is producing results.
        var seen = Set<String>()
        failedFiles = failedFiles.filter { seen.insert($0).inserted }
        selectedFailedFiles.formIntersection(failedFiles)
        log("失败文件列表已刷新：\(failedFiles.count) 个，已选 \(selectedFailedFiles.count) 个")
    }

    func setFailedFileSelected(_ path: String, selected: Bool) {
        guard !isRunning, failedFiles.contains(path) else { return }
        if selected { selectedFailedFiles.insert(path) }
        else { selectedFailedFiles.remove(path) }
    }

    func selectAllFailedFiles() {
        guard !isRunning else { return }
        selectedFailedFiles = Set(failedFiles)
    }

    func deselectFailedFiles() {
        guard !isRunning else { return }
        selectedFailedFiles.removeAll()
    }

    func clearFailedFiles() {
        guard !isRunning else { return }
        failedFiles.removeAll()
        selectedFailedFiles.removeAll()
        failedRefactorResults.removeAll()
        failedSourceRoot = ""
        log("失败列表已清空；原文件与已生成候选保持不变")
    }

    // MARK: - 增量混淆 (Git)

    func scanGitChanges() {
        Task { await loadGitChanges(applyRange: false, force: true) }
    }

    func processGitChanges() {
        let force = gitForceRescan
        Task { await loadGitChanges(applyRange: true, force: force) }
    }

    /// Paths are lexically sorted, and indices form a zero-based closed range.
    /// Manual file selection after applying this range remains authoritative.
    func loadGitChanges(applyRange: Bool, force: Bool) async {
        let root = rootForIncremental(), base = gitBaseCommit
        guard !root.isEmpty else { log("⚠️ 请先在基础配置选择项目目录"); return }
        guard !isRunning else { log("⚠️ 正在处理文件，请完成后再更改变更选择"); return }
        let context = root + "\n" + base
        let generation = UUID()
        gitScanGeneration = generation
        let start = gitStartIndex, end = gitEndIndex
        if force || gitScanContext != context {
            let names = await GitScanner.changedFiles(projectPath: root, baseCommit: base)
            guard generation == gitScanGeneration, rootForIncremental() == root, gitBaseCommit == base, !isRunning else { return }
            gitChanged = Array(Set(names)).sorted()
            gitScanContext = context
            log("Git 扫描完成：\(gitChanged.count) 个变更文件")
        }
        if applyRange {
            guard start >= 0, end >= start, start < gitChanged.count else {
                gitSelectedFiles = []; gitSelected = nil; gitDiffText = "索引范围无效，未选择文件"
                log("⚠️ 索引范围无效；请使用从 0 开始的闭区间")
                return
            }
            gitSelectedFiles = Set(gitChanged[start...min(end, gitChanged.count - 1)])
            if gitStartIndex == start, gitEndIndex == end { gitRangeNeedsApply = false }
            log("已应用索引范围 \(start)...\(min(end, gitChanged.count - 1))：选中 \(gitSelectedFiles.count) 个文件")
        } else { gitSelectedFiles = Set(gitChanged) }
        gitSelected = gitChanged.first { gitSelectedFiles.contains($0) }
        if let first = gitSelected { await selectGitFile(first) }
        else { gitDiffText = "没有可预览的变更文件" }
    }

    func selectGitFile(_ file: String) async {
        gitSelected = file
        let root = rootForIncremental()
        gitDiffText = await GitScanner.diffText(projectPath: root, baseCommit: gitBaseCommit, file: file)
        if gitDiffText.isEmpty { gitDiffText = "该文件没有文本差异（可能为新增未跟踪文件）" }
    }

    // MARK: - Flutter

    func browseAndScanFlutter() {
        guard let path = pickDirectory(current: flutterPath) else { return }
        flutterPath = path
        scanFlutter()
    }

    func scanFlutter() {
        guard !flutterPath.isEmpty else { log("⚠️ 请先选择 Flutter 项目目录"); return }
        let root = flutterPath
        let rules = blacklistRules
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await Task.detached(priority: .userInitiated) {
                FileScanner.scanDartFiles(root: root, blacklistRules: rules)
            }.value
            flutterFiles = result.files
            flutterFiltered = result.filtered
            log("Flutter 扫描完成：\(result.files.count) 个 Dart 文件，已过滤黑名单 \(result.filtered) 个")
        }
    }

    // MARK: - Pod 改名

    func browsePodProject() {
        guard let path = pickDirectory(current: podProjectPath) else { return }
        podProjectPath = path
        scanPods()
    }

    func scanPods() {
        guard !podProjectPath.isEmpty else { log("⚠️ 请先选择项目目录"); return }
        let podfile = (podProjectPath as NSString).appendingPathComponent("Podfile")
        let parsed = PodScanner.parsePodfile(at: podfile)
        pods = parsed
        podfilePathText = FileManager.default.fileExists(atPath: podfile) ? "Podfile: \(podfile)" : "Podfile: 未找到"
        let podsDir = (podProjectPath as NSString).appendingPathComponent("Pods")
        podsDirText = FileManager.default.fileExists(atPath: podsDir) ? "Pods目录: \(podsDir)" : "Pods目录: 未扫描（本地 Pod 可能尚未执行 pod install）"
        let local = parsed.filter { $0.type == "本地" }.count
        log("Pod 扫描完成：本地 Pod \(local) 个，远程 Pod \(parsed.count - local) 个")
    }

    func applyPodSmartNames() {
        for idx in pods.indices where pods[idx].selected && pods[idx].type == "本地" {
            pods[idx].newName = PodScanner.smartName(
                for: pods[idx].name, strategy: podSmartStrategy, parameter: podSmartParameter)
        }
        log("已按「\(podSmartStrategy)」为选中 Pod 生成新名称（参数：\(podSmartParameter)）")
    }

    func executePodRename() {
        guard canModifyFiles() else { return }
        let targets = pods.filter { $0.type == "本地" && $0.selected && $0.newName != $0.name && !$0.newName.isEmpty }
        guard !targets.isEmpty else { log("⚠️ 没有待重命名的 Pod（请勾选并填写新名称）"); return }
        let root = podProjectPath, snapshot = pods
        startFileWork(title: "Pod 重命名", work: {
            try Task.checkCancellation()
            // PodRenameRules owns its full backup and rollback transaction.
            let result = try PodRenameRules.execute(root: root, pods: snapshot)
            var report = SourceFileOperations.Report()
            report.changed = result.changedFiles.count
            report.messages = result.logs
            report.append("✅ 本地 Pod 重命名完成：\(result.renamedPods) 个 Pod，更新 \(result.changedFiles.count) 个文件")
            return report
        }) { [weak self] report in
            guard let self else { return }
            for message in report.messages { log(message) }
            if podProjectPath == root { scanPods() }
        }
    }

    // MARK: - Swift 类重命名

    func browseSwiftProject() {
        guard let path = pickDirectory(current: swiftPath) else { return }
        swiftPath = path
        scanSwiftClasses()
    }

    func scanSwiftClasses() {
        guard !swiftPath.isEmpty, canModifyFiles() else { log("⚠️ 请先选择目录并等待当前任务完成"); return }
        let root = swiftPath, rules = blacklistRules
        isRunning = true
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isRunning = false; runTask = nil }
            let worker = Task.detached(priority: .userInitiated) {
                let scan = FileScanner.scanSourceFiles(root: root, blacklistRules: rules)
                try Task.checkCancellation()
                let files = scan.files.filter { $0.absolutePath.hasSuffix(".swift") }
                let result = await SwiftClassScanner.extractClasses(in: files, minLength: ConfutionConstants.swiftMinClassNameLength)
                try Task.checkCancellation()
                return result
            }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                guard swiftPath == root else { return }
                swiftClasses = result.classes
                swiftMapping = []
                swiftStatusText = "已检测到 \(result.classes.count) 个类"
                if result.usedFallback {
                    log("未找到 SourceKitten，未猜测 class/struct 名称；请安装后重试")
                }
                swiftLogText = RecentLogText.tail(swiftLogText + "\n扫描完成：共发现 \(result.classes.count) 个 Swift 类。")
                log(swiftStatusText)
            } catch { log(Task.isCancelled ? "🛑 已停止 Swift 类扫描" : "❌ 扫描失败：" + error.localizedDescription) }
        }
    }

    func generateSwiftMapping() {
        let words: SwiftNamingRules.WordLists
        do {
            words = swiftWordListsDirectory.isEmpty ? .builtIn : try SwiftWordListStore.prepareAndLoad(
                directory: URL(fileURLWithPath: swiftWordListsDirectory, isDirectory: true))
        } catch {
            let message = "词库读取失败，未生成映射：\(error.localizedDescription)"
            swiftStatusText = message
            swiftLogText += "\n" + message
            log("❌ " + message)
            return
        }
        let usable = swiftClasses.filter { !SwiftClassScanner.isSystemClass($0.name) }
        var reserved = Set(swiftClasses.map(\.name))
        swiftMapping = usable.map { found in
            let generated = SwiftRenameRules.uniqueGeneratedName(reserved: reserved) {
                SwiftNamingRules.generatedName(prefix: swiftPrefix, strategy: swiftStrategy, wordLists: words)
            }
            reserved.insert(generated)
            return NameMapping(oldName: found.name, newName: generated)
        }
        log("已为 \(swiftMapping.count) 个类生成映射（前缀 \(swiftPrefix)，策略 \(swiftStrategy)）")
    }

    func validateSwiftMapping() {
        let news = swiftMapping.map { $0.newName }
        let duplicates = news.count - Set(news).count
        log(duplicates == 0
            ? "✅ 验证通过：\(swiftMapping.count) 条映射无重名冲突"
            : "⚠️ 验证发现 \(duplicates) 条重名映射，请重新生成")
    }

    func applySwiftRename() {
        guard !swiftMapping.isEmpty else { log("⚠️ 请先扫描并生成映射"); return }
        let root = swiftPath.isEmpty ? projectPath : swiftPath
        guard !root.isEmpty else { log("⚠️ 请先选择项目目录"); return }
        let mappings = swiftMapping, rules = blacklistRules
        startFileWork(title: "Swift 类重命名", work: {
            SourceFileOperations.rename(root: root, rules: rules, mappings: mappings, swift: true)
        }) { [weak self] report in
            guard let self else { return }
            for message in report.messages { log(message) }
            log("\(report.cancelled ? "🛑 已停止" : (report.failures == 0 ? "✅ 完成" : "⚠️ 部分未完成"))：Swift 类重命名写入 \(report.changed) 个文件，错误 \(report.failures) 个；原文已备份")
        }
    }

    // MARK: - OC 方法名混淆

    func browseOCProject() {
        guard let path = pickDirectory(current: ocPath) else { return }
        ocPath = path
        scanOCMethods()
    }

    func scanOCMethods() {
        guard !ocPath.isEmpty, !isRunning else { log("⚠️ 请先选择目录并等待当前任务完成"); return }
        let root = ocPath, rules = blacklistRules
        let prefixes = ocFilterPrefixesText.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        startFileWork(title: "扫描 OC 方法", work: {
            var report = SourceFileOperations.Report()
            let files = FileScanner.scanFiles(root: root, blacklistRules: rules, extensions: ConfutionConstants.ocMethodSourceExtensions).files
            let sources = files.compactMap { file in
                (try? String(contentsOfFile: file.absolutePath, encoding: .utf8)).map { (text: $0, filePath: file.absolutePath) }
            }
            try Task.checkCancellation()
            let protected = MethodRenameRules.protectedMethods(in: sources)
            report.preview = OCMethodScanner.extractMethodNames(files: files, filterPrefixes: prefixes).filter { !protected.contains($0) }.joined(separator: "\n")
            return report
        }) { [weak self] report in
            guard let self else { return }
            ocMethods = report.preview.split(separator: "\n").map(String.init)
            ocMapping = []
            log("OC 方法扫描完成：\(ocMethods.count) 个方法名")
        }
    }

    func generateOCMapping() {
        let root = ocPath.isEmpty ? projectPath : ocPath
        let rules = blacklistRules, methods = ocMethods, prefix = ocPrefix, output = ocMappingText
        startFileWork(title: "生成 OC 映射", work: {
            let files = FileScanner.scanFiles(root: root, blacklistRules: rules, extensions: ConfutionConstants.ocMethodSourceExtensions).files
            let sources = files.compactMap { file in
                (try? String(contentsOfFile: file.absolutePath, encoding: .utf8)).map { (text: $0, filePath: file.absolutePath) }
            }
            try Task.checkCancellation()
            let protected = MethodRenameRules.protectedMethods(in: sources)
            var report = SourceFileOperations.Report()
            report.preview = methods.filter { !protected.contains($0) }.joined(separator: "\n")
            return report
        }) { [weak self] report in
            guard let self else { return }
            ocMapping = report.preview.split(separator: "\n").enumerated().map { idx, name in
                NameMapping(oldName: String(name), newName: "\(prefix)\(10000 + idx)")
            }
            let text = ocMapping.map { "\($0.oldName)=\($0.newName)" }.joined(separator: "\n")
            log("已生成 \(ocMapping.count) 条 OC 方法映射")
            if !output.isEmpty {
                Task {
                    do {
                        try await Task.detached { try Data(text.utf8).write(to: URL(fileURLWithPath: output), options: .atomic) }.value
                        log("✅ OC 映射已导出：" + output)
                    } catch { log("❌ OC 映射导出失败：" + error.localizedDescription) }
                }
            }
        }
    }

    func applyOCMapping(mappings: [NameMapping]) {
        let root = ocPath.isEmpty ? projectPath : ocPath
        guard !root.isEmpty, !mappings.isEmpty else { log("⚠️ 请先选择目录并生成映射"); return }
        let rules = blacklistRules
        startFileWork(title: "OC 方法替换", work: {
            SourceFileOperations.rename(root: root, rules: rules, mappings: mappings, swift: false)
        }) { [weak self] report in
            guard let self else { return }
            for message in report.messages { log(message) }
            log("\(report.cancelled ? "🛑 已停止" : (report.failures == 0 ? "✅ 完成" : "⚠️ 部分未完成"))：OC 方法替换写入 \(report.changed) 个文件，错误 \(report.failures) 个")
        }
    }

    func rollbackOC() {
        let reversed = ocMapping.map { NameMapping(oldName: $0.newName, newName: $0.oldName) }
        guard !reversed.isEmpty else { log("⚠️ 没有可回滚的映射"); return }
        applyOCMapping(mappings: reversed)
    }

    // MARK: - 代码注入

    func injectStopNote() {
        guard isRunning else { return }
        injectionLogText = RecentLogText.tail(injectionLogText + "\n🛑 已请求停止注入；当前文件安全提交后停止，不再处理后续文件")
        stopRun()
    }

    func browseInjectionProject() {
        guard let path = pickDirectory(current: injectionPath) else { return }
        injectionPath = path
    }

    func runInjection() {
        guard !injectionPath.isEmpty else { log("⚠️ 请先选择项目目录"); return }
        guard injProcessObjC else {
            injectionLogText = RecentLogText.tail(injectionLogText + "\n未选择 Objective-C，未修改文件；当前未提供 Swift 注入")
            return
        }
        let settings = CodeInjector.Settings(ratio: injRatio, complexity: injComplexity, position: injPosition,
            deadCode: injDeadCode, flatten: injFlatten, randomized: injRandomized,
            filterPatterns: injFilterText.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        let root = injectionPath, rules = blacklistRules
        startFileWork(title: "代码注入", work: {
            SourceFileOperations.inject(root: root, rules: rules, settings: settings)
        }) { [weak self] report in
            guard let self else { return }
            injectionStatsText = "方法总数：\(report.methods)\n注入方法：\(report.injected)\n注入比率：\(settings.ratio)%\n混淆复杂度：\(settings.complexity)\n注入位置：\(settings.position)"
            injectionPreviewText = report.preview.isEmpty ? "本次未写入注入结果" : report.preview
            let summary = report.cancelled ? "🛑 已停止注入" : (report.failures == 0 ? "✅ 注入完成" : "⚠️ 注入部分失败")
            injectionLogText = RecentLogText.tail(injectionLogText + "\n" + report.messages.joined(separator: "\n") + "\n\(summary)：共 \(report.injected) 处，写入 \(report.changed) 个文件，错误 \(report.failures) 个")
            log("\(summary)：成功写入 \(report.changed) 个文件，错误 \(report.failures) 个")
        }
    }

    // MARK: - 数据隐写

    func browseStegoSource() {
        if let path = pickFile() { stegoSourcePath = path }
    }

    func scanStegoCarriers() {
        guard !stegoCarrierDir.isEmpty else { log("⚠️ 请先选择载体文件目录"); return }
        let dir = stegoCarrierDir
        Task { @MainActor [weak self] in
            guard let self else { return }
            let found = await Task.detached(priority: .userInitiated) { FileScanner.scanCarriers(root: dir) }.value
            stegoCarriers = found
            stegoLogText += "\n扫描完成：发现 \(found.count) 个候选载体（DAT/BIN 可选为安全；媒体追加可能影响加载，JSON/PLIST/Lottie/SVGA 不支持写入）"
            log("隐写载体扫描完成：\(found.count) 个")
        }
    }

    private func ensureStegoKey() -> String {
        if stegoKey.isEmpty {
            // secrets.token_hex(16) in the original: 32 hex chars
            stegoKey = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
            stegoLogText += "\n已自动生成随机密钥（16 字节，32 个十六进制字符），请记录后妥善保管：\(stegoKey)"
        }
        return stegoKey
    }

    func embedStego() {
        guard canModifyFiles(), !stegoSourcePath.isEmpty else { return }
        let carriers = stegoCarriers.filter { $0.selected }.map(\.absolutePath)
        guard !carriers.isEmpty else { log("⚠️ 请先扫描并勾选至少一个载体"); return }
        let key = ensureStegoKey(), source = stegoSourcePath
        let compress = stegoCompress, encrypt = stegoEncrypt, size = stegoChunkSize
        isRunning = true
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isRunning = false; runTask = nil }
            let worker = Task.detached(priority: .userInitiated) {
                try StegoFileOperations.embed(source: source, carriers: carriers, key: key, compress: compress, encrypt: encrypt, chunkSize: size)
            }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                let used = Set(result.manifest.carriers)
                for index in stegoCarriers.indices { stegoCarriers[index].selected = used.contains(stegoCarriers[index].absolutePath) }
                stegoResultText = "隐写完成\n源文件 SHA-256：\(result.manifest.sha256)\n原始大小：\(result.manifest.originalSize) 字节\n分片数：\(result.manifest.totalChunks)\n已写入载体：\(result.manifest.carriers.count) 个\n清单：\(result.manifestPaths.joined(separator: "、"))\n原文备份：\(result.backupDirectory)"
                log("✅ 数据隐写完成：载体原文已备份，清单已保存")
            } catch {
                stegoResultText = "未完成隐写：" + error.localizedDescription
                stegoLogText = RecentLogText.tail(stegoLogText + "\n❌ " + stegoResultText)
                log("❌ " + stegoResultText)
            }
        }
    }

    func extractStego() {
        guard canModifyFiles() else { return }
        let selected = stegoCarriers.filter { $0.selected }.map(\.absolutePath)
        let paths = selected.isEmpty ? stegoCarriers.map(\.absolutePath) : selected
        guard !paths.isEmpty else { log("⚠️ 请先选择载体"); return }
        let source = stegoSourcePath, key = stegoKey
        isRunning = true
        runTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isRunning = false; runTask = nil }
            let worker = Task.detached(priority: .userInitiated) {
                try StegoFileOperations.extract(carriers: paths, source: source, key: key)
            }
            do {
                let result = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                stegoResultText = "提取完成\n还原文件：\(result.path)\n大小：\(result.count) 字节\nSHA-256：\(result.sha256)"
                stegoLogText = RecentLogText.tail(stegoLogText + "\n✅ CRC、分片及原文摘要校验通过，" + stegoResultText)
                log("✅ 隐写数据提取完成（清单校验通过）")
            } catch {
                stegoResultText = "未完成提取：" + error.localizedDescription
                stegoLogText = RecentLogText.tail(stegoLogText + "\n❌ " + stegoResultText)
                log("❌ " + stegoResultText)
            }
        }
    }

    func selectAllSafeCarriers() {
        for idx in stegoCarriers.indices {
            stegoCarriers[idx].selected = stegoCarriers[idx].safetyLevel == "high"
        }
    }
    func selectAllCarriers() {
        for idx in stegoCarriers.indices { stegoCarriers[idx].selected = true }
    }
    func selectNoCarriers() {
        for idx in stegoCarriers.indices { stegoCarriers[idx].selected = false }
    }
    var selectedCarrierCount: Int { stegoCarriers.filter { $0.selected }.count }
    var selectedCarrierKB: Int { stegoCarriers.filter { $0.selected }.reduce(0) { $0 + $1.size } / 1024 }
}
