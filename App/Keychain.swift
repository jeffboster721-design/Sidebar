import Foundation
import Security

/// API keys and the Google sign-in live only in this device's Keychain. They are not backed up or synced.
enum Keychain {
    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Roundtable", // The app's first name. Changing it would lose saved keys.
            kSecAttrAccount as String: account,
        ]
    }

    static func key(for provider: ProviderID) -> String? { value(for: provider.rawValue) }
    static func set(_ key: String?, for provider: ProviderID) -> Bool { set(key, for: provider.rawValue) }

    static func value(for account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Returns false when the value could not be stored. `nil` removes it.
    static func set(_ value: String?, for account: String) -> Bool {
        SecItemDelete(baseQuery(account) as CFDictionary)
        guard let value else { return true }
        var item = baseQuery(account)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
