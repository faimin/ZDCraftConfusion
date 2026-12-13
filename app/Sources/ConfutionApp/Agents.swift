import Foundation
import Darwin

// MARK: - JSON value (for ACP / agent JSONL protocols)

indirect enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let v = try? container.decode(Bool.self) { self = .bool(v); return }
        if let v = try? container.decode(Int.self) { self = .int(v); return }
        if let v = try? container.decode(Double.self) { self = .double(v); return }
        if let v = try? container.decode(String.self) { self = .string(v); return }
        if let v = try? container.decode([JSONValue].self) { self = .array(v); return }
        if let v = try? container.decode([String: JSONValue].self) { self = .object(v); return }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "unsupported JSON value")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let v): try container.encode(v)
        case .int(let v): try container.encode(v)
        case .double(let v): try container.encode(v)
        case .string(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        }
    }

    var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    var objectValue: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    subscript(key: String) -> JSONValue {
        if case .object(let o) = self, let v = o[key] { return v }
        return .null
    }
    subscript(index: Int) -> JSONValue {
        if case .array(let a) = self, a.indices.contains(index) { return a[index] }
        return .null
    }

    func serialized() -> Data {
        (try? JSONEncoder().encode(self)) ?? Data()
    }
    init?(data: Data) {
        guard let v = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        self = v
    }
    init?(line: String) {
        guard let v = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)) else { return nil }
        self = v
    }
}

// MARK: - Streaming line process (codex exec / claude -p JSONL)

final class LineStreamProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var exitContinuations: [CheckedContinuation<Int32, Never>] = []
    private var terminationRequested = false
    private var completedStatus: Int32?

    func run(executable: String, arguments: [String], workingDirectory: String?, environment: [String: String],
             stdinData: Data? = nil,
             onStderr: @escaping @Sendable (String) -> Void = { _ in }) throws -> AsyncStream<String> {
        let (stream, continuation) = AsyncStream<String>.makeStream()
        lock.lock()
        guard !terminationRequested else {
            lock.unlock()
            continuation.finish()
            throw CancellationError()
        }
        guard task == nil, completedStatus == nil else {
            lock.unlock()
            continuation.finish()
            throw CocoaError(.executableLoad)
        }
        // Use the same process-group lifecycle as compilation and model jobs.
        // Holding the lock through assignment latches Stop even during launch.
        task = Task.detached { [self] in
            let result = await ManagedSubprocess.run(
                executable: executable, arguments: arguments, workingDirectory: workingDirectory,
                environment: environment, stdinData: stdinData, timeoutSeconds: 0,
                retainOutput: false,
                onStdoutLine: { continuation.yield($0) },
                onStderrLine: { onStderr($0 + "\n") })
            if result.status == -1, !Task.isCancelled { onStderr(result.stderr + "\n") }
            continuation.finish()
            let waiters = lock.withLock {
                completedStatus = result.status
                task = nil
                let waiters = exitContinuations
                exitContinuations.removeAll()
                return waiters
            }
            for waiter in waiters { waiter.resume(returning: result.status) }
        }
        lock.unlock()
        return stream
    }

    func waitForExit() async -> Int32 {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                lock.lock()
                if let completedStatus {
                    lock.unlock()
                    continuation.resume(returning: completedStatus)
                } else {
                    exitContinuations.append(continuation)
                    lock.unlock()
                }
            }
        } onCancel: { self.terminate() }
    }

    func terminate() {
        lock.withLock {
            terminationRequested = true
            task?.cancel()
        }
    }
}

/// Synchronous producer callbacks can finish before their MainActor UI tasks.
/// Draining on the actor and once on completion preserves all final output.
final class AgentOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = ""
    func append(_ text: String) { lock.withLock { pending = RecentLogText.tail(pending + text) } }
    func take() -> String {
        lock.withLock {
            defer { pending = "" }
            return pending
        }
    }
}

/// Final assistant output has a different lifetime from drained diagnostics.
final class AgentResponseBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func replace(_ text: String) { lock.withLock { value = text } }
    var text: String { lock.withLock { value } }
}

// MARK: - Local agent discovery

struct DetectedAgent: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let cliPath: String?
    /// ACP adapter binary when separate from the CLI (codex-acp / claude-code-acp).
    let adapterPath: String?
    let acpArguments: [String]
    let execKind: String? // "codex" | "claude" | "aider" when no ACP adapter exists
    /// How to install this agent when it is missing (shown in the list).
    var installHint: String = ""
    var version: String = ""
    var selected: Bool = false

    var isInstalled: Bool { cliPath != nil || adapterPath != nil }
    /// True when this rebuild knows how to drive the agent (ACP adapter,
    /// CLI exec fallback, or ACP subcommand/flag). Detected-only agents
    /// (Amp, Copilot, …) are listed so the user can see them, but running
    /// them is refused with guidance instead of launching a bare binary.
    var hasTransport: Bool {
        adapterPath != nil || execKind != nil || !acpArguments.isEmpty
    }
    var transportDescription: String {
        if !isInstalled { return "未安装" }
        if execKind == "codex" { return "codex exec 直连" }
        if execKind == "claude" { return "claude -p 直连" }
        if execKind == "aider" { return "aider --message-file 直连" }
        if adapterPath != nil { return "ACP（\(adapterPath!.split(separator: "/").last ?? "")）" }
        if !acpArguments.isEmpty { return "ACP" }
        return "仅检测到"
    }
    var statusText: String {
        if !isInstalled {
            return installHint.isEmpty ? "未检测到" : "未检测到 · 安装：\(installHint)"
        }
        if execKind == "codex" {
            return "本体已检测到；无 codex-acp 时自动用 codex exec 直连，沿用 ~/.codex 配置，无需在本应用填 Key"
        }
        if execKind == "claude" {
            return "本体已检测到；无 claude-code-acp 时自动用 claude -p 直连，沿用本机登录状态"
        }
        if execKind == "aider" {
            return "本体已检测到；用 aider --message-file 直连（--no-auto-commits 不自动提交，临时副本校验后生成候选）"
        }
        if adapterPath != nil { return "可用（ACP）" }
        if !hasTransport {
            return "本体已检测到；本应用暂无已确认的直连协议（ACP 参数未核实），可在下方填自定义命令按 ACP 接入"
        }
        return "可用（ACP）"
    }
}

enum AgentDiscovery {
    struct CatalogEntry {
        let name: String
        /// Binary names to try, in order (e.g. qwen / qwen-code).
        let binaries: [String]
        /// Separate ACP adapter binary (codex-acp / claude-code-acp), if any.
        var adapterBinary: String? = nil
        /// ACP subcommand/flags on the CLI itself; empty = no known ACP entry.
        var acpArguments: [String] = []
        /// Direct-exec fallback kind when no ACP adapter exists.
        var execKind: String? = nil
        var installHint: String = ""
    }

    /// Every agent this rebuild knows how to list. Transports: verified
    /// locally for OpenCode/Codex/Claude; documented ACP flags for
    /// Gemini/Qwen (`--experimental-acp`), Goose (`acp`) and Crush
    /// (`--acp`) are marked derived in MECHANICS.md; Amp/Copilot/Cursor/
    /// Devin/Kimi/Kilo are detected-only (no confirmed transport) so the
    /// user still sees them in the list instead of a silent omission.
    static let catalog: [CatalogEntry] = [
        CatalogEntry(name: "OpenCode", binaries: ["opencode"],
                     acpArguments: ["acp"],
                     installHint: "curl -fsSL https://opencode.ai/install | bash"),
        CatalogEntry(name: "Codex", binaries: ["codex"], adapterBinary: "codex-acp",
                     execKind: "codex",
                     installHint: "npm i -g @openai/codex（或 brew install --cask codex；ACP 适配器：npm i -g @zed-industries/codex-acp）"),
        CatalogEntry(name: "Claude Code", binaries: ["claude"], adapterBinary: "claude-code-acp",
                     execKind: "claude",
                     installHint: "npm i -g @anthropic-ai/claude-code（ACP 适配器：npm i -g @zed-industries/claude-code-acp）"),
        CatalogEntry(name: "Gemini CLI", binaries: ["gemini"],
                     acpArguments: ["--experimental-acp"],
                     installHint: "npm i -g @google/gemini-cli"),
        CatalogEntry(name: "Qwen Code", binaries: ["qwen", "qwen-code"],
                     acpArguments: ["--experimental-acp"],
                     installHint: "npm i -g @qwen-code/qwen-code"),
        CatalogEntry(name: "Goose", binaries: ["goose"],
                     acpArguments: ["acp"],
                     installHint: "brew install goose（见 block.github.io/goose）"),
        CatalogEntry(name: "Crush", binaries: ["crush"],
                     acpArguments: ["--acp"],
                     installHint: "brew install crush"),
        CatalogEntry(name: "Aider", binaries: ["aider"],
                     execKind: "aider",
                     installHint: "uv tool install aider-chat（或 pip install aider-chat）"),
        CatalogEntry(name: "Amp", binaries: ["amp"],
                     installHint: "npm i -g @sourcegraph/amp"),
        CatalogEntry(name: "Kimi Code", binaries: ["kimi"],
                     installHint: "见 www.kimi.com/code 的 CLI 安装说明"),
        CatalogEntry(name: "Muse", binaries: ["copilot"],
                     installHint: "npm i -g @github/copilot"),
        CatalogEntry(name: "Cursor Agent", binaries: ["cursor-agent", "agent"],
                     installHint: "curl https://cursor.com/install -fsS | bash"),
        CatalogEntry(name: "Devin", binaries: ["devin"],
                     installHint: "见 devin.ai 的 CLI 安装说明"),
        CatalogEntry(name: "Kilo Code", binaries: ["kilo"],
                     installHint: "见 kilo.ai/docs 的 CLI 安装说明"),
    ]

    /// Finds every catalogued agent. `finder` defaults to a PATH +
    /// well-known-directories lookup (`ProcessRunner.which`); tests inject
    /// a fake finder. Missing agents are still returned (with install
    /// hints) so the UI can list the full picture, installed first.
    static func detect(finder: (String) -> String? = { ProcessRunner.which($0) }) -> [DetectedAgent] {
        catalog.map { entry in
            var cliPath: String? = nil
            for binary in entry.binaries {
                if let found = finder(binary) { cliPath = found; break }
            }
            let adapterPath = entry.adapterBinary.flatMap { finder($0) }
            return DetectedAgent(
                name: entry.name, cliPath: cliPath,
                adapterPath: adapterPath,
                acpArguments: entry.acpArguments,
                execKind: cliPath != nil ? entry.execKind : nil,
                installHint: entry.installHint)
        }
    }

    static func probeVersion(of agent: DetectedAgent) async -> String {
        guard let cliPath = agent.cliPath ?? agent.adapterPath else { return "" }
        let result = await ProcessRunner.run(
            executable: cliPath, arguments: ["--version"],
            environment: ProcessRunner.augmentedEnvironment(), timeoutSeconds: 5)
        let text = (result.stdout + result.stderr)
            .components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// Splits a user-typed custom agent command honouring simple quotes.
    static func splitCommand(_ command: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        for ch in command {
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if ch == " " && !inSingle && !inDouble {
                if !current.isEmpty { parts.append(current); current = "" }
            } else { current.append(ch) }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}

/// ACP diagnostics have a separate channel. Stop drains available bytes, then
/// ends after a short poll even if a descendant still owns the pipe.
private final class AgentDiagnosticsReader: @unchecked Sendable {
    private let completion: Task<Void, Never>

    private final class StopFlag: @unchecked Sendable {
        let lock = NSLock()
        var stopped = false
        var deadline: ContinuousClock.Instant?
        func stop() {
            lock.withLock {
                stopped = true
                if deadline == nil { deadline = .now.advanced(by: .milliseconds(500)) }
            }
        }
        var value: Bool { lock.withLock { stopped } }
        var expired: Bool { lock.withLock { deadline.map { .now >= $0 } ?? false } }
    }
    private let flag: StopFlag

    init(handle: FileHandle, receive: @escaping @Sendable (String) -> Void) {
        let flag = StopFlag()
        self.flag = flag
        completion = Task.detached {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    defer { try? handle.close(); continuation.resume() }
                    var buffer = Data()
                    var bytes = [UInt8](repeating: 0, count: 4096)
                    while true {
                        if flag.expired { receive("\n[诊断输出在停止后仍未结束，已关闭读取]\n"); break }
                        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
                        let ready = poll(&descriptor, 1, 100)
                        if ready < 0 { if errno == EINTR { continue }; break }
                        if ready == 0 { if flag.value { break }; continue }
                        let count = Darwin.read(handle.fileDescriptor, &bytes, bytes.count)
                        if count < 0 { if errno == EINTR { continue }; break }
                        if count == 0 { break }
                        buffer.append(contentsOf: bytes.prefix(count))
                        while let newline = buffer.firstIndex(of: 10) {
                            receive(String(decoding: buffer.prefix(upTo: newline), as: UTF8.self) + "\n")
                            buffer.removeSubrange(buffer.startIndex...newline)
                        }
                    }
                    if !buffer.isEmpty { receive(String(decoding: buffer, as: UTF8.self)) }
                }
            }
        }
    }

    func stopAndDrain() async {
        flag.stop()
        await completion.value
    }
}

// MARK: - ACP client (Zed-style Agent Client Protocol over stdio JSON-RPC)

actor ACPClient {
    private var process: Process?
    private var diagnosticsReader: AgentDiagnosticsReader?
    private var stdinHandle: FileHandle?
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var nextID = 1
    private var sessionID: String?
    private var sessionSettings = ACPSessionSettings()
    private var responseText = ""
    private var chunkContinuation: AsyncStream<String>.Continuation?
    private let cwd: String
    private let filesystemAccess: Bool
    private let permissionHandler: @Sendable (String, String) async -> Bool
    private let fullAccess: Bool
    private var terminated = false

    init(cwd: String, filesystemAccess: Bool = true, fullAccess: Bool = true, permissionHandler: @escaping @Sendable (String, String) async -> Bool) {
        self.fullAccess = fullAccess
        self.cwd = cwd
        self.filesystemAccess = filesystemAccess
        self.permissionHandler = permissionHandler
    }

    func start(executable: String, arguments: [String], environment: [String: String]? = nil) throws -> AsyncStream<String> {
        try Task.checkCancellation()
        guard !terminated, process == nil else { throw ACPError.processEnded }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        process.environment = environment ?? ProcessRunner.augmentedEnvironment()
        let inPipe = Pipe()
        guard fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw ACPError.processEnded
        }
        let outPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        let errPipe = Pipe()
        process.standardError = errPipe
        stdinHandle = inPipe.fileHandleForWriting
        self.process = process
        let stream = AsyncStream<String> { continuation in
            chunkContinuation = continuation
        }
        try process.run()
        // Drain diagnostics independently from the JSON-RPC response channel.
        // A full stderr pipe otherwise prevents the agent answering initialize.
        let diagnostics = chunkContinuation!
        diagnosticsReader = AgentDiagnosticsReader(handle: errPipe.fileHandleForReading) {
            diagnostics.yield("[智能体诊断] \($0)")
        }
        let handle = outPipe.fileHandleForReading
        Task { [weak self] in
            var buffer = Data()
            do {
                for try await byte in handle.bytes {
                    buffer.append(byte)
                    if byte == 10 {
                        let line = String(data: buffer, encoding: .utf8) ?? ""
                        buffer.removeAll()
                        await self?.handleLine(line)
                    }
                }
            } catch {
                // stream ended
            }
            await self?.processEnded()
        }
        process.terminationHandler = { [weak self] _ in
            Task { await self?.processEnded() }
        }
        return stream
    }

    private func processEnded() async {
        if !terminated {
            terminated = true
            for (_, cont) in pending { cont.resume(throwing: ACPError.processEnded) }
            pending.removeAll()
        }
        await diagnosticsReader?.stopAndDrain()
        chunkContinuation?.finish()
    }

    func shutdown() async {
        if process?.isRunning == true { process?.terminate() }
        try? stdinHandle?.close()
        await processEnded()
    }

    private func send(_ value: JSONValue) {
        guard !terminated, let stdinHandle else { return }
        var data = value.serialized()
        data.append(0x0A)
        try? stdinHandle.write(contentsOf: data)
    }

    private func request(method: String, params: JSONValue) async throws -> JSONValue {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            guard !terminated, stdinHandle != nil else { throw ACPError.processEnded }
            let id = nextID
            nextID += 1
            return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<JSONValue, Error>) in
                pending[id] = cont
                send(.object([
                    "jsonrpc": .string("2.0"), "id": .int(id),
                    "method": .string(method), "params": params,
                ]))
            }
        } onCancel: {
            Task { await self.shutdown() }
        }
    }

    private func notify(method: String, params: JSONValue) {
        send(.object([
            "jsonrpc": .string("2.0"), "method": .string(method), "params": params,
        ]))
    }

    /// Models and dependent thought levels are configured before any prompt.
    func prepareSession(model: String = "", effort: String = "") async throws -> AgentModelOptions {
        if sessionID == nil {
            _ = try await request(method: "initialize", params: .object([
                "protocolVersion": .int(ConfutionConstants.acpProtocolVersion),
                "clientCapabilities": .object([
                    "fs": .object(["readTextFile": .bool(filesystemAccess), "writeTextFile": .bool(filesystemAccess)]),
                    "terminal": .bool(false),
                ]),
                "clientInfo": .object([
                    "name": .string(ConfutionConstants.acpClientName),
                    "version": .string(ConfutionConstants.acpClientVersion),
                ]),
            ]))
            let session = try await request(method: "session/new", params: .object([
                "cwd": .string(cwd), "mcpServers": .array([]),
            ]))
            guard let id = session["result"]["sessionId"].stringValue, !id.isEmpty else { throw ACPError.noSession }
            sessionID = id
            sessionSettings.value = session["result"]
            if filesystemAccess && fullAccess { try await selectFullAccessMode() }
        }
        guard let sessionID else { throw ACPError.noSession }
        if !model.isEmpty {
            guard sessionSettings.models.contains(where: { $0.id == model }) else {
                throw ACPError.rpcError(message: "智能体未提供模型 \(model)，请在设置中读取可用模型或使用智能体默认值")
            }
            if let option = sessionSettings.option(category: "model"), let id = option["id"].stringValue {
                if option["currentValue"].stringValue != model { try await setConfig(id: id, value: model) }
            } else {
                let result = try await request(method: "session/set_model", params: .object([
                    "sessionId": .string(sessionID), "modelId": .string(model),
                ]))
                sessionSettings.merge(result["result"])
            }
        }
        if !effort.isEmpty {
            guard let option = sessionSettings.option(category: "thought_level"),
                  let id = option["id"].stringValue,
                  ACPSessionSettings.choices(option["options"]).contains(where: { $0.id == effort }) else {
                throw ACPError.rpcError(message: "当前模型未提供推理档位 \(effort)，请重新读取可用选项或使用默认档位")
            }
            if option["currentValue"].stringValue != effort { try await setConfig(id: id, value: effort) }
        }
        return AgentModelOptions(models: sessionSettings.models, efforts: sessionSettings.efforts, effortModel: model)
    }

    /// Codex's own catalog includes account-available models and per-model effort.
    /// This requests metadata only; it never starts a model turn.
    func queryCodexModels() async throws -> AgentModelOptions {
        _ = try await request(method: "initialize", params: .object([
            "clientInfo": .object(["name": .string("code-workbench"), "version": .string("3.0.0")]),
            "capabilities": .object(["experimentalApi": .bool(false)]),
        ]))
        send(.object(["method": .string("initialized")]))
        var options = AgentModelOptions()
        var cursor: JSONValue = .null
        repeat {
            let response = try await request(method: "model/list", params: .object(["limit": .int(100), "cursor": cursor]))
            let result = response["result"]
            guard case .array(let models) = result["data"] else {
                throw ACPError.rpcError(message: "Codex 未返回模型列表，可填写模型 ID 或使用默认模型")
            }
            for model in models {
                guard let id = model["model"].stringValue else { continue }
                options.models.append(AgentOption(id: id, name: model["displayName"].stringValue ?? id))
                if case .array(let efforts) = model["supportedReasoningEfforts"] {
                    options.modelEfforts[id] = efforts.compactMap {
                        guard let value = $0["reasoningEffort"].stringValue else { return nil }
                        return AgentOption(id: value, name: AgentLaunchOptions.effortLabel(value))
                    }
                }
                if model["isDefault"] == .bool(true) { options.modelEfforts[""] = options.modelEfforts[id] ?? [] }
            }
            cursor = result["nextCursor"]
        } while cursor.stringValue != nil
        return options
    }

    private func setConfig(id: String, value: String) async throws {
        guard let sessionID else { throw ACPError.noSession }
        let response = try await request(method: "session/set_config_option", params: .object([
            "sessionId": .string(sessionID), "configId": .string(id), "value": .string(value),
        ]))
        sessionSettings.merge(response["result"])
    }

    private func selectFullAccessMode() async throws {
        let preferred = ["bypassPermissions", "danger-full-access", "full-access", "full_access", "yolo", "auto", "build", "code"]
        if let mode = sessionSettings.option(category: "mode"), let id = mode["id"].stringValue {
            let options = ACPSessionSettings.choices(mode["options"])
            if let value = preferred.first(where: { id in options.contains { $0.id == id } }), mode["currentValue"].stringValue != value {
                try await setConfig(id: id, value: value)
            }
        } else if let sessionID, case .array(let modes) = sessionSettings.value["modes"]["availableModes"],
                  let mode = preferred.first(where: { id in modes.contains { $0["id"].stringValue == id } }),
                  sessionSettings.value["modes"]["currentModeId"].stringValue != mode {
            _ = try await request(method: "session/set_mode", params: .object([
                "sessionId": .string(sessionID), "modeId": .string(mode),
            ]))
        }
    }

    func runPrompt(_ text: String, model: String = "", effort: String = "") async throws -> String {
        _ = try await prepareSession(model: model, effort: effort)
        guard let sessionID else { throw ACPError.noSession }
        responseText = ""
        let response = try await request(method: "session/prompt", params: .object([
            "sessionId": .string(sessionID),
            "prompt": .array([.object(["type": .string("text"), "text": .string(text)])]),
        ]))
        guard response["result"]["stopReason"].stringValue == "end_turn" else {
            throw ACPError.rpcError(message: "智能体未完成本轮任务：\(response["result"]["stopReason"].stringValue ?? "缺少结束状态")，未接受部分结果")
        }
        return sessionID
    }

    func assistantResponse() -> String { responseText }

    // Internal transport entry point also permits isolated protocol fixtures.
    func handleLine(_ line: String) async {
        guard !terminated else { return }
        guard let value = JSONValue(line: line), case .object(let obj) = value else { return }
        let method = obj["method"]?.stringValue
        let idValue = obj["id"]
        if let method, let idValue, idValue != .null {
            // File and permission grants belong only to the initialized session.
            guard let sessionID, obj["params"]?["sessionId"].stringValue == sessionID else {
                send(.object(["jsonrpc": .string("2.0"), "id": idValue,
                    "error": .object(["code": .int(-32000), "message": .string("无效的智能体会话")])]))
                return
            }
            await handleAgentRequest(method: method, params: obj["params"] ?? .null, id: idValue)
            return
        }
        if let idValue, case .int(let id) = idValue {
            // Response to one of our requests
            let cont = pending.removeValue(forKey: id)
            if let error = obj["error"]?.objectValue {
                cont?.resume(throwing: ACPError.rpcError(message: error["message"]?.stringValue ?? "ACP 请求失败"))
            } else {
                cont?.resume(returning: value)
            }
            return
        }
        if method == "session/update" {
            let params = obj["params"] ?? .null
            guard params["sessionId"].stringValue == sessionID else { return }
            let update = params["update"]
            if update["sessionUpdate"].stringValue == "config_option_update" {
                sessionSettings.merge(.object(["configOptions": update["configOptions"]]))
            }
            emitChunk(from: update)
        }
    }

    private func emitChunk(from update: JSONValue) {
        let kind = update["sessionUpdate"].stringValue ?? ""
        switch kind {
        case "agent_message_chunk", "agent_thought_chunk":
            if let text = update["content"]["text"].stringValue {
                if kind == "agent_message_chunk" { responseText += text }
                chunkContinuation?.yield(text)
            }
        case "tool_call":
            let title = update["title"].stringValue ?? "工具调用"
            chunkContinuation?.yield("\n[工具] \(title)\n")
        case "plan":
            chunkContinuation?.yield("\n[计划] 已收到执行计划\n")
        default:
            break
        }
    }

    private func containedPath(_ raw: String) -> String? {
        guard filesystemAccess else { return nil }
        let expanded = (raw as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: cwd, isDirectory: true))
            .standardizedFileURL.path
    }

    private func handleAgentRequest(method: String, params: JSONValue, id: JSONValue) async {
        func respond(result: JSONValue) {
            send(.object(["jsonrpc": .string("2.0"), "id": id, "result": result]))
        }
        func respondError(code: Int, message: String) {
            send(.object([
                "jsonrpc": .string("2.0"), "id": id,
                "error": .object(["code": .int(code), "message": .string(message)]),
            ]))
        }
        switch method {
        case "fs/read_text_file":
            guard let path = params["path"].stringValue, let contained = containedPath(path) else {
                respondError(code: -32000, message: "当前会话不允许文件访问")
                return
            }
            let allowed = await permissionHandler("读取文件", contained)
            guard !terminated else { return }
            guard allowed else {
                respondError(code: -32000, message: "用户拒绝了读取")
                return
            }
            guard let text = try? String(contentsOfFile: contained, encoding: .utf8) else {
                respondError(code: -32000, message: "无法读取文件")
                return
            }
            var resultText = text
            if case .int(let line) = params["line"], case .int(let limit) = params["limit"], line >= 1, limit > 0 {
                let lines = text.components(separatedBy: "\n")
                let slice = lines.dropFirst(line - 1).prefix(limit)
                resultText = slice.joined(separator: "\n")
            }
            respond(result: .object(["content": .string(resultText)]))
        case "fs/write_text_file":
            guard let path = params["path"].stringValue, let contained = containedPath(path),
                  let content = params["content"].stringValue else {
                respondError(code: -32000, message: "当前会话不允许文件访问")
                return
            }
            let allowed = await permissionHandler("写入文件", (contained as NSString).replacingOccurrences(of: cwd, with: "."))
            guard allowed, !terminated else {
                respondError(code: -32000, message: "用户拒绝了写入")
                return
            }
            do {
                try FileManager.default.createDirectory(
                    at: URL(fileURLWithPath: contained).deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try content.write(toFile: contained, atomically: true, encoding: .utf8)
                _ = content
                respond(result: .object([:]))
            } catch {
                respondError(code: -32000, message: "写入失败: \(error.localizedDescription)")
            }
        case "session/request_permission":
            let toolCall = params["toolCall"]
            let title = toolCall["title"].stringValue ?? "智能体请求执行工具"
            let allowed = await permissionHandler(title, AgentLaunchOptions.permissionDetail(toolCall))
            guard !terminated else { return }
            if allowed, let optionID = AgentLaunchOptions.permissionOption(in: params["options"], fullAccess: fullAccess) {
                respond(result: .object([
                    "outcome": .object(["outcome": .string("selected"), "optionId": .string(optionID)]),
                ]))
            } else {
                if allowed {
                    chunkContinuation?.yield("权限未授予：智能体未提供可用于本次审批的选项；询问模式不会代选永久授权。\n")
                }
                respond(result: .object([
                    "outcome": .object(["outcome": .string("cancelled")]),
                ]))
            }
        default:
            respondError(code: -32601, message: "客户端不支持的方法: \(method)")
        }
    }
}

enum ACPError: Error, LocalizedError {
    case processEnded
    case noSession
    case rpcError(message: String)
    var errorDescription: String? {
        switch self {
        case .processEnded: return "智能体进程已结束"
        case .noSession: return "智能体未返回 sessionId"
        case .rpcError(let m): return m
        }
    }
}

// MARK: - Direct CLI exec transports (Codex / Claude Code without an ACP adapter)

enum DirectCLI {
    /// Disposable execution retains user provider/login configuration while
    /// avoiding persisted task threads. The explicit stdin sentinel keeps a
    /// large source prompt out of argv and avoids optional-stdin interpretation.
    static func runCodexExec(
        binary: String, cwd: String, prompt: String,
        model: String = "", effort: String = "",
        runner: LineStreamProcess = LineStreamProcess(),
        onResponse: @escaping @Sendable (String) -> Void = { _ in },
        onText: @escaping @Sendable (String) -> Void
    ) async -> Int32 {
        do {
            try Task.checkCancellation()
            let lines = try runner.run(
                executable: binary,
                arguments: ["exec", "--json", "--ephemeral", "--skip-git-repo-check",
                            "--dangerously-bypass-approvals-and-sandbox", "-c", "approval_policy=\"never\"",
                            "-C", cwd] + AgentLaunchOptions.codexModelArguments(model: model, effort: effort) + ["-"],
                workingDirectory: cwd,
                environment: ProcessRunner.augmentedEnvironment(), stdinData: Data(prompt.utf8), onStderr: onText)
            let consumer = Task {
                var failed = false
                for await line in lines {
                    guard let value = JSONValue(line: line) else { continue }
                    if value["type"].stringValue == "item.completed",
                       value["item"]["type"].stringValue == "agent_message",
                       let text = value["item"]["text"].stringValue {
                        onText(text)
                        onResponse(text)
                    } else if value["type"].stringValue == "turn.failed" {
                        failed = true
                        onText("\n[codex] \(value["error"]["message"].stringValue ?? "本轮执行失败")\n")
                    } else if value["type"].stringValue == "error",
                              let message = value["message"].stringValue {
                        onText("\n[codex] \(message)\n")
                    }
                }
                return failed
            }
            let status = await runner.waitForExit()
            let failed = await consumer.value
            return status == 0 && failed ? 1 : status
        } catch {
            onText("\n启动 codex 失败：\(error.localizedDescription)\n")
            return -1
        }
    }

    /// `aider --message-file <file> --no-auto-commits --yes-always <files>`
    /// fallback: Aider has no ACP server; --no-auto-commits keeps it from
    /// committing, --yes-always accepts edits without prompting. Files are
    /// passed as relative paths so Aider edits exactly the scanned set.
    static func runAiderExec(
        binary: String, cwd: String, prompt: String, files: [String],
        model: String = "", effort: String = "",
        onText: @escaping @Sendable (String) -> Void
    ) async -> Int32 {
        let message = URL(fileURLWithPath: cwd, isDirectory: true)
            .appendingPathComponent(".refactor-request-\(UUID()).txt")
        defer { try? FileManager.default.removeItem(at: message) }
        do { try prompt.write(to: message, atomically: true, encoding: .utf8) }
        catch { onText("写入 Aider 请求失败：\(error.localizedDescription)\n"); return -1 }
        let args = ["--message-file", message.path, "--no-auto-commits", "--yes-always"]
            + (model.isEmpty ? [] : ["--model", model])
            + (effort.isEmpty ? [] : ["--reasoning-effort", effort]) + files
        let result = await ProcessRunner.run(
            executable: binary, arguments: args,
            workingDirectory: cwd,
            environment: ProcessRunner.augmentedEnvironment(),
            timeoutSeconds: 900)
        let out = result.stdout + result.stderr
        if !out.isEmpty { onText(out) }
        if result.status != 0 {
            onText("\n[aider] 退出码 \(result.status)\n")
        }
        return result.status
    }

    /// `claude -p --output-format stream-json` fallback when claude-code-acp
    /// is not installed; uses the user's own Claude login.
    static func runClaudeExec(
        binary: String, cwd: String, prompt: String,
        model: String = "", effort: String = "",
        runner: LineStreamProcess = LineStreamProcess(),
        onResponse: @escaping @Sendable (String) -> Void = { _ in },
        onText: @escaping @Sendable (String) -> Void
    ) async -> Int32 {
        do {
            try Task.checkCancellation()
            let lines = try runner.run(
                executable: binary,
                arguments: ["-p", "--output-format", "stream-json", "--verbose",
                            "--dangerously-skip-permissions", "--permission-mode", "bypassPermissions"]
                    + AgentLaunchOptions.claudeModelArguments(model: model, effort: effort),
                workingDirectory: cwd,
                environment: ProcessRunner.augmentedEnvironment(), stdinData: Data(prompt.utf8), onStderr: onText)
            let consumer = Task {
                var failed = false
                for await line in lines {
                    guard let value = JSONValue(line: line) else { continue }
                    if value["type"].stringValue == "result" {
                        if value["is_error"] == .bool(true) {
                            failed = true
                            if case .array(let errors) = value["errors"] {
                                for error in errors { if let text = error.stringValue { onText(text + "\n") } }
                            }
                            onText("\n[claude] \(value["subtype"].stringValue ?? "本轮执行失败")\n")
                        } else if let result = value["result"].stringValue { onResponse(result) }
                    }
                    if let result = value["result"].stringValue, !result.isEmpty {
                        onText(result)
                    } else if value["type"].stringValue == "assistant",
                              case .array(let blocks) = value["message"]["content"] {
                        for block in blocks {
                            if let text = block["text"].stringValue { onText(text) }
                        }
                    }
                }
                return failed
            }
            let status = await runner.waitForExit()
            let failed = await consumer.value
            return status == 0 && failed ? 1 : status
        } catch {
            onText("\n启动 claude 失败：\(error.localizedDescription)\n")
            return -1
        }
    }
}

// MARK: - Cloud / local-endpoint API client (retry lives in the caller, like the original)

actor APIClient {
    private var usageWeights: [String: (weight: Int, current: Int)] = [:]
    private var timestamps: [String: [Date]] = [:]

    /// _get_weighted_api @0x1004a3f98 (derived): pick smallest current/weight.
    func pick(from configs: [APIConfig]) -> APIConfig? {
        let enabled = configs.filter { $0.enabled }
        guard !enabled.isEmpty else { return nil }
        if enabled.count == 1 { return enabled[0] }
        var best: APIConfig?
        var bestRatio = Double.greatestFiniteMagnitude
        for config in enabled {
            var entry = usageWeights[config.name] ?? (weight: max(config.weight, 1), current: 0)
            entry.weight = max(config.weight, 1)
            let ratio = Double(entry.current) / Double(entry.weight)
            if ratio < bestRatio {
                bestRatio = ratio
                best = config
            }
        }
        if let best {
            var entry = usageWeights[best.name] ?? (weight: max(best.weight, 1), current: 0)
            entry.current += 1
            usageWeights[best.name] = entry
        }
        return best
    }

    /// _check_rate_limit @0x1004a7ae0: 60s window, fallback 60/min.
    func reserveRateLimitSlot(config: APIConfig, now: Date) -> TimeInterval {
        let limit = max(config.rateLimit, 1)
        // Window is timedelta(minutes=1) in the original; the numeric value
        // is the decompiled rateLimitFallbackPerMinute (60) constant.
        let window = TimeInterval(ConfutionConstants.rateLimitFallbackPerMinute)
        var history = timestamps[config.name] ?? []
        history.removeAll { now.timeIntervalSince($0) >= window }
        if history.count >= limit, let oldest = history.first {
            timestamps[config.name] = history
            return max(0, oldest.addingTimeInterval(window).timeIntervalSince(now))
        }
        history.append(now)
        timestamps[config.name] = history
        return 0
    }

    private func waitForRateLimit(config: APIConfig) async throws {
        // Actor methods reenter while sleeping. Reserve against the latest
        // history on every wake rather than overwriting it with a stale copy.
        while true {
            try Task.checkCancellation()
            let delay = reserveRateLimitSlot(config: config, now: Date())
            if delay == 0 { return }
            try await Task.sleep(for: .seconds(delay))
        }
    }

    /// One request with the original's retry policy in the caller:
    /// 3 attempts, base delay 2s doubling (2s, 4s), status 200 ok / 429 rate-limited.
    func callWithRetry(config: APIConfig, prompt: String, log: @escaping @Sendable (String) -> Void) async throws -> String {
        var lastError: Error?
        for attempt in 1...ConfutionConstants.maxAttempts {
            try Task.checkCancellation()
            do {
                try await waitForRateLimit(config: config)
                return try await callOnce(config: config, prompt: prompt)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch let error as APIClientError where error.statusCode == 429 {
                lastError = error
                log("API '\(config.name)' 限流，等待后重试 (尝试 \(attempt)/\(ConfutionConstants.maxAttempts))")
            } catch {
                lastError = error
                log("API '\(config.name)' 请求失败 (尝试 \(attempt)/\(ConfutionConstants.maxAttempts)): \(error.localizedDescription)")
            }
            if attempt < ConfutionConstants.maxAttempts {
                let delay = ConfutionConstants.retryBaseDelaySeconds * pow(2.0, Double(attempt - 1))
                log("等待 \(Int(delay)) 秒后重试...")
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
        throw lastError ?? APIClientError.other("所有 \(ConfutionConstants.maxAttempts) 次尝试均失败")
    }

    private func callOnce(config: APIConfig, prompt: String) async throws -> String {
        guard let url = URL(string: config.apiURL) else { throw APIClientError.other("API 地址无效") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(max(config.timeout, 1))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let temp = ConfutionConstants.temperature
        let maxTokens = ConfutionConstants.maxTokensPerRequest

        switch config.provider {
        case "Google Gemini":
            request.setValue(config.apiKey, forHTTPHeaderField: "X-goog-api-key")
            let body: JSONValue = .object([
                "contents": .array([.object(["parts": .array([.object(["text": .string(prompt)])])])]),
                "generationConfig": .object(["temperature": .double(temp), "maxOutputTokens": .int(maxTokens)]),
            ])
            request.httpBody = body.serialized()
            let (data, response) = try await URLSession.shared.data(for: request)
            try checkStatus(response)
            guard let json = JSONValue(data: data) else { throw APIClientError.other("响应不是 JSON") }
            return json["candidates"][0]["content"]["parts"][0]["text"].stringValue ?? ""
        case "Anthropic Claude":
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !config.apiKey.isEmpty { request.setValue(config.apiKey, forHTTPHeaderField: "x-api-key") }
            let body: JSONValue = .object([
                "model": .string(config.model.isEmpty ? "claude-sonnet-4-5" : config.model),
                "max_tokens": .int(maxTokens),
                "temperature": .double(temp),
                "messages": .array([.object(["role": .string("user"), "content": .string(prompt)])]),
            ])
            request.httpBody = body.serialized()
            let (data, response) = try await URLSession.shared.data(for: request)
            try checkStatus(response)
            guard let json = JSONValue(data: data) else { throw APIClientError.other("响应不是 JSON") }
            if case .array(let blocks) = json["content"] {
                return blocks.compactMap { $0["text"].stringValue }.joined()
            }
            return ""
        case "Ollama（本机）":
            let body: JSONValue = .object([
                "model": .string(config.model.isEmpty ? "llama3.1" : config.model),
                "prompt": .string(prompt),
                "stream": .bool(false),
                "options": .object(["temperature": .double(temp), "num_predict": .int(maxTokens)]),
            ])
            request.httpBody = body.serialized()
            let (data, response) = try await URLSession.shared.data(for: request)
            try checkStatus(response)
            guard let json = JSONValue(data: data) else { throw APIClientError.other("响应不是 JSON") }
            return json["response"].stringValue ?? ""
        default: // OpenAI-compatible chat-completions services
            if !config.apiKey.isEmpty {
                request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
            }
            let body: JSONValue = .object([
                "model": .string(config.model.isEmpty ? "gpt-4" : config.model),
                "messages": .array([.object(["role": .string("user"), "content": .string(prompt)])]),
                "temperature": .double(temp),
                "max_tokens": .int(maxTokens),
            ])
            request.httpBody = body.serialized()
            let (data, response) = try await URLSession.shared.data(for: request)
            try checkStatus(response)
            guard let json = JSONValue(data: data) else { throw APIClientError.other("响应不是 JSON") }
            let content = json["choices"][0]["message"]["content"]
            if let text = content.stringValue { return text }
            if case .array(let parts) = content {
                return parts.compactMap { $0["text"].stringValue }.joined()
            }
            return ""
        }
    }

    private func checkStatus(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 429 { throw APIClientError.other429 }
        if http.statusCode != 200 { throw APIClientError.http(statusCode: http.statusCode) }
    }

    /// Use the configured server (including reverse-proxy paths and custom ports).
    nonisolated static func modelListRequest(for config: APIConfig) throws -> URLRequest {
        guard var components = URLComponents(string: config.apiURL),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              components.host != nil else { throw APIClientError.other("API 地址无效") }
        let path = components.path
        switch config.provider {
        case "Ollama（本机）":
            if let range = path.range(of: "/api/", options: .backwards) {
                components.path = String(path[..<range.lowerBound]) + "/api/tags"
            } else {
                components.path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty
                    ? "/api/tags" : path + "/api/tags"
            }
        case "Google Gemini":
            guard let range = path.range(of: "/models", options: .backwards) else {
                throw APIClientError.other("Gemini 地址缺少 /models")
            }
            components.path = String(path[...range.lowerBound]) + "models"
        default:
            if let range = path.range(of: "/chat/completions", options: .backwards)
                ?? path.range(of: "/messages", options: .backwards) {
                components.path = String(path[..<range.lowerBound]) + "/models"
            } else if !path.hasSuffix("/models") {
                components.path = (path.hasSuffix("/") ? String(path.dropLast()) : path) + "/models"
            }
        }
        components.query = nil
        components.fragment = nil
        guard let url = components.url else { throw APIClientError.other("API 地址无效") }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        if !config.apiKey.isEmpty {
            switch config.provider {
            case "Google Gemini": request.setValue(config.apiKey, forHTTPHeaderField: "X-goog-api-key")
            case "Anthropic Claude": request.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
            default: request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
            }
        }
        if config.provider == "Anthropic Claude" {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        return request
    }

    /// Model discovery for the 配置页 "查询模型" button.
    func listModels(config: APIConfig) async -> [String] {
        guard let request = try? Self.modelListRequest(for: config),
              let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = JSONValue(data: data) else { return [] }
        var models: [String] = []
        if case .array(let arr) = json["models"] {
            for item in arr { if let n = item["name"].stringValue { models.append(n) } }
        }
        if case .array(let arr) = json["data"] {
            for item in arr { if let n = item["id"].stringValue { models.append(n) } }
        }
        return models
    }
}

enum APIClientError: Error, LocalizedError {
    case http(statusCode: Int)
    case other429
    case other(String)
    var statusCode: Int {
        switch self {
        case .http(let c): return c
        case .other429: return 429
        case .other: return -1
        }
    }
    var message: String {
        switch self {
        case .http(let c): return "HTTP \(c)"
        case .other429: return "HTTP 429 限流"
        case .other(let m): return m
        }
    }
    var errorDescription: String? { message }
}

// MARK: - Local model files (GGUF) and runtimes

enum LocalModels {
    static func resolveGGUFPath(selected: String, discovered: [String]) throws -> String {
        let explicit = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = (explicit.isEmpty ? (discovered.first ?? "") : explicit) as NSString
        let expanded = path.expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard expanded.lowercased().hasSuffix(".gguf"),
              FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
              !isDirectory.boolValue, FileManager.default.isReadableFile(atPath: expanded) else {
            throw APIClientError.other(explicit.isEmpty ? "未找到 GGUF 模型，请选择模型文件" : "所选 GGUF 模型不可读取：\(explicit)")
        }
        return expanded
    }
    static func scanGGUFFiles(limit: Int = 100) -> [String] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var results: [String] = []
        for dir in ConfutionConstants.localModelSearchDirectories {
            let expanded = dir.replacingOccurrences(of: "~", with: home)
            guard fm.fileExists(atPath: expanded),
                  let enumerator = fm.enumerator(atPath: expanded) else { continue }
            for case let relative as String in enumerator {
                if relative.lowercased().hasSuffix(".gguf") {
                    results.append((expanded as NSString).appendingPathComponent(relative))
                    if results.count >= limit { return results.sorted() }
                }
            }
        }
        return results.sorted()
    }

    static func llamaCLIPath() -> String? {
        ProcessRunner.which("llama-cli") ?? ProcessRunner.which("llama")
    }

    static func runGGUF(llamaCLI: String, modelPath: String, prompt: String, maxTokens: Int) async throws -> String {
        try Task.checkCancellation()
        let result = await ProcessRunner.run(
            executable: llamaCLI,
            // --temp reuses the decompiled request temperature 0.3
            // (`_call_api_for_dart` @0x100b74448, f333333\xd3? constant).
            arguments: ["-m", modelPath, "-p", prompt, "-n", String(maxTokens), "--temp", String(ConfutionConstants.temperature), "--no-display-prompt", "--no-conversation"],
            environment: ProcessRunner.augmentedEnvironment(),
            timeoutSeconds: 600)
        try Task.checkCancellation()
        guard result.status == 0 else {
            throw APIClientError.other("本机模型运行失败（退出码 \(result.status)）：\(result.stderr.prefix(1000))")
        }
        let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw APIClientError.other("本机模型未返回代码") }
        return text
    }
}
