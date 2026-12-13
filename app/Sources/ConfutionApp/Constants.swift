import Foundation

/// Constants decoded from the original program's Nuitka constant table and
/// verified by decompiling the embedded binary (see app/MECHANICS.md for the
/// function addresses and evidence ids). Values marked "extension" are this
/// rebuild's additions (more providers, local models, local agents), never
/// presented as original parameters.
enum ConfutionConstants {
    // MARK: - Scan / blacklist (find_source_files @0x100c1c048)
    static let sourceExtensions = [".m", ".mm", ".swift"]
    static let defaultBlacklistRules = [
        ".*\\.test\\.(m|h|swift|mm)$",
        ".*/build/.*",
        ".*/DerivedData/.*",
        ".*/AMDebugTool/.*",
        ".*/TLPhotoPicker/.*",
        ".*/MMNetwork/.*",
        ".*/LMBetaModule/.*",
        ".*/LMLogModule/.*",
    ]
    static let consecutiveFailureWarning = 5
    /// Stop threshold = `max_consecutive_failures` = 15 (observed in the two
    /// managers' `__init__` constant clusters: `l\x0f` @0x10238af7f refactor /
    /// @0x102382740 flutter, next to `a_max_consecutive_failures`; see
    /// `_record_failure` @0x100c18dd4 / @0x100b7cc10 in MECHANICS.md).
    static let consecutiveFailureStop = 15

    // MARK: - AI requests (make_request @0x1004aab44; retry in callers)
    static let maxAttempts = 3
    static let retryBaseDelaySeconds = 2.0
    static let requestTimeoutSeconds = 300
    static let temperature = 0.3
    static let maxTokensPerRequest = 8192
    static let rateLimitFallbackPerMinute = 60
    static let concurrentLimitRange = 1...30
    static let defaultLoadBalanceStrategy = "权重轮询"

    // Provider names are generalized for this rebuild; original evidence is
    // recorded separately in MECHANICS.md, not used as runtime branding.
    static let originalProviders = ["Google Gemini", "OpenAI", "Other"]
    static let providerDefaultURLs: [String: String] = [
        "OpenAI": "https://api.openai.com/v1/chat/completions",
        "Google Gemini": "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-pro:generateContent",
    ]
    static let apiDialogDefaults = (
        provider: "OpenAI 兼容（自定义）",
        apiURL: "https://api.example.com/v1/chat/completions",
        maxInputTokens: 30000,
        maxOutputTokens: 32000,
        weight: 1,
        concurrentLimit: 1,
        rateLimit: 1,
        timeout: 300
    )
    /// API-dialog spinbox ranges (ui.dialogs.api_config_dialog constants):
    /// max_input_tokens 1000...200000000, max_output_tokens max 100000000,
    /// weight 1...10. Lower bound 1 for max_output_tokens is this rebuild's
    /// spinbox minimum; the observed bound is the 100000000 maximum.
    static let apiDialogMaxInputTokensRange = 1000...200_000_000
    static let apiDialogMaxOutputTokensRange = 1...100_000_000
    static let apiDialogWeightRange = 1...10

    // MARK: - Extensions (this rebuild)
    static let extendedProviders = [
        "Anthropic Claude",
        "OpenAI 兼容（自定义）",
        "Ollama（本机）",
        "LM Studio（本机）",
        "本地 GGUF 模型",
        "本机智能体",
    ]
    static let allProviders = ["本机智能体", "OpenAI 兼容（自定义）"]
        + (originalProviders + extendedProviders).filter { !["本机智能体", "OpenAI 兼容（自定义）"].contains($0) }
    static let extendedDefaultURLs: [String: String] = [
        "Anthropic Claude": "https://api.anthropic.com/v1/messages",
        "OpenAI 兼容（自定义）": "https://api.example.com/v1/chat/completions",
        "Ollama（本机）": "http://127.0.0.1:11434/api/generate",
        "LM Studio（本机）": "http://127.0.0.1:1234/v1/chat/completions",
    ]

    // MARK: - Flutter (find_dart_files @0x100b5f430)
    static let flutterSkipDirs: Set<String> = [
        "ios", ".pub", "build", "android", ".idea", "linux", "test",
        ".pub-cache", ".git", "macos", ".vscode", "integration_test",
        "windows", ".dart_tool", "web",
    ]
    static let flutterMaxInputTokensDefault = 50000

    // MARK: - Swift class rename (extract_class_names @0x100ca6730)
    static let swiftMinClassNameLength = 7
    static let swiftClassPrefixDefault = "MC"
    static let swiftNamingStrategyDefault = "mixed"
    static let systemClassPrefixes = [
        "UI", "NS", "CG", "CF", "CA", "AV", "CM", "CV", "WK", "JS", "SK",
        "SCN", "MK", "CL", "PK", "GK", "MTL", "MTK", "AR", "RK", "HK", "HM",
        "CK", "CD", "NK", "VN", "NL", "ML", "CN", "EK", "MP", "PH", "AS",
        "AU", "Swift", "Dispatch", "Combine", "OSLog", "os_", "Foundation",
        "Core", "Darwin", "Objective", "ObjC",
    ]

    // MARK: - OC methods (_safe_replace_method @0x100c5ac30)
    static let ocMethodSourceExtensions = [".m", ".h", ".mm", ".pch"]
    static let ocMethodPrefixDefault = "method"
    static let ocAutoScanFilterPrefixes = ["init", "set", "get", "test", "_"]

    // MARK: - Pod rename (execute_rename @0x100bff014)
    static let podWalkSkipDirs: Set<String> = [".git", "Pods", ".svn", "Carthage"]
    static let podIgnoreSuffixes = [".framework", ".xcframework", ".bundle"]

    // MARK: - Code injection (base_strategy.__init__ @0x100443498)
    static let injectionComplexityRange = 1...5
    static let injectionComplexityDefault = 3
    static let injectionRatioDefault = 30
    static let injectionPositions = ["方法开始", "方法中间", "方法结束", "随机位置", "多个位置"]
    static let flatteningMinComplexity = 4
    static let injectionDefaultFilterPatterns = [
        "^preferred.*Instance$", "^reuse.*Identifier$", "^description$",
        "^debugDescription$", "^hash$", "^isEqual.*", "^copy.*", "^mutableCopy.*",
    ]

    // MARK: - Steganography (prepare_payload @0x1004b7cb4 … split_data @0x1004b9528)
    static let stegoCoreChunkSize = 65536
    static let stegoUIChunkSizes = [2048, 4096, 8192, 16384, 32768]
    static let stegoUIChunkDefault = 4096
    static let stegoMarker: [UInt8] = [0xDE, 0xAD, 0xBE, 0xEF] + Array("STEG".utf8)
    static let stegoCompressionLevelNote = "zlib level 6"
    // Current append implementation only treats opaque DAT/BIN as safe.
    static let stegoSafeExtensionsManager = [".dat", ".bin"]
    static let stegoAppendCompatibleExtensions: Set<String> = [".dat", ".bin", ".png", ".jpg", ".jpeg", ".gif", ".webp", ".mp3", ".mp4"]
    static let stegoUICarrierExtensions = [".json", ".svga", ".plist", ".mp4", ".mp3", ".png", ".jpg", ".jpeg", ".webp", ".gif", ".lottie", ".dat", ".bin"]
    static let stegoLowSafetyExtensions: Set<String> = [".png", ".jpg", ".jpeg", ".gif", ".webp", ".mp3", ".mp4"]
    static let backupSuffix = ".confution-bak"

    // MARK: - Git incremental
    static let gitRefactorMaxWorkers = 4

    // MARK: - Local agents (extension; ACP + direct CLI exec, following how
    // Zed / Craft Anything / t3code drive already-installed agents instead of
    // asking for an API key inside this app)
    static let acpProtocolVersion = 1
    static let acpClientName = "Confution"
    static let acpClientVersion = "3.0.0"
    static let agentDiscoveryDirectories = [
        "/opt/homebrew/bin", "/usr/local/bin",
        "~/.local/bin", "~/bin", "~/.opencode/bin", "~/.bun/bin", "~/.npm-global/bin",
        "~/.cargo/bin", "~/.volta/bin", "~/.deno/bin", "~/.claude/local", "~/.grok/bin",
        "~/.local/share/mise/shims", "~/.asdf/shims",
        "~/.bun/install/global/node_modules/.bin",
    ]
    /// Glob patterns (one `*` path component) for version-manager installs
    /// that a Finder-launched GUI never sees on its stripped PATH:
    /// nvm / fnm / volta / mise Node installs are where `claude`, `codex`,
    /// `gemini` etc. commonly land when installed via npm.
    static let agentDiscoveryGlobPatterns = [
        "~/.nvm/versions/node/*/bin",
        "~/.local/share/fnm/node-versions/*/installation/bin",
        "~/.volta/tools/image/packages/*/bin",
        "~/.local/share/mise/installs/node/*/bin",
    ]
    static let permissionPolicies = ["询问我（推荐）", "自动允许", "自动拒绝"]

    // MARK: - Local models (extension)
    static let localModelSearchDirectories = [
        "~/.lmstudio/models",
        "~/Library/Application Support/LM Studio/models",
        "~/.cache/lm-studio/models",
        "~/.ollama/models",
        "~/.cache/huggingface/hub",
    ]
}

struct APIConfig: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String = ""
    var provider: String = ConfutionConstants.apiDialogDefaults.provider
    var apiKey: String = ""
    var apiURL: String = ConfutionConstants.apiDialogDefaults.apiURL
    var model: String = ""
    var multimodal: Bool = false
    var maxInputTokens: Int = ConfutionConstants.apiDialogDefaults.maxInputTokens
    var maxOutputTokens: Int = ConfutionConstants.apiDialogDefaults.maxOutputTokens
    var enabled: Bool = true
    var weight: Int = ConfutionConstants.apiDialogDefaults.weight
    var concurrentLimit: Int = ConfutionConstants.apiDialogDefaults.concurrentLimit
    var rateLimit: Int = ConfutionConstants.apiDialogDefaults.rateLimit
    var timeout: Int = ConfutionConstants.apiDialogDefaults.timeout
    // Optional so version-one configurations continue to decode.
    var agentName: String? = nil
    var agentCommand: String? = nil
    var agentEffort: String? = nil

    var displayName: String { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名配置" : name }
    var targetDescription: String {
        if isLocalAgentProvider {
            let agent = (agentCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (agentName ?? "未选择智能体") : "自定义 ACP 智能体"
            return "\(agent) · \(model.isEmpty ? "默认模型" : model) · \((agentEffort ?? "").isEmpty ? "默认档位" : AgentLaunchOptions.effortLabel(agentEffort!))"
        }
        let modelLabel = provider == "本地 GGUF 模型" ? (model as NSString).lastPathComponent : model
        return "\(provider) · \(modelLabel.isEmpty ? "未填模型" : modelLabel)"
    }

    var isLocalAgentProvider: Bool { provider == "本机智能体" }
    var isLocalModelProvider: Bool {
        provider == "Ollama（本机）" || provider == "LM Studio（本机）" || provider == "本地 GGUF 模型"
    }
    var needsAPIKey: Bool { !isLocalAgentProvider && !isLocalModelProvider }
}

struct SourceFileRef: Identifiable, Hashable, Sendable {
    var id: String { relativePath }
    let relativePath: String
    let absolutePath: String
    let size: Int
}

struct CarrierRef: Identifiable, Hashable {
    var id: String { absolutePath }
    let fileName: String
    let absolutePath: String
    let ext: String
    let size: Int
    let safety: String // 安全 / 中等 / 风险 levels mapped to high/medium/low:
    var safetyLevel: String {
        switch safety {
        case "安全": return "high"
        case "中等": return "medium"
        default: return "low"
        }
    }
    var selected: Bool = false
}
