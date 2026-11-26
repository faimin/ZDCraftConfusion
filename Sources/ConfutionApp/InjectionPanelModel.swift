import Foundation
import Observation
import ConfutionCore

@MainActor @Observable final class InjectionPanelModel {
    let review: RefactorPanelModel
    private let engine = SwiftInjection()
    private let ocEngine = ObjectiveCInjection()
    private let bodyEngine = SwiftBodyInjection()
    private let ocBodyEngine = ObjectiveCBodyInjection()
    var useMethodBody = false { didSet { if oldValue != useMethodBody { configurationChanged() } } }
    var includingSymbols = "" { didSet { if oldValue != includingSymbols { configurationChanged() } } }
    var excludingSymbols = "" { didSet { if oldValue != excludingSymbols { configurationChanged() } } }
    private var generation: Task<RefactorCandidate, Error>?
    private var batchGeneration: Task<[RefactorCandidate], Error>?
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
        let task = Task { try await generateCandidate(snapshot: snapshot, path: path, seed: seed, complexity: complexity) }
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

    private func configurationChanged() {
        reset()
        status = "配置已改变；旧候选已清除，请重新生成。"
    }

    func reset() {
        generation?.cancel()
        generation = nil
        batchGeneration?.cancel(); batchGeneration = nil
        revision = UUID()
        busy = false
        diff = ""
        review.reset()
    }

    func generateBatch(snapshot: ProjectSnapshot, paths: [String], seed: UInt64, complexity: Int) async {
        guard !busy, !review.isApplying else { return }
        reset()
        guard (1...32).contains(paths.count), Set(paths).count == paths.count else { status = "批量最多 32 个不重复文件。"; return }
        let current = revision
        busy = true
        let access = snapshot.root.startAccessingSecurityScopedResource()
        defer {
            if access { snapshot.root.stopAccessingSecurityScopedResource() }
            if revision == current { busy = false; batchGeneration = nil }
        }
        let task = Task {
            var candidates: [RefactorCandidate] = []
            var total = 0
            for path in paths.sorted() {
                try Task.checkCancellation()
                let item = try await generateCandidate(snapshot: snapshot, path: path, seed: seed, complexity: complexity)
                guard item.replacement.replacement.count <= 16 * 1_048_576 - total else { throw CandidateError.outputLimit }
                total += item.replacement.replacement.count
                candidates.append(item)
            }
            return candidates
        }
        batchGeneration = task
        do {
            let items = try await task.value
            guard revision == current else { return }
            review.candidates = items
            for item in items {
                await review.validateSyntax(item)
                guard revision == current else { return }
            }
            status = "已生成 \(items.count) 个候选；未写入。逐文件审阅后可统一备份应用；工程行为未验证。"
        } catch { if revision == current { review.reset(); status = "批量生成取消或失败；不发布部分候选、不修改项目。" } }
    }

    private func generateCandidate(snapshot: ProjectSnapshot, path: String, seed: UInt64, complexity: Int) async throws -> RefactorCandidate {
        let includes = includingSymbols.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let excludes = excludingSymbols.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard useMethodBody || (includes.isEmpty && excludes.isEmpty) else { throw SwiftInjectionError.unsupportedInput }
        if path.hasSuffix(".m") {
            if useMethodBody {
                return try await ocBodyEngine.generate(snapshot: snapshot, path: path, seed: seed, complexity: complexity,
                    includingSymbols: includes, excludingSymbols: excludes)
            }
            return try await ocEngine.generate(snapshot: snapshot, path: path, seed: seed, complexity: complexity)
        }
        if useMethodBody {
            return try await bodyEngine.generate(snapshot: snapshot, path: path, seed: seed, complexity: complexity,
                includingSymbols: includes, excludingSymbols: excludes)
        }
        return try await engine.generate(snapshot: snapshot, path: path, seed: seed, complexity: complexity)
    }

}
