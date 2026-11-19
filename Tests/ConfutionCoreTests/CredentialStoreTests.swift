import Foundation
import Security
import Testing
@testable import ConfutionCore

struct CredentialStoreTests {
    @Test func queryIsRestrictedToApplicationAndProvider() throws {
        let id = UUID()
        let query = KeychainCredentialStore.query(providerID: id)
        #expect(query[kSecAttrService as String] as? String == "ConfutionNative.providers")
        #expect(query[kSecAttrAccount as String] as? String == id.uuidString)
        #expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
        #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
        #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(throws: (any Error).self) { try KeychainCredentialStore.check(errSecAuthFailed) }
        try KeychainCredentialStore.check(errSecSuccess)
    }
}
