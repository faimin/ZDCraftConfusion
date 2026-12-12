import Foundation
import Security
import LocalAuthentication

@MainActor
protocol ConfigurationStorage {
    func load() throws -> Data?
    func save(_ data: Data) throws
}

/// Used by screenshots and isolated tests; never touches a user's settings.
@MainActor
final class MemoryConfigurationStorage: ConfigurationStorage {
    private var data: Data?
    func load() -> Data? { data }
    func save(_ data: Data) { self.data = data }
}

/// The complete settings record, including provider keys, lives in the local
/// login keychain rather than a plaintext project file or UserDefaults.
@MainActor
struct KeychainConfigurationStorage: ConfigurationStorage {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.zdcraft.workbench.configuration",
         kSecAttrAccount as String: "workspace-v1"]
    }

    func load() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        // A background launch or screenshot must never show a keychain prompt.
        let context = LAContext()
        context.interactionNotAllowed = true
        request[kSecUseAuthenticationContext as String] = context
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw StorageError(status: status) }
        return item as? Data
    }

    func save(_ data: Data) throws {
        let attributes = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var request = query
            request[kSecValueData as String] = data
            request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(request as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StorageError(status: status) }
    }

    private struct StorageError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "无法访问本机钥匙串（状态 \(status)），配置尚未保存。" }
    }
}
