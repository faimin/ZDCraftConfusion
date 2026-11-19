import Foundation
import Observation
import ConfutionCore

@MainActor @Observable final class RefactorPanelModel {
    var providers: [ProviderConfiguration] = []
    var providerID: UUID?
    var paths: Set<String> = []
    var consent: SourceTransmissionConsent?
    var candidates: [RefactorCandidate] = []
    var failures: [RefactorFailure] = []
    var preview: ChangePreview?
    var syntaxResults: [String: SyntaxValidationResult] = [:]
    var isValidatingSyntax = false
    var busy = false
    var status = "选择扫描范围和服务商；确认前不会发送源码。"
    private let gate = RefactorConsentGate()
    private var operation: Task<Void, Never>?
    private var token = UUID()
    private var preparation = UUID()
    private var previewRequest = UUID()
    private let syntaxValidator = SwiftSyntaxValidator()
    private var syntaxOperation: Task<SyntaxValidationResult, Error>?
    private let prepareApproval: (@MainActor (ProjectSnapshot, [String], ProviderConfiguration) async throws -> SourceTransmissionConsent)?
    private let loadPreview: (@MainActor (RefactorCandidate, URL) async throws -> [ChangePreview])?

    init(prepareApproval: (@MainActor (ProjectSnapshot, [String], ProviderConfiguration) async throws -> SourceTransmissionConsent)? = nil,
         loadPreview: (@MainActor (RefactorCandidate, URL) async throws -> [ChangePreview])? = nil) {
        self.prepareApproval = prepareApproval
        self.loadPreview = loadPreview
    }

    func loadProviders() async {
        do {
            providers = try await ProviderStore(file: URL.applicationSupportDirectory.appending(path: "ConfutionNative/providers.json")).load()
        } catch { status = "服务配置无法读取，请先检查 AI 模型页面。" }
    }

    func prepare(_ snapshot: ProjectSnapshot) async {
        guard !busy, let provider = providers.first(where: { $0.id == providerID }) else { return }
        let request = UUID()
        preparation = request
        do {
            let approval: SourceTransmissionConsent
            if let prepareApproval { approval = try await prepareApproval(snapshot, Array(paths), provider) }
            else { approval = try await gate.prepare(snapshot: snapshot, paths: Array(paths), provider: provider) }
            guard preparation == request else { await gate.discard(id: approval.id); return }
            consent = approval
        } catch { if preparation == request { status = "请选择有效文件范围和服务配置。" } }
    }

    func confirm(_ approval: SourceTransmissionConsent) {
        guard !busy, !isValidatingSyntax, consent?.id == approval.id else { return }
        consent = nil
        busy = true
        candidates = []; failures = []; preview = nil
        syntaxResults = [:]
        let current = UUID()
        token = current
        previewRequest = UUID()
        status = "正在生成待审阅候选；不会写入项目。"
        operation = Task {
            let access = approval.snapshot.root.startAccessingSecurityScopedResource()
            defer {
                if access { approval.snapshot.root.stopAccessingSecurityScopedResource() }
                if token == current { busy = false; operation = nil }
            }
            do {
                // Re-read settings immediately before use; never forward a credential
                // under a changed or removed provider configuration.
                let saved = try await ProviderStore(file: URL.applicationSupportDirectory.appending(path: "ConfutionNative/providers.json")).load()
                guard saved.contains(approval.provider) else { throw ProviderError.invalidConfiguration }
                let credential = try await KeychainCredentialStore().read(providerID: approval.provider.id)
                try Task.checkCancellation()
                let backend = HTTPModelBackend(provider: approval.provider, credential: credential)
                let result = try await gate.confirm(id: approval.id, backend: backend)
                try Task.checkCancellation()
                guard token == current else { return }
                candidates = result.candidates
                failures = result.failures
                status = "候选 \(candidates.count) 个，失败 \(failures.count) 个。语法和行为未验证，应用入口尚未开放。"
            } catch {
                if token == current { status = "生成已停止或失败；未修改项目。请检查配置与文件快照。" }
            }
        }
    }

    func show(_ candidate: RefactorCandidate, root: URL) async {
        let current = token
        let request = UUID()
        previewRequest = request
        do {
            let store = ChangeStore(storageDirectory: URL.applicationSupportDirectory.appending(path: "ConfutionNative/transactions"))
            let items: [ChangePreview]
            if let loadPreview { items = try await loadPreview(candidate, root) }
            else { items = try await store.preview(.init(projectRoot: root, replacements: [candidate.replacement]), maxFileBytes: 1_048_576) }
            guard token == current, previewRequest == request else { return }
            preview = items.first
        } catch {
            guard token == current, previewRequest == request else { return }
            status = "文件已变化或无法读取；请重新扫描。"; preview = nil
        }
    }

    func reset() {
        let dismissed = consent?.id
        preparation = UUID()
        previewRequest = UUID()
        token = UUID()
        operation?.cancel(); operation = nil
        syntaxOperation?.cancel(); syntaxOperation = nil
        syntaxResults = [:]; isValidatingSyntax = false
        busy = false; consent = nil; preview = nil
        candidates = []; failures = []; paths = []
        status = "范围已重置；确认前不会发送源码。"
        if let dismissed { Task { await gate.discard(id: dismissed) } }
    }

    func validateSyntax(_ candidate: RefactorCandidate) async {
        guard !busy, !isValidatingSyntax,
              candidates.contains(where: { $0.replacement.relativePath == candidate.replacement.relativePath && $0.replacement.replacement == candidate.replacement.replacement }) else { return }
        let current = token
        isValidatingSyntax = true
        let task = Task { try await syntaxValidator.validate(candidate) }
        syntaxOperation = task
        defer { if token == current { isValidatingSyntax = false; syntaxOperation = nil } }
        do {
            let result = try await task.value
            guard token == current else { return }
            syntaxResults[candidate.replacement.relativePath] = result
        } catch {
            if token == current { status = "语法检查已取消或无法完成；未修改文件。" }
        }
    }
}
