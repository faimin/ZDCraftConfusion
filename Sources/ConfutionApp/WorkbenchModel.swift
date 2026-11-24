import Foundation
import Observation
import ConfutionCore

@MainActor @Observable final class WorkbenchModel {
    let session = WorkbenchSession()
    var project: URL?
    var logs = WorkbenchLog()
    var logLevel: WorkbenchLogLevel?
    var logQuery = ""
    var filteredLogs: [WorkbenchLogEntry] { logs.filtered(level: logLevel, query: logQuery) }
    var lastJob: JobRecord?
    var history: [JobRecord] = []
    var transactions: [UUID] = []
    var errorMessage: String?
    var recoverySelection: TransactionSummary?
    var scanOptions = ScanOptions()
    var scanSettingsJSON = ""
    var scanSettingsStatus = "设置只影响下一次显式扫描；不会自动扫描或发送源码。"
    var recentProject: URL?
    private let preferences: ProjectPreferencesStore
    private var preferencesLoaded = false
    var loadingPreferences = false
    private let jobs: JobStore
    let changes: ChangeStore

    init() {
        let base = URL.applicationSupportDirectory.appendingPathComponent("ConfutionNative")
        jobs = JobStore(directory: base.appendingPathComponent("jobs"))
        changes = ChangeStore(storageDirectory: base.appendingPathComponent("transactions"))
        preferences = ProjectPreferencesStore(file: base.appendingPathComponent("project-preferences.json"))
        logs.append(.ready)
    }

    func scan(_ root: URL) async {
        // Freeze the explicitly requested scope before job persistence suspends.
        let requestedOptions = scanOptions
        project = root
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        var job = JobRecord(projectRoot: root, toolID: "scan", status: .running)
        do {
            try await jobs.save(job)
            lastJob = job
            job.status = await session.scan(root: root, options: requestedOptions)
            job.updatedAt = Date()
            try await jobs.save(job)
            if lastJob?.id == job.id { lastJob = job }
            history = try await jobs.history()
            logs.append(job.status == .succeeded ? .scanSucceeded : (job.status == .cancelled ? .scanCancelled : .scanFailed))
        } catch { logs.append(.scanFailed); errorMessage = error.localizedDescription }
    }

    func refreshRecovery() async {
        do {
            transactions = try await changes.pendingTransactions()
            history = try await jobs.history()
            if lastJob == nil { lastJob = history.first }
            let diagnostics = await changes.recoveryDiagnostics
            let jobDiagnostics = await jobs.diagnostics
            if !(diagnostics + jobDiagnostics).isEmpty { logs.append(.recordsUnreadable); errorMessage = "部分记录无法读取：\n" + (diagnostics + jobDiagnostics).joined(separator: "\n") }
        }
        catch { errorMessage = error.localizedDescription }
    }

    func selectRecovery(_ id: UUID) async {
        do { recoverySelection = try await changes.transactionSummary(id: id) }
        catch { errorMessage = error.localizedDescription }
    }

    func restore(_ summary: TransactionSummary) async {
        do {
            try await changes.restore(transactionID: summary.id)
            logs.append(.restored)
            await refreshRecovery()
        } catch { logs.append(.restoreFailed); errorMessage = error.localizedDescription }
    }

    func exportFilteredLogs() throws -> Data { try logs.export(level: logLevel, query: logQuery) }

    func importScanSettings() {
        guard !session.isScanning, !loadingPreferences else { return }
        do {
            let settings = try ScanSettings.importData(Data(scanSettingsJSON.utf8))
            scanOptions = settings.options
            scanSettingsStatus = "已导入扫描设置；现有快照未改变，请显式重新扫描。"
        } catch { scanSettingsStatus = "导入失败：格式、版本或限额无效；原设置未改变。" }
    }

    func exportScanSettings() {
        do {
            scanSettingsJSON = String(decoding: try ScanSettings(options: scanOptions).exportData(), as: UTF8.self)
            scanSettingsStatus = "已生成版本化 JSON；可复制保存。不包含路径、凭据、源码或发送授权。"
        } catch { scanSettingsStatus = "导出失败：请检查扫描设置。" }
    }

    func loadPreferences() async {
        guard !preferencesLoaded else { return }
        preferencesLoaded = true
        loadingPreferences = true
        defer { loadingPreferences = false }
        do {
            if let saved = try await preferences.load() {
                scanOptions = saved.options
                recentProject = try saved.resolveProject()
            }
        } catch { scanSettingsStatus = "保存的设置或项目授权不可用；请重新选择，不自动扫描。" }
    }

    func savePreferences() async {
        guard !loadingPreferences else { return }
        let options = scanOptions, root = project ?? recentProject
        do { try await preferences.save(options: options, project: root); recentProject = root; scanSettingsStatus = "已保存扫描设置和所选项目授权书签；重启不自动扫描。" }
        catch { scanSettingsStatus = "设置保存失败；损坏或未来版本记录不会覆盖。" }
    }
}
