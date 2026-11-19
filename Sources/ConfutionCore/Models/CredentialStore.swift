import Foundation
import Security

public protocol CredentialStore: Sendable {
    func read(providerID: UUID) async throws -> String?
    func set(_ credential: String, providerID: UUID) async throws
    func delete(providerID: UUID) async throws
}

public struct CredentialError: Error, Sendable {
    public let status: OSStatus
}

public actor KeychainCredentialStore: CredentialStore {
    public init() {}

    static func query(providerID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "ConfutionNative.providers",
         kSecAttrAccount as String: providerID.uuidString,
         kSecUseDataProtectionKeychain as String: true,
         kSecAttrSynchronizable as String: false]
    }

    static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw CredentialError(status: status) }
    }

    public func read(providerID: UUID) throws -> String? {
        var query = Self.query(providerID: providerID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try Self.check(status)
        guard let data = result as? Data, let credential = String(data: data, encoding: .utf8) else {
            throw CredentialError(status: errSecDecode)
        }
        return credential
    }

    public func set(_ credential: String, providerID: UUID) throws {
        guard !credential.isEmpty, !credential.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw ProviderError.missingCredential
        }
        let query = Self.query(providerID: providerID)
        let attributes: [String: Any] = [kSecValueData as String: Data(credential.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query.merging(attributes) { _, new in new }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            try Self.check(SecItemAdd(item as CFDictionary, nil))
        } else { try Self.check(status) }
    }

    public func delete(providerID: UUID) throws {
        let status = SecItemDelete(Self.query(providerID: providerID) as CFDictionary)
        if status != errSecItemNotFound { try Self.check(status) }
    }
}
