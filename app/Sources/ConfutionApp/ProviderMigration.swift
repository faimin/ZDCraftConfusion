import Foundation

extension APIConfig {
    /// Compatibility tokens only. Never replace saved endpoints, credentials,
    /// models or IDs when removing the old service-specific display name.
    func migratingLegacyProvider() -> APIConfig {
        var result = self
        if provider.caseInsensitiveCompare("Doubao") == .orderedSame || provider == "豆包" {
            result.provider = "OpenAI 兼容（自定义）"
        }
        result.name = name.replacingOccurrences(of: "Doubao", with: "OpenAI 兼容", options: .caseInsensitive)
            .replacingOccurrences(of: "豆包", with: "OpenAI 兼容")
        return result
    }
}
