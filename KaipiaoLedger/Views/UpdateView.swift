import SwiftUI

/// 点击侧边栏版本号后的「检查更新」面板（系统原生风格）。
struct UpdateView: View {
    @EnvironmentObject private var updater: AppUpdater
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("软件更新")
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 10)

            Form {
                content
            }
            .formStyle(.grouped)

            Divider()

            HStack(spacing: 12) {
                Spacer()
                buttons
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 460)
        .interactiveDismissDisabled(updater.busy)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if updater.busy {
            progressSection
        } else if updater.installError != nil {
            errorSection
        } else if let release = updater.release {
            releaseSection(release)
        } else if updater.infoMessage != nil {
            infoSection
        } else {
            checkingSection
        }
    }

    private var checkingSection: some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("正在检查更新…")
                .foregroundStyle(.secondary)
        }
    }

    private var infoSection: some View {
        let isError = updater.infoIsError
        return Label(
            updater.infoMessage ?? "",
            systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
        )
        .foregroundStyle(isError ? .orange : .secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func releaseSection(_ release: ReleaseInfo) -> some View {
        Group {
            Section {
                Text("发现新版本 \(release.version)")
                    .font(.headline)
                if let notes = release.notes, !notes.isEmpty {
                    Text(plainNotes(notes))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = updater.progress {
                ProgressView(value: p) {
                    Text(updater.statusText)
                        .foregroundStyle(.secondary)
                } currentValueLabel: {
                    Text("\(Int((p * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView {
                    Text(updater.statusText)
                        .foregroundStyle(.secondary)
                }
            }
            Text("下载完成后会自动替换并重启，数据与设置不受影响。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var errorSection: some View {
        Label(updater.installError ?? "", systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 按钮

    @ViewBuilder
    private var buttons: some View {
        if updater.busy {
            EmptyView()
        } else if updater.installError != nil {
            Button("打开发布页手动下载") { updater.openReleasePage() }
            Button("关闭") { close() }
            Button("重试") { Task { await updater.install() } }
                .buttonStyle(.borderedProminent)
        } else if let release = updater.release {
            Button("发布页") { updater.openReleasePage() }
            Button("稍后") { close() }
            Button {
                Task { await updater.install() }
            } label: {
                Label("立即更新", systemImage: "arrow.down.to.line")
            }
            .buttonStyle(.borderedProminent)
            .disabled(release.assetURL == nil)
            .help(release.assetURL == nil ? "该版本未提供安装包，可前往发布页下载" : "下载并安装后自动重启")
        } else if updater.infoMessage != nil {
            if updater.infoIsError {
                Button("打开发布页") { updater.openReleasePage() }
            }
            Button("关闭") { close() }
            Button("重新检查") { updater.checkForUpdates() }
                .buttonStyle(.borderedProminent)
        } else {
            Button("取消") { updater.cancelCheck() }
        }
    }

    private func close() {
        updater.presented = false
        dismiss()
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
