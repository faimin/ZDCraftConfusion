import Foundation
import Observation
import ConfutionCore

@MainActor @Observable final class SwiftSymbolPanelModel {
    let review: RefactorPanelModel
    var prefix = "cf_"
    var mappingJSON = ""
    var reuseMapping = false
    var useObjectiveC = false
    var useObjectiveCContext = false
    var contextApproval: BatchCandidateApplicationApproval?
    private let contextApplication: ObjectiveCContextApplication
    private let prepareContext: @Sendable (ProjectSnapshot, [RefactorCandidate]) async throws -> BatchCandidateApplicationApproval
    private var contextSnapshot: ProjectSnapshot?
    private var contextCandidates: [RefactorCandidate] = []
    private var contextPreparation: Task<BatchCandidateApplicationApproval, Error>?
    private(set) var busy = false
    var status = "编译器符号映射；不会自动写入。"
    private let engine = SwiftSymbolTool()
    private var operation: Task<SwiftSymbolResult, Error>?
    private var ocOperation: Task<ObjectiveCSymbolResult, Error>?
    private var revision = UUID()

    init(changeStore: ChangeStore) {
        review = RefactorPanelModel(changeStore: changeStore)
        let gate = ObjectiveCContextApplication(store: changeStore)
        contextApplication = gate
        prepareContext = { snapshot, candidates in try await gate.prepare(snapshot: snapshot, candidates: candidates) }
    }

    init(changeStore: ChangeStore, contextApplication: ObjectiveCContextApplication,
         prepareContext: @escaping @Sendable (ProjectSnapshot, [RefactorCandidate]) async throws -> BatchCandidateApplicationApproval) {
        review = RefactorPanelModel(changeStore: changeStore)
        self.contextApplication = contextApplication
        self.prepareContext = prepareContext
    }

    func prepareContextApplication() async {
        guard !busy, !review.isApplying, useObjectiveC, useObjectiveCContext,
              let snapshot = contextSnapshot, !contextCandidates.isEmpty else { return }
        discardContextApplication()
        busy = true
        let current = revision, candidates = contextCandidates
        let access = snapshot.root.startAccessingSecurityScopedResource()
        defer {
            if access { snapshot.root.stopAccessingSecurityScopedResource() }
            if revision == current { busy = false; contextPreparation = nil }
        }
        let gate = contextApplication
        let prepare = prepareContext
        let task = Task { try await prepare(snapshot, candidates) }
        contextPreparation = task
        do {
            let approval = try await task.value
            guard revision == current else { await gate.discard(id: approval.id); return }
            contextApproval = approval
            status = "已复核封闭上下文；请审阅全部文件并确认风险。"
        } catch { if revision == current { status = "上下文审阅已阻断或取消；原文、导入或根目录不可变化。" } }
    }

    func discardContextApplication() {
        guard !review.isApplying else { return }
        if contextPreparation != nil { revision = UUID(); busy = false }
        contextPreparation?.cancel()
        contextPreparation = nil
        let id = contextApproval?.id
        contextApproval = nil
        if let id { Task { await contextApplication.discard(id: id) } }
    }

    func confirmContextApplication(_ approval: BatchCandidateApplicationApproval, acknowledgesRisk: Bool) async {
        guard acknowledgesRisk, !busy, !review.isApplying, contextApproval?.id == approval.id else { return }
        review.isApplying = true
        defer { review.isApplying = false; contextApproval = nil }
        let access = approval.root.startAccessingSecurityScopedResource()
        defer { if access { approval.root.stopAccessingSecurityScopedResource() } }
        do {
            let transaction = try await contextApplication.confirm(id: approval.id)
            review.lastAppliedTransaction = transaction
            status = "已备份并应用上下文候选，事务 \(transaction)。工程构建及行为未验证，可在任务与恢复中恢复。"
        } catch { status = "上下文应用停止；不会强制覆盖外部修改。可能部分提交，请检查任务与恢复。" }
    }

    func generate(snapshot: ProjectSnapshot, kind: SwiftSymbolKind) async {
        guard !busy, !review.isApplying else { return }
        if useObjectiveC { await generateObjectiveC(snapshot: snapshot); return }
        reset()
        busy = true
        let current = revision
        let prefix = prefix, imported = reuseMapping ? mappingJSON : nil
        let access = snapshot.root.startAccessingSecurityScopedResource()
        defer {
            if access { snapshot.root.stopAccessingSecurityScopedResource() }
            if revision == current { busy = false; operation = nil }
        }
        let task = Task { try await engine.generate(snapshot: snapshot, kind: kind, prefix: prefix, mappingJSON: imported) }
        operation = task
        do {
            let result = try await task.value
            guard revision == current else { return }
            mappingJSON = try result.mapping.json()
            review.candidates = result.candidates
            for item in result.candidates {
                await review.validateSyntax(item)
                guard revision == current else { return }
            }
            status = "生成 \(result.mapping.entries.count) 条映射、\(result.candidates.count) 个候选。需审阅全部 Diff 并确认备份应用。"
        } catch { if revision == current { status = "已阻断或取消：检查标准库范围、动态接口、未解析引用、重名或映射身份。不修改源码。" } }
    }

    func reset() {
        guard !review.isApplying else { return }
        discardContextApplication()
        contextSnapshot = nil; contextCandidates = []
        operation?.cancel(); operation = nil
        ocOperation?.cancel(); ocOperation = nil
        revision = UUID(); busy = false
        review.reset()
    }

    private func generateObjectiveC(snapshot: ProjectSnapshot) async {
        reset(); busy = true
        let current = revision, prefix = prefix, imported = reuseMapping ? mappingJSON : nil
        let access = snapshot.root.startAccessingSecurityScopedResource()
        defer {
            if access { snapshot.root.stopAccessingSecurityScopedResource() }
            if revision == current { busy = false; ocOperation = nil }
        }
        let context = useObjectiveCContext
        let task = Task {
            if context { return try await ObjectiveCSymbolTool().generateContext(snapshot: snapshot, prefix: prefix, mappingJSON: imported) }
            return try await ObjectiveCSymbolTool().generate(snapshot: snapshot, prefix: prefix, mappingJSON: imported)
        }
        ocOperation = task
        do {
            let result = try await task.value
            guard revision == current else { return }
            mappingJSON = try result.mapping.json()
            review.candidates = result.candidates; review.syntaxResults = result.validations
            if context {
                contextSnapshot = snapshot; contextCandidates = result.candidates
                status = "Clang 已校验封闭 .h/.m 上下文；仅清单内本地导入，不支持框架/模块/协议/动态 selector。需独立审阅确认，不是通用工程重命名。"
                return
            }
            status = "Clang 已验证候选。仅单个自包含 .m；不支持头文件、框架、协议、属性、分类和动态 selector。需显式审阅应用。"
        } catch { if revision == current { status = "Clang 改写已阻断或取消；不支持的动态/依赖/多文件范围不会猜测替换。" } }
    }
}
