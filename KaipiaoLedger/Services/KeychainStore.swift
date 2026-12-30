import Foundation
import Security

/// 钥匙串读写：仅保存 256-bit 主密钥，不保存业务数据。
enum KeychainStore {
    static let service = "com.iwinkers.ledger.vault"

    enum Account {
        static let masterKey = "master-key-v1"
        /// iCloud 同步密码（仅本机保存，用于自动同步；不随 iCloud 钥匙串跨机）。
        static let syncPassword = "sync-password-v1"
        /// 免密宽限：最近一次通过系统验证的时间戳（仅本机，不跨机同步）。
        static let unlockGrant = "unlock-grant-v1"
    }

    // MARK: - 字符串便捷读写

    static func readString(account: String) -> String? {
        guard let data = read(account: account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func saveString(_ value: String, account: String) -> OSStatus {
        save(Data(value.utf8), account: account)
    }

    @discardableResult
    static func delete(account: String) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        return SecItemDelete(query as CFDictionary)
    }

    static func read(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    @discardableResult
    static func save(_ data: Data, account: String) -> OSStatus {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let lookupStatus = SecItemCopyMatching(base as CFDictionary, nil)
        if lookupStatus == errSecSuccess {
            return SecItemUpdate(
                base as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            )
        }

        var attributes = base
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil)
    }
}
