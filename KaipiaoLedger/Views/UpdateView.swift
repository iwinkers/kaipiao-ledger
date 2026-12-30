import SwiftUI

/// 点击侧边栏版本号后的「检查更新」面板。
struct UpdateView: View {
    @EnvironmentObject private var updater: AppUpdater

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            if updater.busy {
                progressContent
            } else if let error = updater.installError {
                errorContent(error)
            } else if let release = updater.release {
                releaseContent(release)
            } else if let message = updater.infoMessage {
                infoContent(message)
            } else {
                checkingContent
            }
        }
        .padding(22)
        .frame(width: 460)
        .interactiveDismissDisabled(updater.busy)
    }

    // MARK: 标题

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(.tint)
            Text("软件更新")
                .font(.system(size: 18, weight: .semibold))
            Spacer()
            if !updater.busy {
                Button {
                    updater.presented = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
        }
    }

    // MARK: 检查中

    private var checkingContent: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("正在检查更新…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("取消") { updater.cancelCheck() }
        }
        .padding(.vertical, 8)
    }

    // MARK: 已是最新 / 检查失败

    private func infoContent(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: updater.infoIsError
                      ? "exclamationmark.triangle.fill"
                      : "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(updater.infoIsError ? .orange : .green)
                Text(message)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }

            HStack {
                if updater.infoIsError {
                    Button("打开发布页") { updater.openReleasePage() }
                }
                Spacer()
                Button("关闭") { updater.presented = false }
                Button("重新检查") { updater.checkForUpdates() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: 发现新版本

    private func releaseContent(_ release: ReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("发现新版本 \(release.version)")
                .font(.headline)

            if let notes = release.notes, !notes.isEmpty {
                ScrollView {
                    Text(plainNotes(notes))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(height: 200)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Button {
                    updater.openReleasePage()
                } label: {
                    Text("发布页")
                }
                Spacer()
                Button("稍后") { updater.presented = false }
                Button {
                    Task { await updater.install() }
                } label: {
                    Label("立即更新", systemImage: "arrow.down.to.line")
                }
                .buttonStyle(.borderedProminent)
                .disabled(release.assetURL == nil)
                .help(release.assetURL == nil ? "该版本未提供安装包，可前往发布页下载" : "下载并安装后自动重启")
            }
        }
    }

    // MARK: 下载 / 安装进度

    private var progressContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = updater.progress {
                ProgressView(value: p) {
                    Text(updater.statusText)
                        .font(.subheadline)
                } currentValueLabel: {
                    Text("\(Int((p * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView() {
                    Text(updater.statusText)
                        .font(.subheadline)
                }
            }
            Text("下载完成后会自动替换并重启，数据与设置不受影响。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    // MARK: 失败

    private func errorContent(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("打开发布页手动下载") { updater.openReleasePage() }
                Spacer()
                Button("关闭") { updater.presented = false }
                if updater.release?.assetURL != nil {
                    Button("重试") { Task { await updater.install() } }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    /// Release Markdown 转纯文本（与应用搭一致的轻量处理）。
    private func plainNotes(_ md: String) -> String {
        var s = md
        s = s.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\*\\*|__|`", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?m)^\\s*#{1,6}\\s*", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "(?m)^\\s*[-*]\\s+", with: "• ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
