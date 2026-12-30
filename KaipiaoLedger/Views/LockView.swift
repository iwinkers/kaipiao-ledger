import SwiftUI

struct LockView: View {
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var store: DataStore

    var body: some View {
        VStack(spacing: 18) {
            Spacer()

            Image(systemName: "lock.shield.fill")
                .font(.system(size: 58, weight: .regular))
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)

            Text("少年先生的会计助手")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)

            Text("税号、密码与银行账号均已加密，验证身份后查看")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if let message = auth.message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
            if let error = store.loadError {
                Label(error, systemImage: "xmark.octagon.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }

            Button {
                Task { await auth.authenticate() }
            } label: {
                HStack(spacing: 8) {
                    if auth.isEvaluating {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "touchid")
                    }
                    Text(auth.isEvaluating ? "正在验证…" : "使用 Touch ID / 开机密码解锁")
                }
                .frame(minWidth: 240)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(auth.isEvaluating)
            .padding(.top, 6)

            Spacer()

            Text("数据仅保存在本机 · AES-256-GCM 加密 · 主密钥存于钥匙串")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !auth.authenticated {
                await auth.authenticate()
            }
        }
    }
}
