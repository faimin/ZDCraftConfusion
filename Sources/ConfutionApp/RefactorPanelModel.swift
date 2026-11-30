import Foundation
import Observation
import ConfutionCore

@MainActor @Observable final class RefactorPanelModel {
    var providers: [ProviderConfiguration] = []
    var providerID: UUID?
    var providerWeights: [UUID: Int] = [:]
    var weightedConsent: WeightedSourceConsent?
    private let weightedGate: WeightedRefactorConsentGate
    var paths: Set<String> = []
    var consent: SourceTransmissionConsent?
    var localConsent: LocalSourceConsent?
    var localModels: [LocalModelConfiguration] = []
    var localModelID: UUID?
    var useLocalModel = false
    var candidates: [RefactorCandidate] = []
    var failures: [RefactorFailure] = []
    var preview: ChangePreview?
    var syntaxResults: [String: SyntaxValidationResult] = [:]
    var typecheckResults: [String: SwiftTypecheckResult] = [:]
    var scopeValidation: SwiftScopeValidationResult?
    private var scopeOperation: Task<SwiftScopeValidationResult, Error>?
    private let scopeValidator = SwiftScopeValidator()
    var dartAnalysisResults: [String: DartAnalysisResult] = [:]
    private var dartAnalysisOperation: Task<DartAnalysisResult, Error>?
    var isValidatingSyntax = false
    var applicationApproval: CandidateApplicationApproval?
    var batchApplicationApproval: BatchCandidateApplicationApproval?
    var isApplying = false
    var lastAppliedTransaction: UUID?
    var busy = false
    var status = "选择扫描范围和服务商；确认前不会发送源码。"
    var saveCheckpoint = false
    /// Comma/whitespace separated identifiers; editing revokes every pending source approval.
    var protectedSymbolsText = "" {
        didSet { if oldValue != protectedSymbolsText { invalidatePendingSourceApprovals() } }
    }
    /// Opt-in lexical detection of runtime/IB/public names; toggling revokes pending approvals.
    var detectsDynamicSurfaces = false {
        didSet { if oldValue != detectsDynamicSurfaces { invalidatePendingSourceApprovals() } }
    }
    /// Optional UTF-8 byte budget for structure-bounded chunking; editing revokes pending approvals.
    var chunkBudgetText = "" {
        didSet { if oldValue != chunkBudgetText { invalidatePendingSourceApprovals() } }
    }
    var resumeCheckpointText = ""
    var lastCheckpointID: UUID?
    var checkpointIDs: [UUID] = []
    struct CheckpointRow: Identifiable, Sendable {
        let id: UUID
        let projectLabel: String
        let modelID: String
        let completedCount: Int
        let totalCount: Int
        let candidateBytes: Int
    }
    var checkpointList: [CheckpointRow] = []
    var checkpointPage = 0
    var checkpointListStatus = "仅浏览保存的元数据，不代表可以续作。"
    var loadingCheckpoints = false
    private var checkpointRefresh = UUID()
    var checkpointSummary: RefactorCheckpointSummary?
    var checkpointDeletion: RefactorCheckpointSummary?
    var isDeletingCheckpoint = false
    private let checkpointStore: RefactorCheckpointStore
    private let gate: RefactorConsentGate
    private var checkpointInspection = UUID()
    private let localGate: LocalRefactorConsentGate
    private var operation: Task<Void, Never>?
    private var token = UUID()
    private var preparation = UUID()
    private var previewRequest = UUID()
    private let syntaxValidator = SwiftSyntaxValidator()
    var dartExecutablePath = ""
    private let sourceContextCheck: (@Sendable () throws -> Void)?
    private let typecheckValidator = SwiftTypecheckValidator()
    private var typecheckOperation: Task<SwiftTypecheckResult, Error>?
    private let changeStore: ChangeStore
    private let application: CandidateApplication
    private var applicationRequest = UUID()
    private var previewRoot: URL?
    private var syntaxOperation: Task<SyntaxValidationResult, Error>?
    private let prepareApproval: (@MainActor (ProjectSnapshot, [String], ProviderConfiguration) async throws -> SourceTransmissionConsent)?
    private let loadPreview: (@MainActor (RefactorCandidate, URL) async throws -> [ChangePreview])?

    init(sourceContextCheck: (@Sendable () throws -> Void)? = nil,
         prepareApproval: (@MainActor (ProjectSnapshot, [String], ProviderConfiguration) async throws -> SourceTransmissionConsent)? = nil,
         loadPreview: (@MainActor (RefactorCandidate, URL) async throws -> [ChangePreview])? = nil,
          changeStore: ChangeStore = ChangeStore(storageDirectory: URL.applicationSupportDirectory.appending(path: "ConfutionNative/transactions")),
          checkpointStore: RefactorCheckpointStore = RefactorCheckpointStore(directory: URL.applicationSupportDirectory.appending(path: "ConfutionNative/checkpoints"))) {
        self.checkpointStore = checkpointStore
        self.sourceContextCheck = sourceContextCheck
        gate = RefactorConsentGate(checkpointStore: checkpointStore)
        localGate = LocalRefactorConsentGate(checkpointStore: checkpointStore)
        weightedGate = WeightedRefactorConsentGate(checkpointStore: checkpointStore)
        self.prepareApproval = prepareApproval
        self.loadPreview = loadPreview
        self.changeStore = changeStore
        application = CandidateApplication(store: changeStore)
    }

    func loadProviders() async {
        await refreshCheckpoints()
        do { localModels = try await LocalModelStore(file: URL.applicationSupportDirectory.appending(path: "ConfutionNative/local-models.json")).load() }
        catch { status = "本机模型配置无法读取。" }
        do {
            providers = try await ProviderStore(file: URL.applicationSupportDirectory.appending(path: "ConfutionNative/providers.json")).load()
        } catch { status = "服务配置无法读取，请先检查 AI 模型页面。" }
    }

    func refreshCheckpoints(page: Int = 0) async {
        let request = UUID()
        checkpointRefresh = request
        loadingCheckpoints = true
        defer { if checkpointRefresh == request { loadingCheckpoints = false } }
        do {
            guard page >= 0, page < 50 else { throw ProviderError.invalidConfiguration }
            let ids = try await checkpointStore.identifiers()
            let start = min(page * 20, ids.count)
            var rows: [CheckpointRow] = []
            var unreadable = 0
            for id in ids.dropFirst(start).prefix(20) {
                try Task.checkCancellation()
                guard checkpointRefresh == request else { return }
                do {
                    let summary = try await checkpointStore.summary(id: id)
                    rows.append(.init(id: id, projectLabel: summary.root.lastPathComponent,
                        modelID: summary.provenance.modelID, completedCount: summary.completedCount,
                        totalCount: summary.paths.count, candidateBytes: summary.candidateBytes))
                } catch is CancellationError { throw CancellationError() }
                catch { unreadable += 1 }
            }
            try Task.checkCancellation()
            guard checkpointRefresh == request else { return }
            checkpointIDs = ids
            checkpointList = rows
            checkpointPage = page
            checkpointListStatus = "第 \(page + 1) 页 · 每页最多 20 条 · 本页不可读取 \(unreadable) 条。仅记录元数据，未验证可续作。"
        } catch {
            guard checkpointRefresh == request else { return }
            checkpointIDs = []
            checkpointList = []
            checkpointListStatus = "检查点列表无法读取、已取消或超过 1000 条；不会删除记录。"
        }
    }

    func inspectCheckpoint() async {
        guard !busy, !isApplying else { return }
        let request = UUID()
        checkpointInspection = request
        checkpointSummary = nil
        let text = resumeCheckpointText.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            guard let id = UUID(uuidString: text) else { throw ProviderError.invalidConfiguration }
            let summary = try await checkpointStore.summary(id: id)
            guard checkpointInspection == request, resumeCheckpointText.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
            checkpointSummary = summary
        } catch {
            if checkpointInspection == request { status = "无法检查此记录：可能损坏、版本不支持或不可读取；未恢复、未发送。" }
        }
    }

    func selectCheckpoint(_ id: UUID) async {
        guard !busy, !isApplying, !isDeletingCheckpoint, !loadingCheckpoints,
              checkpointList.contains(where: { $0.id == id }) else { return }
        reset()
        resumeCheckpointText = id.uuidString
        await inspectCheckpoint()
    }

    func prepareCheckpointDeletion() {
        guard !busy, !isApplying, !isDeletingCheckpoint, consent == nil, localConsent == nil,
              let summary = checkpointSummary,
              UUID(uuidString: resumeCheckpointText.trimmingCharacters(in: .whitespacesAndNewlines)) == summary.id else { return }
        checkpointDeletion = summary
    }

    func cancelCheckpointDeletion() {
        guard !isDeletingCheckpoint else { return }
        checkpointDeletion = nil
    }

    func confirmCheckpointDeletion(_ summary: RefactorCheckpointSummary) async {
        guard !busy, !isApplying, !isDeletingCheckpoint,
              checkpointDeletion?.id == summary.id, checkpointDeletion?.revision == summary.revision else { return }
        isDeletingCheckpoint = true
        defer { isDeletingCheckpoint = false; checkpointDeletion = nil }
        do {
            try await checkpointStore.delete(id: summary.id, expectedRevision: summary.revision)
            if checkpointSummary?.id == summary.id { checkpointSummary = nil }
            if lastCheckpointID == summary.id { lastCheckpointID = nil }
            if UUID(uuidString: resumeCheckpointText.trimmingCharacters(in: .whitespacesAndNewlines)) == summary.id { resumeCheckpointText = "" }
            await refreshCheckpoints()
            status = "已删除所选检查点；项目、事务备份和内存候选均未修改。不保证磁盘安全擦除。"
        } catch { status = "未删除：记录已变化、损坏或不可访问；请重新检查详情。" }
    }

    private func invalidatePendingSourceApprovals() {
        preparation = UUID()
        discardWeighted()
        if let id = consent?.id { Task { await gate.discard(id: id) } }
        if let id = localConsent?.id { Task { await localGate.discard(id: id) } }
        consent = nil
        localConsent = nil
    }

    private func parsedProtection() -> RefactorProtection? {
        do { return try RefactorProtection.parse(protectedSymbolsText, detectsDynamicSurfaces: detectsDynamicSurfaces) }
        catch {
            status = "受保护标识符无效：最多 256 个，以逗号或空白分隔，每个为 1–128 字节 ASCII 标识符且不可重复；未发送源码。"
            return nil
        }
    }

    private func parsedChunking() -> RefactorChunking? {
        do { return try RefactorChunking.parse(chunkBudgetText) }
        catch {
            status = "分块上限无效：留空表示不分块，或填写 \(RefactorChunking.minimumBytes)–\(RefactorChunking.maximumBytes) 字节；未发送源码。"
            return nil
        }
    }

    func prepare(_ snapshot: ProjectSnapshot) async {
        guard checkpointDeletion == nil, !isDeletingCheckpoint, !busy, !isApplying else { return }
        guard let protection = parsedProtection(), let chunking = parsedChunking() else { return }
        if useLocalModel {
            guard !busy, !isApplying, let configuration = localModels.first(where: { $0.id == localModelID }) else { return }
            let request = UUID()
            preparation = request
            do {
                let approval: LocalSourceConsent
                let text = resumeCheckpointText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    guard let id = UUID(uuidString: text) else { throw ProviderError.invalidConfiguration }
                    approval = try await localGate.prepareResume(id: id, snapshot: snapshot, paths: Array(paths), configuration: configuration, protection: protection, chunking: chunking)
                } else {
                    approval = try await localGate.prepare(snapshot: snapshot, paths: Array(paths), configuration: configuration,
                        saveCheckpoint: saveCheckpoint, protection: protection, chunking: chunking)
                }
                guard preparation == request else { await localGate.discard(id: approval.id); return }
                localConsent = approval
            } catch { status = "本机配置或选择范围无效，请重新选择模型与运行时。" }
            return
        }
        guard !busy, !isApplying, let provider = providers.first(where: { $0.id == providerID }) else { return }
        let request = UUID()
        preparation = request
        do {
            let approval: SourceTransmissionConsent
            if let prepareApproval { approval = try await prepareApproval(snapshot, Array(paths), provider) }
            else if !resumeCheckpointText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let id = UUID(uuidString: resumeCheckpointText.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw ProviderError.invalidConfiguration }
                approval = try await gate.prepareResume(id: id, snapshot: snapshot, paths: Array(paths), provider: provider, protection: protection, chunking: chunking)
            } else {
                approval = try await gate.prepare(snapshot: snapshot, paths: Array(paths), provider: provider,
                    saveCheckpoint: saveCheckpoint, protection: protection, chunking: chunking)
            }
            guard preparation == request else { await gate.discard(id: approval.id); return }
            consent = approval
        } catch { if preparation == request { status = "请选择有效文件范围和服务配置。" } }
    }

    func prepareWeighted(_ snapshot: ProjectSnapshot) async {
        guard !busy, !isApplying, !isValidatingSyntax, !useLocalModel, checkpointDeletion == nil else { return }
        guard let protection = parsedProtection(), let chunking = parsedChunking() else { return }
        let resumeText = resumeCheckpointText.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = UUID()
        preparation = request
        let selected = providers.compactMap { provider -> WeightedProvider? in
            guard let weight = providerWeights[provider.id], weight > 0 else { return nil }
            return .init(provider: provider, weight: weight)
        }
        if !resumeText.isEmpty {
            // One checkpoint UUID per originally reviewed destination; weights are ignored on resume.
            let parts = resumeText.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
            let ids = parts.compactMap(UUID.init(uuidString:))
            do {
                guard !ids.isEmpty, ids.count == parts.count else { throw ProviderError.invalidConfiguration }
                let item = try await weightedGate.prepareResume(ids: ids, snapshot: snapshot, providers: selected.map(\.provider),
                    protection: protection, chunking: chunking)
                guard preparation == request else { await weightedGate.discard(id: item.id); return }
                weightedConsent = item
            } catch {
                if preparation == request {
                    status = "无法续作多服务检查点：每个原目标需对应一个检查点 UUID（逗号分隔），并勾选完全相同的服务；项目、受保护标识符与分块设置须一致。未发送源码。"
                }
            }
            return
        }
        do {
            let item = try await weightedGate.prepare(snapshot: snapshot, paths: Array(paths), providers: selected,
                saveCheckpoint: saveCheckpoint, protection: protection, chunking: chunking)
            guard preparation == request else { await weightedGate.discard(id: item.id); return }
            weightedConsent = item
        } catch { if preparation == request { status = "请选择文件及有效的服务权重（1–100）；未发送源码。" } }
    }

    func discardWeighted() {
        if let id = weightedConsent?.id { Task { await weightedGate.discard(id: id) } }
        weightedConsent = nil
        preparation = UUID()
    }

    func confirmWeighted(_ approval: WeightedSourceConsent) {
        guard !busy, !isApplying, !isValidatingSyntax, weightedConsent?.id == approval.id else { return }
        weightedConsent = nil
        busy = true
        candidates = []; failures = []; preview = nil
        syntaxResults = [:]; typecheckResults = [:]; dartAnalysisResults = [:]; scopeValidation = nil
        let current = UUID()
        token = current; previewRequest = UUID()
        status = "仅向已审阅的目标生成候选，不自动转发或写入项目。"
        operation = Task {
            let access = approval.snapshot.root.startAccessingSecurityScopedResource()
            defer {
                if access { approval.snapshot.root.stopAccessingSecurityScopedResource() }
                if token == current { busy = false; operation = nil }
            }
            do {
                let saved = try await ProviderStore(file: URL.applicationSupportDirectory.appending(path: "ConfutionNative/providers.json")).load()
                guard approval.assignments.allSatisfy({ saved.contains($0.provider) }) else { throw ProviderError.invalidConfiguration }
                var backends: [UUID: any ModelBackend] = [:]
                for assignment in approval.assignments {
                    let provider = assignment.provider
                    let credential = try await KeychainCredentialStore().read(providerID: provider.id)
                    try Task.checkCancellation()
                    backends[provider.id] = RetryingModelBackend(backend: ScheduledModelBackend(
                        backend: HTTPModelBackend(provider: provider, credential: credential), providerID: provider.id, policy: provider.schedulingPolicy))
                }
                let result = try await weightedGate.confirm(id: approval.id, backends: backends, beforeRequest: sourceContextCheck)
                try Task.checkCancellation()
                guard token == current else { return }
                candidates = result.candidates; failures = result.failures
                if result.checkpointIDs.isEmpty {
                    status = "候选 \(candidates.count) 个，失败 \(failures.count) 个；未跨目标重试、未保存检查点、未写入项目。"
                } else {
                    status = "候选 \(candidates.count) 个，失败 \(failures.count) 个；未跨目标重试、未写入项目。每个目标一个检查点（续作时一并填写）：\(result.checkpointIDs.map(\.uuidString).joined(separator: ", "))"
                    await refreshCheckpoints()
                }
            } catch { if token == current { status = "多服务生成停止或失败；未写入项目。" } }
        }
    }

    func confirm(_ approval: SourceTransmissionConsent) {
        guard !busy, !isApplying, !isValidatingSyntax, consent?.id == approval.id else { return }
        consent = nil
        busy = true
        candidates = []; failures = []; preview = nil
        syntaxResults = [:]; typecheckResults = [:]; dartAnalysisResults = [:]
        scopeValidation = nil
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
                try sourceContextCheck?()
                let backend = RetryingModelBackend(backend: ScheduledModelBackend(
                    backend: HTTPModelBackend(provider: approval.provider, credential: credential),
                    providerID: approval.provider.id, policy: approval.provider.schedulingPolicy))
                let result = try await gate.confirm(id: approval.id, backend: backend, beforeRequest: sourceContextCheck)
                try Task.checkCancellation()
                guard token == current else { return }
                candidates = result.candidates
                lastCheckpointID = result.checkpointID
                await refreshCheckpoints()
                guard token == current else { return }
                failures = result.failures
                status = "候选 \(candidates.count) 个，失败 \(failures.count) 个。语法和行为未验证，应用入口尚未开放。"
            } catch {
                if token == current { status = "生成已停止或失败；未修改项目。请检查配置与文件快照。" }
            }
        }
    }

    func show(_ candidate: RefactorCandidate, root: URL) async {
        guard !isApplying else { return }
        let current = token
        let request = UUID()
        previewRequest = request
        do {
            let items: [ChangePreview]
            if let loadPreview { items = try await loadPreview(candidate, root) }
            else { items = try await changeStore.preview(.init(projectRoot: root, replacements: [candidate.replacement]), maxFileBytes: 1_048_576) }
            guard token == current, previewRequest == request else { return }
            preview = items.first
            previewRoot = root
        } catch {
            guard token == current, previewRequest == request else { return }
            status = "文件已变化或无法读取；请重新扫描。"; preview = nil
        }
    }

    func reset() {
        guard !isApplying else { return }
        checkpointRefresh = UUID()
        loadingCheckpoints = false
        discardWeighted()
        if !isDeletingCheckpoint { checkpointDeletion = nil }
        checkpointInspection = UUID()
        checkpointSummary = nil
        discardApplication()
        let dismissed = consent?.id
        let dismissedLocal = localConsent?.id
        localConsent = nil
        if let dismissedLocal { Task { await localGate.discard(id: dismissedLocal) } }
        preparation = UUID()
        previewRequest = UUID()
        token = UUID()
        operation?.cancel(); operation = nil
        syntaxOperation?.cancel(); syntaxOperation = nil
        scopeOperation?.cancel(); scopeOperation = nil; scopeValidation = nil
        typecheckOperation?.cancel(); typecheckOperation = nil
        dartAnalysisOperation?.cancel(); dartAnalysisOperation = nil; dartAnalysisResults = [:]
        typecheckResults = [:]
        syntaxResults = [:]; isValidatingSyntax = false
        busy = false; consent = nil; preview = nil
        previewRoot = nil
        candidates = []; failures = []; paths = []
        status = "范围已重置；确认前不会发送源码。"
        if let dismissed { Task { await gate.discard(id: dismissed) } }
    }

    func confirmLocal(_ approval: LocalSourceConsent) {
        guard !busy, !isApplying, !isValidatingSyntax, localConsent?.id == approval.id else { return }
        localConsent = nil
        busy = true
        candidates = []; failures = []; preview = nil; syntaxResults = [:]; typecheckResults = [:]; dartAnalysisResults = [:]
        scopeValidation = nil
        let current = UUID()
        token = current
        previewRequest = UUID()
        status = "本机生成候选中；不调用云端，不自动写入项目。"
        operation = Task {
            let access = approval.snapshot.root.startAccessingSecurityScopedResource()
            defer {
                if access { approval.snapshot.root.stopAccessingSecurityScopedResource() }
                if token == current { busy = false; operation = nil }
            }
            do {
                let saved = try await LocalModelStore(file: URL.applicationSupportDirectory.appending(path: "ConfutionNative/local-models.json")).load()
                guard saved.contains(approval.configuration) else {
                    await localGate.discard(id: approval.id)
                    throw ProviderError.invalidConfiguration
                }
                try sourceContextCheck?()
                let result = try await localGate.confirm(id: approval.id, beforeRequest: sourceContextCheck)
                try Task.checkCancellation()
                guard token == current else { return }
                candidates = result.candidates
                lastCheckpointID = result.checkpointID
                await refreshCheckpoints()
                guard token == current else { return }
                failures = result.failures
                status = "本机候选 \(candidates.count) 个，失败 \(failures.count) 个；类型/构建/行为未验证。"
            } catch {
                if token == current { status = "本机生成已停止或失败；未切换云端，未修改项目。" }
            }
        }
    }

    func validateSyntax(_ candidate: RefactorCandidate) async {
        guard !busy, !isApplying, !isValidatingSyntax,
              candidates.contains(where: { $0.replacement.relativePath == candidate.replacement.relativePath && $0.replacement.replacement == candidate.replacement.replacement }) else { return }
        let current = token
        isValidatingSyntax = true
        let dartPath = dartExecutablePath
        let task = Task {
            if candidate.replacement.relativePath.hasSuffix(".dart") {
                guard dartPath.hasPrefix("/") else { throw ProviderError.invalidConfiguration }
                return try await DartSyntaxValidator(executable: URL(fileURLWithPath: dartPath)).validate(candidate)
            }
            if candidate.replacement.relativePath.hasSuffix(".m") { return try await ObjectiveCSyntaxValidator().validate(candidate) }
            return try await syntaxValidator.validate(candidate)
        }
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

    func validateTypes(_ candidate: RefactorCandidate) async {
        guard !busy, !isApplying, !isValidatingSyntax,
              candidates.contains(where: { $0.replacement.relativePath == candidate.replacement.relativePath && $0.replacement.replacement == candidate.replacement.replacement }) else { return }
        let current = token
        isValidatingSyntax = true
        let task = Task { try await typecheckValidator.validate(candidate) }
        typecheckOperation = task
        defer { if token == current { isValidatingSyntax = false; typecheckOperation = nil } }
        do {
            let result = try await task.value
            guard token == current else { return }
            typecheckResults[candidate.replacement.relativePath] = result
        } catch {
            if token == current { status = "单文件类型检查已取消或无法完成；未修改文件。" }
        }
    }

    func validateSwiftScope(_ snapshot: ProjectSnapshot) async {
        guard !busy, !isApplying, !isValidatingSyntax, !candidates.isEmpty else { return }
        let current = token
        scopeValidation = nil
        isValidatingSyntax = true
        let items = candidates
        let task = Task {
            try sourceContextCheck?()
            return try await scopeValidator.validate(snapshot: snapshot, candidates: items)
        }
        scopeOperation = task
        defer { if token == current { isValidatingSyntax = false; scopeOperation = nil } }
        do {
            let result = try await task.value
            guard token == current else { return }
            scopeValidation = result
        } catch { if token == current { status = "Swift 范围类型检查已停止：范围不支持、文件变化或检查失败；不产生应用授权。" } }
    }

    func analyzeDart(_ candidate: RefactorCandidate) async {
        guard !busy, !isApplying, !isValidatingSyntax, dartExecutablePath.hasPrefix("/"),
              candidates.contains(where: { $0.replacement.relativePath == candidate.replacement.relativePath && $0.replacement.replacement == candidate.replacement.replacement }) else { return }
        let current = token
        let executable = URL(fileURLWithPath: dartExecutablePath)
        isValidatingSyntax = true
        let task = Task { try await DartAnalysisValidator(executable: executable).validate(candidate) }
        dartAnalysisOperation = task
        defer { if token == current { isValidatingSyntax = false; dartAnalysisOperation = nil } }
        do {
            let result = try await task.value
            guard token == current else { return }
            dartAnalysisResults[candidate.replacement.relativePath] = result
        } catch { if token == current { status = "Dart 单文件分析取消或失败；未修改项目。" } }
    }

    func prepareApplication(root: URL) async {
        guard !busy, !isApplying, !isValidatingSyntax, let preview, previewRoot == root,
              ["swift", "dart", "m"].contains(URL(fileURLWithPath: preview.relativePath).pathExtension),
              let candidate = candidates.first(where: { $0.replacement.relativePath == preview.relativePath && $0.replacement.replacement == preview.replacement }) else { return }
        let current = token
        let request = UUID()
        applicationRequest = request
        do {
            try sourceContextCheck?()
            let approval = try await application.prepare(root: root, candidate: candidate, validation: syntaxResults[preview.relativePath])
            guard token == current, applicationRequest == request else { await application.discard(id: approval.id); return }
            applicationApproval = approval
        } catch { if token == current, applicationRequest == request { status = "无法应用：需先通过此候选的语法检查，且原文件不得变化。" } }
    }

    func discardApplication() {
        guard !isApplying else { return }
        applicationRequest = UUID()
        let id = applicationApproval?.id
        applicationApproval = nil
        let batchID = batchApplicationApproval?.id
        batchApplicationApproval = nil
        if let id { Task { await application.discard(id: id) } }
        if let batchID { Task { await application.discard(id: batchID) } }
    }

    func prepareBatchApplication(root: URL) async {
        guard !busy, !isApplying, !isValidatingSyntax, !candidates.isEmpty else { return }
        discardApplication()
        let current = token
        let request = UUID()
        applicationRequest = request
        do {
            try sourceContextCheck?()
            let approval = try await application.prepareBatch(root: root, candidates: candidates, validations: syntaxResults)
            guard token == current, applicationRequest == request else { await application.discard(id: approval.id); return }
            batchApplicationApproval = approval
        } catch { if token == current, applicationRequest == request { status = "批量审阅失败：每个候选均需匹配的语法通过结果，原文不可变化；最多 200 文件、合计 32 MiB。" } }
    }

    func confirmBatchApplication(_ approval: BatchCandidateApplicationApproval, acknowledgesRisk: Bool) async {
        guard acknowledgesRisk, !busy, !isApplying, !isValidatingSyntax, batchApplicationApproval?.id == approval.id else { return }
        scopeValidation = nil
        isApplying = true
        defer { isApplying = false; batchApplicationApproval = nil }
        let access = approval.root.startAccessingSecurityScopedResource()
        defer { if access { approval.root.stopAccessingSecurityScopedResource() } }
        do {
            try sourceContextCheck?()
            let transaction = try await application.confirmBatch(id: approval.id)
            lastAppliedTransaction = transaction
            scopeValidation = nil
            let applied = Set(approval.previews.map(\.relativePath))
            candidates.removeAll { applied.contains($0.replacement.relativePath) }
            for path in applied { syntaxResults[path] = nil; typecheckResults[path] = nil; dartAnalysisResults[path] = nil }
            preview = nil
            status = "已备份并应用 \(applied.count) 个文件，事务 \(transaction)。工程构建/行为未验证；可在任务与恢复中恢复。"
        } catch { status = "批量应用停止：可能已有部分文件提交，请在任务与恢复中检查并恢复；不会强制覆盖外部修改。" }
    }

    func confirmApplication(_ approval: CandidateApplicationApproval, acknowledgesRisk: Bool) async {
        guard acknowledgesRisk, !busy, !isApplying, !isValidatingSyntax, applicationApproval?.id == approval.id else { return }
        scopeValidation = nil
        isApplying = true
        defer { isApplying = false }
        let access = approval.root.startAccessingSecurityScopedResource()
        defer { if access { approval.root.stopAccessingSecurityScopedResource() } }
        do {
            try sourceContextCheck?()
            let transaction = try await application.confirm(id: approval.id)
            lastAppliedTransaction = transaction
            scopeValidation = nil
            candidates.removeAll { $0.replacement.relativePath == approval.preview.relativePath }
            syntaxResults[approval.preview.relativePath] = nil
            typecheckResults[approval.preview.relativePath] = nil
            dartAnalysisResults[approval.preview.relativePath] = nil
            preview = nil
            status = "已应用单文件，事务 \(transaction)。构建/行为未验证；可在任务与恢复中恢复。"
        } catch { status = "应用失败或发生冲突。请检查任务与恢复中的事务；不会强制覆盖外部修改。" }
        applicationApproval = nil
    }
}
