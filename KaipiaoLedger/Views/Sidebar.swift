import SwiftUI
import AppKit

/// 统一的版本号展示文本「x.y.z (build)」。
enum AppVersion {
    static var display: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String
        if let build, !build.isEmpty { return "\(short) (\(build))" }
        return short
    }
}

// MARK: - 侧边栏毛玻璃材质（不随实色板衰减）

struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let fx = NSVisualEffectView()
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.material = .underWindowBackground
        fx.autoresizingMask = [.width, .height]
        return fx
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - 品牌图标（随深浅外观切换）

struct BrandIcon: View {
    var size: CGFloat = 44
    @Environment(\.colorScheme) private var colorScheme

    private static var trimmedCache: [String: NSImage] = [:]
    private static var fallbackTrimmed: NSImage?

    private var image: NSImage? {
        let name = colorScheme == .dark ? "brand-dark" : "brand-light"
        if let cached = Self.trimmedCache[name] { return cached }
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            let trimmed = img.trimmingTransparentBorder()
            Self.trimmedCache[name] = trimmed
            return trimmed
        }
        if Self.fallbackTrimmed == nil {
            Self.fallbackTrimmed = NSApp.applicationIconImage?.trimmingTransparentBorder()
        }
        return Self.fallbackTrimmed
    }

    var body: some View {
        Image(nsImage: image ?? NSImage())
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
    }
}

private extension NSImage {
    /// 裁掉四周完全透明的边距，使不透明内容紧贴显示框；扫不到内容或无 alpha 时原样返回。
    func trimmingTransparentBorder() -> NSImage {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return self }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0,
              let provider = cg.dataProvider,
              let data = provider.data,
              let base = CFDataGetBytePtr(data) else { return self }
        let bpp = cg.bitsPerPixel / 8
        let stride = cg.bytesPerRow
        let hasAlpha = cg.bitsPerPixel > 24
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            let row = base.advanced(by: y * stride)
            for x in 0..<w {
                let px = row.advanced(by: x * bpp)
                let alpha: UInt8 = hasAlpha ? px[bpp - 1] : 255
                if alpha > 8 {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return self }
        let crop = CGRect(x: minX, y: h - maxY - 1, width: maxX - minX + 1, height: maxY - minY + 1)
        guard let cropped = cg.cropping(to: crop) else { return self }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }
}

// MARK: - 品牌区：图标（点击打开设置）+ 名称 + 版本号

struct BrandHeader: View {
    let onTapIcon: () -> Void
    let onLock: () -> Void
    @EnvironmentObject private var updater: AppUpdater
    @State private var hoveringVersion = false

    private var versionText: String { AppVersion.display }

    var body: some View {
        HStack(spacing: 11) {
            Button(action: onTapIcon) {
                BrandIcon(size: 40)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("设置")

            VStack(alignment: .leading, spacing: 2) {
                Text("少年先生的\n会计助手")
                    .font(.system(size: 19.5, weight: .semibold))
                    .lineLimit(2)
                Button {
                    updater.checkForUpdates()
                } label: {
                    HStack(spacing: 3) {
                        Text(versionText)
                            .font(.system(size: 12))
                            .lineLimit(1)
                        if updater.hasUpdate {
                            // 发现新版本：常驻绿色下载徽标。
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.green)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 8.5, weight: .semibold))
                                // 常驻占位、hover 才显现，避免显隐引起布局跳动。
                                .opacity(hoveringVersion ? 1 : 0)
                        }
                    }
                    .foregroundStyle(updater.hasUpdate
                                     ? Color.accentColor
                                     : (hoveringVersion ? Color.accentColor : Color.secondary))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(updater.hasUpdate ? "发现新版本，点击更新" : "点击检查更新")
                .onHover { hoveringVersion = $0 }
                .animation(.easeInOut(duration: 0.15), value: hoveringVersion)
                .animation(.easeInOut(duration: 0.2), value: updater.hasUpdate)
            }
            Spacer(minLength: 0)

            Button(action: onLock) {
                Image(systemName: "lock")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("立即锁定")
        }
        .padding(.horizontal, 14)
        .padding(.top, -5)
        .padding(.bottom, 8)
    }
}

// MARK: - 玻璃搜索框

struct GlassSearchField: View {
    @Binding var text: String
    var prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .focusable(false)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassCapsule()
    }
}

// MARK: - 液态玻璃胶囊底

/// 与「少年先生的电台」搜索框同款胶囊：macOS 26 用原生液态玻璃，旧系统回退材质。
struct GlassCapsule: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var clear: Bool = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let glass = (clear ? Glass.clear : Glass.regular).interactive()
            content
                .glassEffect(glass, in: .capsule)
                .overlay(
                    Capsule().strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.07),
                        lineWidth: 0.8
                    )
                )
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.quaternary, lineWidth: 0.8))
        }
    }
}

extension View {
    func glassCapsule(clear: Bool = false) -> some View {
        modifier(GlassCapsule(clear: clear))
    }
}

// MARK: - 设置面板

struct AppSettingsView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var updater: AppUpdater
    @Environment(\.dismiss) private var dismiss
    @AppStorage("sidebarOpacity") private var sidebarOpacity = 0.0
    @AppStorage(AppUpdater.autoCheckKey) private var autoCheckUpdates = true
    @AppStorage(UnlockGrace.hoursKey) private var graceHours = 0

    @State private var grantDate: Date?
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var busy = false
    @State private var actionError: String?
    @State private var showDisableConfirm = false

    private var cloud: CloudSync { store.cloud }

    private var timeText: String {
        guard let date = cloud.lastSync else { return "尚未同步" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM月dd日 HH:mm"
        return "上次同步 \(f.string(from: date))"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设置")
                    .font(.headline)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)

            Form {
                appearanceSection
                securitySection
                cloudSection
                updateSection
            }
            .formStyle(.grouped)
        }
        .frame(width: 480, height: 700)
        .onAppear {
            cloud.refreshRemotePresence()
            refreshGrantDate()
        }
        .alert("关闭 iCloud 同步？", isPresented: $showDisableConfirm) {
            Button("关闭同步", role: .destructive) { store.disableCloud() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("关闭后本机不再自动同步，iCloud 中已有的加密数据会保留；重新开启需再次输入同步密码。")
        }
    }

    // MARK: 外观

    private var appearanceSection: some View {
        Section("侧边栏") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("侧边栏不透明度")
                        .font(.system(size: 15))
                    Spacer()
                    Text("\(Int((sidebarOpacity * 100).rounded()))%")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                Slider(value: $sidebarOpacity, in: 0...1)
                Text("0% 毛玻璃，100% 实底，拖动实时预览。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: 安全

    private var securitySection: some View {
        Section("安全") {
            Picker("打开 App 时", selection: $graceHours) {
                Text("每次都验证").tag(0)
                Text("8 小时内免密").tag(8)
                Text("24 小时内免密").tag(24)
            }
            .font(.system(size: 15))

            if let status = graceStatusText {
                Text(status)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            Text("宽限期内重开免验证；到期或手动锁定后需重新验证。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .onChange(of: graceHours) { _, newValue in
            if newValue == 0 {
                // 收紧为每次验证：立即清除本机免密起点。
                KeychainStore.delete(account: KeychainStore.Account.unlockGrant)
                grantDate = nil
            } else {
                refreshGrantDate()
            }
        }
    }

    private func refreshGrantDate() {
        guard graceHours > 0,
              let raw = KeychainStore.readString(account: KeychainStore.Account.unlockGrant),
              let timestamp = Double(raw) else {
            grantDate = nil
            return
        }
        grantDate = Date(timeIntervalSince1970: timestamp)
    }

    private var graceStatusText: String? {
        guard graceHours > 0 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM月dd日 HH:mm"

        guard let grantDate else {
            return "下次成功验证后开始计算 \(graceHours) 小时免密期。"
        }
        let expire = grantDate.addingTimeInterval(TimeInterval(graceHours) * 3600)
        if expire > Date() {
            return "上次验证 \(formatter.string(from: grantDate))，免密至 \(formatter.string(from: expire))。"
        }
        return "免密期已过，下次打开需验证。"
    }

    // MARK: 软件更新

    private var updateSection: some View {
        Section("软件更新") {
            Toggle("自动检查更新", isOn: $autoCheckUpdates)
                .font(.system(size: 15))

            HStack(spacing: 8) {
                Text("当前版本 \(AppVersion.display)")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if updater.hasUpdate, let newVersion = updater.release?.version {
                    Text("发现 \(newVersion)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)
            }

            if let text = lastCheckText {
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            Text("启动时静默检查，不自动下载，发现新版在版本号提示。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    private var lastCheckText: String? {
        guard let date = updater.lastCheckDate else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM月dd日 HH:mm"
        return "上次检查 \(f.string(from: date))"
    }

    // MARK: iCloud

    private var cloudSection: some View {
        Section("iCloud 同步") {
            statusRow

            if cloud.enabled {
                enabledContent
            } else {
                setupContent
            }

            if let actionError, !actionError.isEmpty {
                Label(actionError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.orange)
            }

            Text("数据端到端加密存入 iCloud，删除仅在本机生效。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
        }
    }

    /// iCloud 可用性与同步状态合并为一行：左侧账号/驱动器状态，右侧最近同步进度或时间。
    @ViewBuilder
    private var statusRow: some View {
        HStack(spacing: 8) {
            Image(systemName: cloud.isAvailable ? "checkmark.icloud.fill" : "xmark.icloud.fill")
                .foregroundStyle(cloud.isAvailable ? .green : .orange)
            Text(cloud.isAvailable ? "iCloud 云盘可用" : "未检测到 iCloud 云盘")
                .font(.system(size: 15))
                .lineLimit(1)

            if cloud.enabled {
                Spacer(minLength: 12)
                if cloud.syncing {
                    ProgressView().controlSize(.small)
                    Text("正在同步…")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(timeText)
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            } else {
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var enabledContent: some View {
        if let err = cloud.lastError, !err.isEmpty {
            Label(err, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
        }

        HStack {
            Button {
                Task {
                    busy = true
                    await store.syncNow()
                    busy = false
                }
            } label: {
                Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(cloud.syncing || busy)

            Spacer()

            Button(role: .destructive) {
                showDisableConfirm = true
            } label: {
                Text("关闭同步")
            }
        }

        // 密码错误 / 缺失时允许重新输入。
        if cloud.lastError != nil {
            passwordEntry(existingRemote: true)
        }
    }

    @ViewBuilder
    private var setupContent: some View {
        let hasRemote = cloud.remotePresent
        Text(hasRemote
             ? "iCloud 中已有同步数据，请输入同步密码。"
             : "设置同步密码，用于其他 Mac 解密。")
            .font(.system(size: 15))
            .foregroundStyle(.secondary)

        passwordEntry(existingRemote: hasRemote)

        if !hasRemote {
            SecureField("再次输入同步密码", text: $confirmPassword)
        }

        HStack {
            Button {
                Task { await enable() }
            } label: {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Text(hasRemote ? "输入密码并开启" : "设置密码并开启")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || password.isEmpty || (!hasRemote && confirmPassword != password))

            if !hasRemote && !confirmPassword.isEmpty && confirmPassword != password {
                Text("两次输入不一致")
                    .font(.system(size: 13))
                    .foregroundStyle(.red)
            }
            Spacer()
        }
    }

    private func passwordEntry(existingRemote: Bool) -> some View {
        SecureField(existingRemote ? "同步密码" : "设置同步密码", text: $password)
    }

    private func enable() async {
        busy = true
        actionError = nil
        do {
            try await store.enableCloud(password: password)
            password = ""
            confirmPassword = ""
        } catch {
            actionError = error.localizedDescription
        }
        busy = false
    }
}
