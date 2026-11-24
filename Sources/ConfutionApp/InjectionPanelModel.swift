import Foundation
import Observation
import ConfutionCore

@MainActor @Observable final class InjectionPanelModel {
    let review: RefactorPanelModel
    private let engine = SwiftInjection()
    private var generation: Task<RefactorCandidate, Error>?
    private var revision = UUID()
    private(set) var busy = false
    private(set) var diff = ""
    var status = "仅本机生成；不会发送源码，不会自动应用。"

    init(changeStore: ChangeStore) { review = RefactorPanelModel(changeStore: changeStore) }

    func generate(snapshot: ProjectSnapshot, path: String, seed: UInt64, complexity: Int) async {
        guard !busy, !review.isApplying else { return }
        reset()
        let current = revision
        busy = true
        let access = snapshot.root.startAccessingSecurityScopedResource()
        defer {
            if access { snapshot.root.stopAccessingSecurityScopedResource() }
            if revision == current { busy = false; generation = nil }
        }
        let task = Task { try await engine.generate(snapshot: snapshot, path: path, seed: seed, complexity: complexity) }
        generation = task
        do {
            let candidate = try await task.value
            guard revision == current else { return }
            review.candidates = [candidate]
            await review.validateSyntax(candidate)
            guard revision == current else { return }
            await review.show(candidate, root: snapshot.root)
            if revision == current, let preview = review.preview,
               case .text(let text) = try SourceTextDiff.render(original: preview.original, target: preview.replacement) {
                diff = text
            }
            if revision == current { status = "候选已生成。需审阅 Diff、确认风险，再单独应用；未完成工程构建/行为验证。" }
        } catch {
            if revision == current { status = "生成取消或失败：检查文件快照、语法、重复标记和限额；未修改项目。" }
        }
    }

    func reset() {
        generation?.cancel()
        generation = nil
        revision = UUID()
        busy = false
        diff = ""
        review.reset()
    }
}
