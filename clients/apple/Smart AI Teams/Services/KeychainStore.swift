import Foundation
import Security

enum KeychainStore {
    static func save(key: String, value: String, service: String) throws {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: "KeychainStore", code: Int(status))
        }
    }

    static func load(key: String, service: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(key: String, service: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

#if targetEnvironment(macCatalyst) && SAT_LOCAL_MAC
/// A locally signed Mac build has no team Keychain access group. Credentials
/// live only in this process and are discarded on quit or ordinary sign-out.
@MainActor
enum SessionCredentialStore {
    private static var values: [String: [String: String]] = [:]

    static func clearAll() {
        values.removeAll()
    }

    static func save(key: String, value: String, service: String) throws {
        values[service, default: [:]][key] = value
    }

    static func load(key: String, service: String) -> String? {
        values[service]?[key]
    }

    static func delete(key: String, service: String) {
        values[service]?[key] = nil
    }
}
#else
typealias SessionCredentialStore = KeychainStore
#endif
