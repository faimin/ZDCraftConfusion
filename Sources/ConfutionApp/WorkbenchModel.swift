import Foundation
import Observation
import ConfutionCore

@MainActor @Observable final class WorkbenchModel {
    let session = WorkbenchSession()
    var project: URL?
    var logs: [String] = ["基础工作台已就绪。业务工具尚未实现；不会发送源码。"]
    var lastJob: JobRecord?
    var history: [JobRecord] = []
    var transactions: [UUID] = []
    var errorMessage: String?
    var recoverySelection: TransactionSummary?
    private let jobs: JobStore
    private let changes: ChangeStore

    init() {
        let base = URL.applicationSupportDirectory.appendingPathComponent("ConfutionNative")
        jobs = JobStore(directory: base.appendingPathComponent("jobs"))
        changes = ChangeStore(storageDirectory: base.appendingPathComponent("transactions"))
    }

    func scan(_ root: URL) async {
        project = root
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        var job = JobRecord(projectRoot: root, toolID: "scan", status: .running)
        do {
            try await jobs.save(job)
            lastJob = job
            job.status = await session.scan(root: root)
            job.updatedAt = Date()
            try await jobs.save(job)
            if lastJob?.id == job.id { lastJob = job }
            history = try await jobs.history()
            log("扫描\(job.status == .succeeded ? "完成" : "结束")：\(root.lastPathComponent)")
        } catch { errorMessage = error.localizedDescription }
    }

    func refreshRecovery() async {
        do {
            transactions = try await changes.pendingTransactions()
            history = try await jobs.history()
            if lastJob == nil { lastJob = history.first }
            let diagnostics = await changes.recoveryDiagnostics
            let jobDiagnostics = await jobs.diagnostics
            if !(diagnostics + jobDiagnostics).isEmpty { errorMessage = "部分记录无法读取：\n" + (diagnostics + jobDiagnostics).joined(separator: "\n") }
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
            log("已恢复事务 \(summary.id)")
            await refreshRecovery()
        } catch { errorMessage = error.localizedDescription }
    }

    func log(_ text: String) {
        logs.append(text)
        if logs.count > 200 { logs.removeFirst(logs.count - 200) }
    }
}
