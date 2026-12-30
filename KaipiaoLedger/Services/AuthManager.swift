import Foundation
import LocalAuthentication

@MainActor
final class AuthManager: ObservableObject {
    @Published var authenticated = false
    @Published var isEvaluating = false
    @Published var message: String?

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

    func reset() {
        authenticated = false
        message = nil
    }
}
