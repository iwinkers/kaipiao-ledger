import Foundation
import CryptoKit

/// AES-GCM 加密；密钥来自钥匙串，密文落盘到 Application Support。
enum Vault {
    enum VaultError: Error {
        case encodeFailed
    }

    /// 读取已有主密钥；首次使用时生成并写入钥匙串。
    static func loadOrCreateKey() -> SymmetricKey {
        if let data = KeychainStore.read(account: KeychainStore.Account.masterKey),
           data.count == 32 {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        KeychainStore.save(keyData, account: KeychainStore.Account.masterKey)
        return key
    }

    static func encrypt(_ plaintext: Data, using key: SymmetricKey) throws -> Data {
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else { throw VaultError.encodeFailed }
        return combined
    }

    static func decrypt(_ blob: Data, using key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: blob)
        return try AES.GCM.open(box, using: key)
    }
}
