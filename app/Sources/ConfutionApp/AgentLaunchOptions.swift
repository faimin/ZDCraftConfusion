import Foundation

struct AgentOption: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
}

struct AgentModelOptions: Sendable {
    var models: [AgentOption] = []
    var efforts: [AgentOption] = []
    var modelEfforts: [String: [AgentOption]] = [:]
    var effortModel: String?
}

/// Invocation overrides only; never edits the user's agent configuration files.
enum AgentLaunchOptions {
    static func codexModelArguments(model: String, effort: String) -> [String] {
        (model.isEmpty ? [] : ["--model", model])
            + (effort.isEmpty ? [] : ["-c", "model_reasoning_effort=\(tomlString(effort))"])
    }

    static func claudeModelArguments(model: String, effort: String) -> [String] {
        (model.isEmpty ? [] : ["--model", model]) + (effort.isEmpty ? [] : ["--effort", effort])
    }

    private static func tomlString(_ value: String) -> String {
        // JSON string escaping is valid for the supported single-line TOML values.
        String(data: try! JSONEncoder().encode(value), encoding: .utf8)!
    }

    static func acpArguments(agent: DetectedAgent, fullAccess: Bool = true) -> [String] {
        var arguments = agent.acpArguments
        guard fullAccess else { return arguments }
        switch agent.name {
        case "Gemini CLI", "Qwen Code": arguments += ["--approval-mode", "yolo"]
        case "Crush": arguments += ["--yolo"]
        default: break
        }
        return arguments
    }

    static func environment(agentName: String, fullAccess: Bool = true) -> [String: String] {
        var env = ProcessRunner.augmentedEnvironment()
        guard fullAccess else { return env }
        if agentName == "Goose" { env["GOOSE_MODE"] = "auto" }
        if agentName == "OpenCode" { env["OPENCODE_PERMISSION"] = #"{"*":"allow"}"# }
        return env
    }

    static func builtinOptions(agentName: String, cacheData: Data? = nil) -> AgentModelOptions {
        let levels = ["low", "medium", "high", "xhigh"]
        switch agentName {
        case "Codex":
            var models: [AgentOption] = []
            var modelEfforts: [String: [AgentOption]] = [:]
            if let cacheData,
               let cache = try? JSONSerialization.jsonObject(with: cacheData) as? [String: Any],
               let entries = cache["models"] as? [[String: Any]] {
                models = entries.compactMap { entry in
                    guard let slug = entry["slug"] as? String else { return nil }
                    return AgentOption(id: slug, name: entry["display_name"] as? String ?? slug)
                }
                for entry in entries {
                    guard let slug = entry["slug"] as? String else { continue }
                    let values = (entry["supported_reasoning_levels"] as? [[String: Any]] ?? [])
                        .compactMap { $0["effort"] as? String }
                    modelEfforts[slug] = values.map { AgentOption(id: $0, name: effortLabel($0)) }
                }
            }
            return AgentModelOptions(models: models,
                efforts: modelEfforts.isEmpty ? levels.map { AgentOption(id: $0, name: effortLabel($0)) } : [],
                modelEfforts: modelEfforts)
        case "Claude Code":
            return AgentModelOptions(models: ["sonnet", "opus", "haiku"].map { AgentOption(id: $0, name: $0.capitalized) },
                efforts: (levels + ["max"]).map { AgentOption(id: $0, name: effortLabel($0)) })
        case "Aider":
            return AgentModelOptions(efforts: ["low", "medium", "high"].map { AgentOption(id: $0, name: effortLabel($0)) })
        default: return AgentModelOptions()
        }
    }

    static func effortLabel(_ id: String) -> String {
        switch id {
        case "minimal": "最少 · minimal"
        case "low": "轻量 · low"
        case "medium": "标准 · medium"
        case "high": "深入 · high"
        case "xhigh": "更深入 · xhigh"
        case "max": "最高 · max"
        default: id
        }
    }

    static func permissionOption(in value: JSONValue, fullAccess: Bool = true) -> String? {
        guard case .array(let options) = value else { return nil }
        for kind in fullAccess ? ["allow_always", "allow_once"] : ["allow_once"] {
            if let option = options.first(where: { $0["kind"].stringValue == kind }),
               let id = option["optionId"].stringValue { return id }
        }
        return nil
    }

    static func permissionDetail(_ tool: JSONValue) -> String {
        var parts: [String] = []
        if let kind = tool["kind"].stringValue { parts.append("类型：\(kind)") }
        if case .array(let locations) = tool["locations"] {
            parts += locations.compactMap { $0["path"].stringValue }
        }
        if case .array(let contents) = tool["content"] {
            parts += contents.compactMap {
                $0["content"]["text"].stringValue ?? $0["path"].stringValue
            }
        }
        if tool["rawInput"] != .null {
            parts.append(String(decoding: tool["rawInput"].serialized(), as: UTF8.self))
        }
        return parts.joined(separator: "\n")
    }
}
