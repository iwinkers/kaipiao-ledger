import Foundation

// 开发自测：与 CloudSync.swift / KeychainStore.swift 一起编译，验证同步信封的
// PBKDF2 派生 + AES-GCM 加解密往返、错误密码与篡改拒绝。不访问 iCloud / 钥匙串。
//
//   xcrun swiftc -target arm64-apple-macos14.0 \
//     KaipiaoLedger/Services/CloudSync.swift \
//     KaipiaoLedger/Services/KeychainStore.swift \
//     tools/ciphercheck/main.swift -o /tmp/ciphertest && /tmp/ciphertest

var failures = 0
func check(_ cond: Bool, _ message: String) {
    print(cond ? "PASS: \(message)" : "FAIL: \(message)")
    if !cond { failures += 1 }
}

let plaintext = Data("少年先生的会计助手 · 公司税号/密码/账号 · 48 家".utf8)
let password = "temp-sync-2026"

do {
    let blob = try CloudCipher.seal(plaintext, password: password)
    check(!blob.isEmpty, "密封产出非空信封（\(blob.count) 字节）")

    let envelope = try JSONDecoder().decode(CloudEnvelope.self, from: blob)
    check(envelope.version == 1, "信封版本为 1")
    check(envelope.iterations == CloudCipher.iterations, "迭代数为 \(CloudCipher.iterations)")
    check(Data(base64Encoded: envelope.salt)?.count == 32, "salt 为 32 字节")

    let opened = try CloudCipher.open(blob, password: password)
    check(opened == plaintext, "正确密码解密得到一致明文")

    do {
        _ = try CloudCipher.open(blob, password: "wrong-password")
        check(false, "错误密码应当解密失败")
    } catch CloudSyncError.wrongPassword {
        check(true, "错误密码被拒绝（wrongPassword）")
    }

    // 篡改信封密文中间的一个 base64 字符，GCM 认证应当失败。
    if var json = String(data: blob, encoding: .utf8),
       let keyRange = json.range(of: "\"ciphertext\":\"") {
        let pos = json.index(keyRange.upperBound, offsetBy: 8)
        let original = json[pos]
        json.replaceSubrange(pos...pos, with: original == "A" ? "B" : "A")
        do {
            _ = try CloudCipher.open(Data(json.utf8), password: password)
            check(false, "篡改密文应当认证失败")
        } catch CloudSyncError.wrongPassword {
            check(true, "篡改密文被 GCM 认证拒绝")
        }
    } else {
        check(false, "定位密文字段以构造篡改样本")
    }
} catch {
    check(false, "自测抛错：\(error)")
}

print(failures == 0 ? "ALL_OK" : "FAILED_\(failures)")
exit(failures == 0 ? 0 : 1)
