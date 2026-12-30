import Foundation
import LocalAuthentication

/// 打开 App 的免密宽限设置（单位：小时）。0 表示每次打开都需要系统验证。
enum UnlockGrace {
    static let hoursKey = "unlockGraceHours"
    static let options = [0, 8, 24]

    static var hours: Int {
        let value = UserDefaults.standard.integer(forKey: hoursKey)
        return options.contains(value) ? value : 0
    }
}

@MainActor
final class AuthManager: ObservableObject {
    @Published var authenticated = false
    @Published var isEvaluating = false
    @Published var message: String?

    /// 启动时若仍处于免密宽限期，则直接放行。
    /// 仅在“真正通过系统验证”时写入时间戳，免密进入不会续期，因此是固定时长窗口。
    @discardableResult
    func tryGraceUnlock() -> Bool {
        let hours = UnlockGrace.hours
        guard hours > 0,
              let raw = KeychainStore.readString(account: KeychainStore.Account.unlockGrant),
              let timestamp = Double(raw) else {
            return false
        }

        let elapsed = Date().timeIntervalSince1970 - timestamp
        guard elapsed >= 0, elapsed <= TimeInterval(hours) * 3600 else {
            // 已过期或时间异常：清理失效凭据，回落到正常验证。
            KeychainStore.delete(account: KeychainStore.Account.unlockGrant)
            return false
        }

        message = nil
        authenticated = true
        return true
    }

    /// 触发 Touch ID / 开机密码验证。
    func authenticate() async {
        let context = LAContext()
        context.localizedCancelTitle = "取消"
        context.localizedFallbackTitle = "使用开机密码"

        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            self.message = "本机尚未设置开机密码，无法进行身份验证。请先在“系统设置 → 触控 ID 与密码”中开启密码。"
            return
        }

        isEvaluating = true
        defer { isEvaluating = false }

        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "解锁少年先生的会计助手"
            )
            if success {
                message = nil
                authenticated = true
                persistGrantAfterSuccess()
            }
        } catch let laError as LAError {
            switch laError.code {
            case .userCancel, .appCancel, .systemCancel, .userFallback:
                // 用户主动取消或转向密码输入，不显示错误。
                break
            default:
                message = laError.localizedDescription
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// 验证成功后按当前设置记录（或清除）免密起点。
    private func persistGrantAfterSuccess() {
        if UnlockGrace.hours > 0 {
            KeychainStore.saveString(
                String(Date().timeIntervalSince1970),
                account: KeychainStore.Account.unlockGrant
            )
        } else {
            KeychainStore.delete(account: KeychainStore.Account.unlockGrant)
        }
    }

    /// 手动锁定：立即结束本轮免密宽限，下次打开必须重新验证。
    func reset() {
        authenticated = false
        message = nil
        KeychainStore.delete(account: KeychainStore.Account.unlockGrant)
    }
}
