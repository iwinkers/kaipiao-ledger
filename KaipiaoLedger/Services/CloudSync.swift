import Foundation
import Combine
import CryptoKit
import CommonCrypto
import Security

/// iCloud 同步错误。
enum CloudSyncError: LocalizedError {
    case unavailable
    case remoteMissing
    case noPassword
    case wrongPassword
    case corrupt
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "iCloud Drive 不可用：请在系统设置中登录 Apple ID 并开启 iCloud Drive。"
        case .remoteMissing:
            return "iCloud 中还没有同步数据。"
        case .noPassword:
            return "缺少本机保存的同步密码，请重新输入。"
        case .wrongPassword:
            return "同步密码不正确，无法解密 iCloud 中的数据。"
        case .corrupt:
            return "云端同步文件已损坏或格式无法识别。"
        case .writeFailed(let m):
            return "写入 iCloud 失败：\(m)"
        }
    }
}

/// 云端信封：明文是 LedgerPayload 的 JSON，整体经“同步密码”派生密钥做 AES-GCM 加密。
struct CloudEnvelope: Codable {
    let version: Int
    let iterations: Int
    let salt: String
    let ciphertext: String
    let savedAt: Date
    let device: String?
}

/// 负责 iCloud Drive 目录读写与端到端加解密；不直接理解公司模型。
@MainActor
final class CloudSync: ObservableObject {
    static let folderName = "少年先生的会计助手"
    static let fileName = "ledger-sync.vault"

    @Published var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Keys.enabled) }
    }
    @Published var syncing = false
    @Published var lastSync: Date? {
        didSet {
            if let lastSync {
                defaults.set(lastSync.timeIntervalSince1970, forKey: Keys.lastSync)
            } else {
                defaults.removeObject(forKey: Keys.lastSync)
            }
        }
    }
    @Published var lastError: String?
    /// 云端是否已存在同步文件（用于区分“首次设置密码”和“输入已有密码”）。
    @Published var remotePresent = false

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let enabled = "icloudSyncEnabled"
        static let lastSync = "icloudLastSync"
    }

    init() {
        self.enabled = defaults.bool(forKey: Keys.enabled)
        let ts = defaults.double(forKey: Keys.lastSync)
        self.lastSync = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        refreshRemotePresence()
    }

    // MARK: - iCloud Drive 路径（非沙盒 App 直接使用云盘本地挂载目录，与电台一致）

    var cloudRoot: URL? {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    var folderURL: URL? {
        cloudRoot?.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    var fileURL: URL? {
        folderURL?.appendingPathComponent(Self.fileName)
    }

    var isAvailable: Bool {
        guard let root = cloudRoot, FileManager.default.fileExists(atPath: root.path) else {
            return false
        }
        return FileManager.default.isWritableFile(atPath: root.path)
    }

    func refreshRemotePresence() {
        guard let url = fileURL else { remotePresent = false; return }
        remotePresent = FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: - 同步密码（仅存本机钥匙串，不跨机）

    var savedPassword: String? {
        KeychainStore.readString(account: KeychainStore.Account.syncPassword)
    }

    func savePassword(_ password: String) {
        KeychainStore.saveString(password, account: KeychainStore.Account.syncPassword)
    }

    func clearPassword() {
        KeychainStore.delete(account: KeychainStore.Account.syncPassword)
    }

    // MARK: - 云端读写

    /// 读取并解密云端快照，返回 LedgerPayload 的 JSON 数据。
    func fetchPlaintext(password: String) throws -> Data {
        guard isAvailable else { throw CloudSyncError.unavailable }
        guard let url = fileURL,
              FileManager.default.fileExists(atPath: url.path) else {
            throw CloudSyncError.remoteMissing
        }
        let fileData: Data
        do {
            fileData = try Data(contentsOf: url)
        } catch {
            throw CloudSyncError.writeFailed(error.localizedDescription)
        }
        return try CloudCipher.open(fileData, password: password)
    }

    /// 加密并原子写入云端快照。
    func pushPlaintext(_ plaintext: Data, password: String) throws {
        guard isAvailable, let dir = folderURL, let url = fileURL else {
            throw CloudSyncError.unavailable
        }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let blob = try CloudCipher.seal(plaintext, password: password)
            try blob.write(to: url, options: [.atomic])
            refreshRemotePresence()
        } catch let error as CloudSyncError {
            throw error
        } catch {
            throw CloudSyncError.writeFailed(error.localizedDescription)
        }
    }
}

/// 同步文件的密钥派生与认证加密。
enum CloudCipher {
    static let iterations = 200_000
    private static let keyLength = 32

    static func seal(_ plaintext: Data, password: String) throws -> Data {
        var salt = Data(count: keyLength)
        let status = salt.withUnsafeMutableBytes { ptr in
            SecRandomCopyBytes(kSecRandomDefault, keyLength, ptr.baseAddress!)
        }
        guard status == errSecSuccess else { throw CloudSyncError.corrupt }

        let key = deriveKey(password: password, salt: salt, iterations: iterations)
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw CloudSyncError.corrupt
        }

        let envelope = CloudEnvelope(
            version: 1,
            iterations: iterations,
            salt: salt.base64EncodedString(),
            ciphertext: combined.base64EncodedString(),
            savedAt: Date(),
            device: Host.current().localizedName
        )
        return try JSONEncoder().encode(envelope)
    }

    static func open(_ blob: Data, password: String) throws -> Data {
        let envelope: CloudEnvelope
        do {
            envelope = try JSONDecoder().decode(CloudEnvelope.self, from: blob)
        } catch {
            throw CloudSyncError.corrupt
        }
        guard let salt = Data(base64Encoded: envelope.salt),
              let ciphertext = Data(base64Encoded: envelope.ciphertext) else {
            throw CloudSyncError.corrupt
        }
        let key = deriveKey(password: password, salt: salt, iterations: envelope.iterations)
        do {
            let box = try AES.GCM.SealedBox(combined: ciphertext)
            return try AES.GCM.open(box, using: key)
        } catch {
            // GCM 认证失败通常是密码错误，也可能是文件损坏。
            throw CloudSyncError.wrongPassword
        }
    }

    private static func deriveKey(password: String, salt: Data, iterations: Int) -> SymmetricKey {
        let passwordBytes = Array(password.utf8)
        let saltBytes = Array(salt)
        var derived = Data(count: keyLength)

        derived.withUnsafeMutableBytes { outPtr in
            saltBytes.withUnsafeBufferPointer { saltPtr in
                passwordBytes.withUnsafeBufferPointer { pwPtr in
                    _ = CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwPtr.baseAddress, passwordBytes.count,
                        saltPtr.baseAddress, saltBytes.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        outPtr.bindMemory(to: UInt8.self).baseAddress,
                        keyLength
                    )
                }
            }
        }
        return SymmetricKey(data: derived)
    }
}
