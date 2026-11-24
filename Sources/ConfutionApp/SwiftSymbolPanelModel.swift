import Foundation
import Observation
import ConfutionCore

@MainActor @Observable final class SwiftSymbolPanelModel {
    let review: RefactorPanelModel
    var prefix = "cf_"
    var mappingJSON = ""
    var reuseMapping = false
    var useObjectiveC = false
    private(set) var busy = false
    var status = "编译器符号映射；不会自动写入。"
    private let engine = SwiftSymbolTool()
    private var operation: Task<SwiftSymbolResult, Error>?
    private var ocOperation: Task<ObjectiveCSymbolResult, Error>?
    private var revision = UUID()

    init(changeStore: ChangeStore) { review = RefactorPanelModel(changeStore: changeStore) }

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
        let task = Task { try await ObjectiveCSymbolTool().generate(snapshot: snapshot, prefix: prefix, mappingJSON: imported) }
        ocOperation = task
        do {
            let result = try await task.value
            guard revision == current else { return }
            mappingJSON = try result.mapping.json()
            review.candidates = result.candidates; review.syntaxResults = result.validations
            status = "Clang 已验证候选。仅单个自包含 .m；不支持头文件、框架、协议、属性、分类和动态 selector。需显式审阅应用。"
        } catch { if revision == current { status = "Clang 改写已阻断或取消；不支持的动态/依赖/多文件范围不会猜测替换。" } }
    }
}
