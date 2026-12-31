import Foundation
import AppKit
import CryptoKit

// MARK: - 模型

struct ReleaseInfo {
    let version: String
    let notes: String?
    let pageURL: URL?
    let assetURL: URL?
    let assetSize: Int64?
    let sha256: String?
}

enum KPLVersionRelation {
    case newer, same, older, unknown
}

/// 拆分 "v1.2.3 (8)" 这类版本字符串中的数字段。
func kplVersionNumbers(_ raw: String) -> [Int] {
    var out: [Int] = []
    var cur = ""
    for ch in raw.lowercased() {
        if ch.isASCII, ch.isNumber {
            cur.append(ch)
        } else if !cur.isEmpty {
            out.append(Int(cur) ?? 0)
            cur = ""
        }
    }
    if !cur.isEmpty { out.append(Int(cur) ?? 0) }
    return out
}

/// 按共享数字段比较；远端多出的构建号不视为更新，避免同版本反复提示。
func kplCompare(local: String, remote: String) -> KPLVersionRelation {
    let l = kplVersionNumbers(local)
    let r = kplVersionNumbers(remote)
    guard !l.isEmpty, !r.isEmpty else { return .unknown }
    for i in 0..<min(l.count, r.count) {
        if r[i] > l[i] { return .newer }
        if r[i] < l[i] { return .older }
    }
    return .same
}

// MARK: - 更新器

@MainActor
final class AppUpdater: ObservableObject {
    /// 更新面板（检查中 / 发现新版本 / 下载安装进度 / 结果提示）。
    @Published var presented = false
    @Published var checking = false
    @Published var release: ReleaseInfo?
    /// 检查结束但无需更新时的面板文案（已是最新 / 检查失败 / 无 Release）。
    @Published var infoMessage: String?
    @Published var infoIsError = false

    @Published var busy = false
    @Published var statusText = ""
    /// nil 表示无法确定总大小，用不确定进度条。
    @Published var progress: Double?
    @Published var installError: String?
    /// 最近一次成功获取发布信息的时间（手动/静默均记录）。
    @Published var lastCheckDate: Date?

    /// UserDefaults 键：自动检查开关、上次成功检查时间。
    static let autoCheckKey = "autoCheckUpdates"
    static let lastCheckKey = "lastUpdateCheck"
    /// 静默检查最小间隔，避免频繁请求 GitHub。
    private let silentCheckInterval: TimeInterval = 3600

    private let repo: String

    init() {
        if let r = Bundle.main.object(forInfoDictionaryKey: "GHUpdateRepo") as? String,
           !r.trimmingCharacters(in: .whitespaces).isEmpty {
            repo = r
        } else {
            repo = "iwinkers/kaipiao-ledger"
        }
        _lastCheckDate = Published(initialValue:
            UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date)
        // 默认开启自动检查。
        if UserDefaults.standard.object(forKey: Self.autoCheckKey) == nil {
            UserDefaults.standard.set(true, forKey: Self.autoCheckKey)
        }
    }

    var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
    }

    /// 已发现可更新版本（用于版本号徽标与设置页提示）。
    var hasUpdate: Bool { release != nil }

    // MARK: 检查

    /// 用户手动点版本号/设置按钮：弹出更新面板并显示完整过程与结果。
    func checkForUpdates() {
        presented = true
        release = nil
        installError = nil
        infoMessage = nil
        Task { await runCheck(silent: false) }
    }

    /// 启动后静默检查：默认开启、不弹面板、失败不打扰，间隔内不重复请求。
    func silentCheckIfEnabled() {
        guard UserDefaults.standard.bool(forKey: Self.autoCheckKey) else { return }
        guard !checking, !busy, !presented else { return }
        if let last = lastCheckDate, Date().timeIntervalSince(last) < silentCheckInterval { return }
        Task { await runCheck(silent: true) }
    }

    func cancelCheck() {
        presented = false
        checking = false
    }

    private func runCheck(silent: Bool) async {
        checking = true
        defer { checking = false }
        do {
            let info = try await fetchLatest()
            markCheckSucceeded()
            if kplCompare(local: currentVersion, remote: info.version) == .newer {
                release = info
                if !silent { infoMessage = nil }
            } else {
                release = nil
                if !silent {
                    infoIsError = false
                    infoMessage = "已是最新版本（\(currentVersion)）。"
                }
            }
        } catch let error as UpdateError {
            release = nil
            if !silent {
                infoIsError = true
                infoMessage = error.errorDescription
            }
        } catch {
            release = nil
            if !silent {
                infoIsError = true
                infoMessage = "检查更新失败：\(error.localizedDescription)"
            }
        }
    }

    private func markCheckSucceeded() {
        let now = Date()
        lastCheckDate = now
        UserDefaults.standard.set(now, forKey: Self.lastCheckKey)
    }

    private enum UpdateError: LocalizedError {
        case noRelease
        case badResponse(Int)
        case decode
        case noAsset
        case download(String)
        case incomplete(Int64, Int64)
        case hashMismatch
        case unpack(String)
        case appNotFound
        case wrongBundle(String)
        case wrongVersion(String, String)
        case signatureFailed(String)
        case notWritable(String)

        var errorDescription: String? {
            switch self {
            case .noRelease: return "GitHub 上还没有发布版本。"
            case .badResponse(let code): return "GitHub 返回异常（HTTP \(code)），可能是网络或访问受限。"
            case .decode: return "更新信息解析失败。"
            case .noAsset: return "该版本没有可下载的安装包。"
            case .download(let m): return "下载失败：\(m)"
            case .incomplete(let got, let total):
                return "安装包下载不完整（\(got / 1024) KB / \(total / 1024) KB）。"
            case .hashMismatch: return "安装包校验值不一致，已中止安装。"
            case .unpack(let m): return "解包失败：\(m)"
            case .appNotFound: return "压缩包里没有找到应用。"
            case .wrongBundle(let id): return "包内应用标识不匹配（\(id)），已中止。"
            case .wrongVersion(let got, let want): return "包内版本 \(got) 与发布版本 \(want) 不一致。"
            case .signatureFailed(let m): return "应用签名校验失败：\(m)"
            case .notWritable(let p):
                return "没有权限替换 \(p)。请在 Finder 中把新版手动拖入「应用程序」，或修正该 App 的访问权限后重试。"
            }
        }
    }

    /// 先查 GitHub API；限流（403/429）或 API 不可用时，降级到 releases.atom 网页解析兜底。
    private func fetchLatest() async throws -> ReleaseInfo {
        do {
            return try await fetchViaAPI()
        } catch let error as UpdateError {
            if let fallback = await fetchViaAtom() { return fallback }
            throw error
        } catch {
            if let fallback = await fetchViaAtom() { return fallback }
            throw UpdateError.badResponse(-1)
        }
    }

    private func fetchViaAPI() async throws -> ReleaseInfo {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            throw UpdateError.badResponse(-1)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("KaipiaoLedger/\(currentVersion) (macOS)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw UpdateError.badResponse(-1) }
        if http.statusCode == 404 { throw UpdateError.noRelease }
        guard http.statusCode == 200 else { throw UpdateError.badResponse(http.statusCode) }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw UpdateError.decode
        }
        if (json["draft"] as? Bool) == true || (json["prerelease"] as? Bool) == true {
            throw UpdateError.noRelease
        }

        let tag = (json["tag_name"] as? String) ?? ""
        let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        guard !version.isEmpty else { throw UpdateError.decode }

        let pageURL = URL(string: (json["html_url"] as? String) ?? "https://github.com/\(repo)/releases")
        let notes = (json["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        var assetURL: URL?
        var assetSize: Int64?
        var sha: String?
        if let assets = json["assets"] as? [[String: Any]] {
            let picked = pickAsset(assets)
            if let picked {
                assetURL = URL(string: picked.url)
                assetSize = picked.size
                if let d = picked.digest, d.hasPrefix("sha256:") {
                    sha = String(d.dropFirst("sha256:".count))
                }
            }
        }

        return ReleaseInfo(version: version, notes: notes, pageURL: pageURL,
                          assetURL: assetURL, assetSize: assetSize, sha256: sha)
    }

    // MARK: - 网页兜底（releases.atom）

    /// API 限流（403/429）或不可用时，改抓 GitHub releases.atom（RSS，不占用匿名 API 限额）解析最新版本。
    private func fetchViaAtom() async -> ReleaseInfo? {
        guard let atomURL = URL(string: "https://github.com/\(repo)/releases.atom"),
              let xml = await fetchText(atomURL.absoluteString) else { return nil }

        let entries = allMatches(##"<entry>([\s\S]*?)</entry>"##, in: xml)
        var picked: (entry: String, tag: String, version: String)?
        for entry in entries {
            guard let tag = firstMatch(##"releases/tag/([^"#]+)"##, in: entry),
                  !kplVersionNumbers(tag).isEmpty else { continue }
            let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            guard !version.isEmpty else { continue }
            picked = (entry, tag, version)
            break
        }
        guard let picked else { return nil }
        let entry = picked.entry, tag = picked.tag, version = picked.version

        var assetURL: URL?
        if let assetsURL = URL(string: "https://github.com/\(repo)/releases/expanded_assets/\(tag)"),
           let html = await fetchText(assetsURL.absoluteString) {
            let links = allMatches(##"href="(/[^"]*/releases/download/[^"]+)"##, in: html)
            let pairs = links.map { link -> (name: String, url: String) in
                let name = String(link.split(separator: "/").last ?? "")
                return (name, "https://github.com" + link)
            }
            if let chosen = pickAtomAsset(pairs) { assetURL = URL(string: chosen) }
        }

        var notes: String?
        if let raw = firstMatch(#"<content type="html"[^>]*>([\s\S]*?)</content>"#, in: entry) {
            let text = plainText(fromHTML: raw)
            if !text.isEmpty { notes = String(text.prefix(1500)) }
        }

        let pageURL = URL(string: "https://github.com/\(repo)/releases/tag/\(tag)")
        return ReleaseInfo(version: version, notes: notes, pageURL: pageURL,
                           assetURL: assetURL, assetSize: nil, sha256: nil)
    }

    /// dmg > pkg > zip；排除校验文件、文本、截图与其他平台产物。
    private func pickAtomAsset(_ pairs: [(name: String, url: String)]) -> String? {
        let banned = ["dsym", ".sha256", ".txt", ".sig", ".json", ".png", ".jpg",
                      ".apk", ".exe", ".msi"]
        var best: (Int, String)?
        for (name, url) in pairs {
            let n = name.lowercased()
            if banned.contains(where: { n.contains($0) }) { continue }
            let score: Int
            if n.hasSuffix(".dmg") { score = 100 }
            else if n.hasSuffix(".pkg") { score = 90 }
            else if n.hasSuffix(".zip") { score = 60 }
            else { continue }
            if best == nil || score > best!.0 { best = (score, url) }
        }
        return best?.1
    }

    /// 公共镜像：直连 github.com 不通时（国内常见），把原地址整段拼在镜像前缀后面。
    private static let webMirrorPrefixes = ["https://gh-proxy.com/", "https://ghproxy.net/"]

    /// 先直连、再逐个镜像，取第一份 200 的文本。
    private func fetchText(_ urlString: String) async -> String? {
        var candidates = [urlString]
        candidates.append(contentsOf: Self.webMirrorPrefixes.map { $0 + urlString })
        for candidate in candidates {
            guard let u = URL(string: candidate) else { continue }
            var req = URLRequest(url: u)
            req.timeoutInterval = 20
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let text = String(data: data, encoding: .utf8), !text.isEmpty else { continue }
            return text
        }
        return nil
    }

    private func plainText(fromHTML raw: String) -> String {
        var s = raw
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\*\\*|__|`", with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private func allMatches(_ pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            m.numberOfRanges > 1 ? ns.substring(with: m.range(at: 1)) : ns.substring(with: m.range)
        }
    }

    /// dmg > pkg > zip；排除校验文件、文本、截图与其他平台产物。
    private func pickAsset(_ assets: [[String: Any]]) -> (url: String, size: Int64?, digest: String?)? {
        let banned = ["dsym", ".sha256", ".txt", ".sig", ".json", ".png", ".jpg",
                      ".ipa", ".apk", ".exe", ".msi", "windows", "android"]
        var best: (score: Int, url: String, size: Int64?, digest: String?)?
        for a in assets {
            guard let name = (a["name"] as? String)?.lowercased(),
                  let url = a["browser_download_url"] as? String else { continue }
            if banned.contains(where: { name.contains($0) }) { continue }
            let score: Int
            if name.hasSuffix(".dmg") { score = 100 }
            else if name.hasSuffix(".pkg") { score = 90 }
            else if name.hasSuffix(".zip") { score = 60 }
            else { continue }
            let size = (a["size"] as? NSNumber)?.int64Value
            let digest = a["digest"] as? String
            if best == nil || score > best!.score {
                best = (score, url, size, digest)
            }
        }
        guard let best else { return nil }
        return (best.url, best.size, best.digest)
    }

    // MARK: 下载 → 校验 → 替换

    func install() async {
        guard let info = release else { return }
        guard let url = info.assetURL else {
            installError = UpdateError.noAsset.errorDescription
            return
        }

        busy = true
        installError = nil
        progress = 0
        statusText = "正在下载 \(info.version)…"

        let fm = FileManager.default
        let work = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KaipiaoLedger/selfupdate", isDirectory: true)

        do {
            try? fm.removeItem(at: work)
            try fm.createDirectory(at: work, withIntermediateDirectories: true)

            let archive = work.appendingPathComponent("payload.zip")
            try await download(url: url, to: archive, total: info.assetSize)

            if let expected = info.sha256?.lowercased(), !expected.isEmpty {
                statusText = "正在校验安装包…"
                let got = sha256(of: archive)
                guard got == expected else { throw UpdateError.hashMismatch }
            }

            statusText = "正在解包…"
            let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
            try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
            let unzip = await Process.run("/usr/bin/ditto", ["-x", "-k", archive.path, unpacked.path])
            guard unzip.code == 0 else {
                throw UpdateError.unpack(String(unzip.output.suffix(200)))
            }

            guard let app = findApp(in: unpacked) else { throw UpdateError.appNotFound }

            let bundleId = readInfo(app, key: "CFBundleIdentifier") ?? ""
            guard bundleId == Bundle.main.bundleIdentifier else {
                throw UpdateError.wrongBundle(bundleId)
            }
            let newVersion = readInfo(app, key: "CFBundleShortVersionString") ?? ""
            guard kplCompare(local: currentVersion, remote: newVersion) != .older else {
                throw UpdateError.wrongVersion(newVersion, info.version)
            }

            statusText = "正在校验签名…"
            let codesign = await Process.run("/usr/bin/codesign",
                                             ["--verify", "--deep", "--strict", app.path])
            guard codesign.code == 0 else {
                throw UpdateError.signatureFailed(String(codesign.output.suffix(200)))
            }

            statusText = "正在安装并重启…"
            try launchReplaceScript(newApp: app)
            // 先收起更新面板，避免弹出的 sheet 拖住窗口/进程的优雅退出；
            // 脚本会在短暂等待后主动结束本实例（含 kill -9 兜底），再替换并重新打开新版。
            presented = false
            try? await Task.sleep(nanoseconds: 500_000_000)
            NSApp.terminate(nil)
        } catch let error as UpdateError {
            busy = false
            progress = nil
            installError = error.errorDescription
        } catch {
            busy = false
            progress = nil
            installError = error.localizedDescription
        }
    }

    private func download(url: URL, to dest: URL, total: Int64?) async throws {
        let candidates = mirrorCandidates(for: url)
        var last = "下载失败"
        for (idx, candidate) in candidates.enumerated() {
            try? FileManager.default.removeItem(at: dest)
            let isLast = idx == candidates.count - 1
            let ok = await runCurl(candidate, to: dest, total: total, enforceSpeed: !isLast)
            let size = fileSize(dest)
            if ok {
                if let total, total > 0, size + 1024 < total {
                    last = UpdateError.incomplete(size, total).errorDescription ?? "下载不完整"
                    continue
                }
                progress = 1
                return
            }
            if let total, total > 0, size + 1024 < total {
                last = UpdateError.incomplete(size, total).errorDescription ?? "下载不完整"
            } else {
                last = "连接中断（\(candidate.host ?? "未知源")）"
            }
        }
        throw UpdateError.download(last)
    }

    /// 国内直连 GitHub 附件常断流，按「镜像 → 直连」尝试。
    private func mirrorCandidates(for url: URL) -> [URL] {
        let raw = url.absoluteString
        guard raw.contains("github.com/"), raw.contains("/releases/download/") else { return [url] }
        let prefixes = ["https://gh-proxy.com/", "https://ghproxy.net/"]
        var list = prefixes.compactMap { URL(string: $0 + raw) }
        list.append(url)
        return list
    }

    private func runCurl(_ url: URL, to dest: URL, total: Int64?, enforceSpeed: Bool) async -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        var args = [
            "-L", "--fail", "--show-error", "--silent",
            "--connect-timeout", "20",
            "--max-time", "1800",
            "-A", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15",
            "-o", dest.path, url.absoluteString
        ]
        if enforceSpeed {
            // 30 秒内平均速度低于 1 KB/s 就中止，换下一个源。
            args += ["--speed-time", "30", "--speed-limit", "1024"]
        }
        p.arguments = args

        do { try p.run() } catch { return false }

        // 轮询已写入字节数刷新进度。
        while p.isRunning {
            if let total, total > 0 {
                let size = Double(fileSize(dest))
                await MainActor.run { self.progress = min(0.999, size / Double(total)) }
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        let code = p.terminationStatus
        return code == 0
    }

    /// 生成脱离当前进程的替换脚本：等待主进程退出（超时主动结束，含 kill -9 兜底）→ 暂存新版
    /// → 备份旧版 → 上位 → 去隔离 → 重启。脚本自身把输出追加到 replace.log，便于事后定位卡点。
    private func launchReplaceScript(newApp: URL) throws {
        let fm = FileManager.default
        let target = Bundle.main.bundlePath

        guard fm.isWritableFile(atPath: target),
              fm.isWritableFile(atPath: (target as NSString).deletingLastPathComponent) else {
            throw UpdateError.notWritable(target)
        }

        let work = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KaipiaoLedger/selfupdate", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let script = work.appendingPathComponent("replace.sh")
        let log = work.appendingPathComponent("replace.log")
        let pid = ProcessInfo.processInfo.processIdentifier

        let body = """
        #!/bin/sh
        exec >> \(Self.shellQuote(log.path)) 2>&1
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] replace start, PID=\(pid)"
        trap '' HUP
        PID=\(pid)
        NEW=\(Self.shellQuote(newApp.path))
        TARGET=\(Self.shellQuote(target))
        STAGED="$TARGET.new"
        BAK="$TARGET.bak"

        # 给主进程短暂优雅退出时间；仍存活则主动结束，避免在运行中的 bundle 上替换。
        sleep 1.5
        if kill -0 "$PID" 2>/dev/null; then
          kill "$PID" 2>/dev/null
          for i in $(seq 1 20); do
            kill -0 "$PID" 2>/dev/null || break
            sleep 0.25
          done
          kill -9 "$PID" 2>/dev/null
        fi

        rm -rf "$STAGED" "$BAK"
        if ! /usr/bin/ditto "$NEW" "$STAGED"; then
          echo "[$(date '+%H:%M:%S')] stage failed"
          exit 21
        fi
        if [ ! -d "$STAGED/Contents" ]; then
          echo "[$(date '+%H:%M:%S')] staged bundle invalid"
          rm -rf "$STAGED"
          exit 21
        fi

        if [ -d "$TARGET" ]; then
          rm -rf "$BAK"
          if ! /bin/mv "$TARGET" "$BAK"; then
            echo "[$(date '+%H:%M:%S')] backup move failed"
            rm -rf "$STAGED"
            exit 22
          fi
        fi

        if ! /bin/mv "$STAGED" "$TARGET"; then
          echo "[$(date '+%H:%M:%S')] replace move failed, restoring"
          [ -d "$BAK" ] && /bin/mv "$BAK" "$TARGET"
          exit 23
        fi

        /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null
        rm -rf "$BAK"
        echo "[$(date '+%H:%M:%S')] relaunching"
        /usr/bin/open "$TARGET"
        echo "[$(date '+%H:%M:%S')] done"
        exit 0
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        // 直接以 /bin/sh 运行脚本；脚本自行重定向日志。不 waitUntilExit，
        // 本进程退出后由 launchd 收养脚本继续完成替换与重启。
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = [script.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
    }

    func openReleasePage() {
        if let url = release?.pageURL {
            NSWorkspace.shared.open(url)
        } else if let url = URL(string: "https://github.com/\(repo)/releases") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: 工具

    private func fileSize(_ url: URL) -> Int64 {
        let v = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(v?.fileSize ?? 0)
    }

    private func sha256(of url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func readInfo(_ app: URL, key: String) -> String? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil))
                as? [String: Any] else { return nil }
        return dict[key] as? String
    }

    private func findApp(in dir: URL) -> URL? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir,
                                                      includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles]) else { return nil }
        if let direct = items.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return direct
        }
        for item in items {
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isDir,
                  let nested = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil),
                  let app = nested.first(where: { $0.pathExtension.lowercased() == "app" }) else { continue }
            return app
        }
        return nil
    }

    private static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// 简单命令执行结果。
private struct ProcessResult {
    let code: Int32
    let output: String
}

private extension Process {
    static func run(_ launchPath: String, _ arguments: [String]) async -> ProcessResult {
        await withCheckedContinuation { continuation in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: launchPath)
            p.arguments = arguments
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.terminationHandler = { proc in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let out = String(data: data, encoding: .utf8) ?? ""
                continuation.resume(returning: ProcessResult(code: proc.terminationStatus, output: out))
            }
            do { try p.run() } catch {
                continuation.resume(returning: ProcessResult(code: -1, output: error.localizedDescription))
            }
        }
    }
}
