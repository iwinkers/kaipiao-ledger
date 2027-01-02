import Foundation
import SwiftUI
import AppKit
import CryptoKit

@MainActor
final class DataStore: ObservableObject {
    @Published var companies: [Company] = []
    @Published var isLocked = true
    @Published var loadError: String?
    @Published var toast: String?
    @Published var showSettings = false
    /// 复制使用频率（按设备分桶），随加密库与 iCloud 同步。
    @Published var usage: UsageTable = [:]
    /// 需跨设备同步的零散录入项（收入成本、交易配对、税费计算器），键为 AppStorage 键名，值为原始字符串。
    /// 不参与发布：视图值都由各自 @AppStorage/@State 驱动，录入 misc 不应触发全界面重算。
    var misc: [String: String] = [:]
    /// 与 misc 各键对应的最后写入时间（epoch 秒），LWW 合并用；未带时间戳的旧数据记 0。
    var miscTimes: [String: Double] = [:]
    /// 云端 misc 合并变更的版本号：仅在 syncFromCloud 从远端合并到新值时递增，驱动驻留页面重载 @State。
    @Published var miscVersion = 0

    /// 参与 iCloud 同步的录入键；偏好类设置（侧边栏不透明度 / 自动检查更新 / 解锁宽限期）不跨设备。
    static let syncedMiscKeys: Set<String> = [
        "transProductionCost", "transProcessRows", "transSalesRows",
        "fabricGroupsJSON",
        "taxCalcOutputVAT", "taxCalcInputVAT", "taxCalcSales", "taxCalcRetained",
        "stampInputCurrent", "stampInputPrevious", "stampSalesCurrent", "stampSalesPrevious",
        "eitProfit"
    ]

    let cloud = CloudSync()

    private let key: SymmetricKey
    private let vaultURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var toastTask: Task<Void, Never>?
    private var cloudPushTask: Task<Void, Never>?
    /// 录入/统计变更的防抖落盘任务，避免每敲一个字都全量加密写盘。
    private var persistTask: Task<Void, Never>?
    /// 内置种子解码缓存（发布包无 seed.json 时为空兜底，不缓存）。
    private var cachedSeed: LedgerPayload?

    /// 本机删除时间墓碑：仅防止旧云端快照把刚删条目合并回来，不向其他设备传播删除。
    private var localDeletions: [UUID: Date] = [:]
    private let deletionsKey = "localDeletions.v1"
    /// 本机在使用统计表中的稳定设备标识。
    private let deviceIDKey = "usageDeviceID.v1"

    private var deviceID: String {
        if let saved = UserDefaults.standard.string(forKey: deviceIDKey), !saved.isEmpty {
            return saved
        }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: deviceIDKey)
        return id
    }

    init() {
        self.key = Vault.loadOrCreateKey()

        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("KaipiaoLedger", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        self.vaultURL = dir.appendingPathComponent("vault.dat")

        encoder.outputFormatting = [.prettyPrinted]
        loadDeletions()
    }

    // MARK: - 解锁 / 锁定

    func unlock() {
        loadError = nil
        do {
            if FileManager.default.fileExists(atPath: vaultURL.path) {
                let blob = try Data(contentsOf: vaultURL)
                let plaintext = try Vault.decrypt(blob, using: key)
                let payload = try decoder.decode(LedgerPayload.self, from: plaintext)
                self.companies = normalized(payload.companies)
                self.usage = payload.usage ?? [:]
                applyMisc(payload.misc ?? [:], remoteTimes: payload.miscTimes ?? [:])
                applySeedDefaults()
            } else {
                // 首次启动：载入打包在 App 内的 seed.json，随即加密落盘。
                let seed = try loadBundledSeed()
                self.companies = normalized(seed.companies)
                self.usage = seed.usage ?? [:]
                applyMisc(seed.misc ?? [:], remoteTimes: seed.miscTimes ?? [:])
                persist()
            }
            isLocked = false
            if cloud.enabled {
                Task { await safeCloudSync() }
            }
        } catch {
            self.loadError = "数据读取或解密失败：\(error.localizedDescription)"
        }
    }

    func lock() {
        cloudPushTask?.cancel()
        persistTask?.cancel()
        persist()
        companies = []
        isLocked = true
    }

    /// 为旧数据补齐创建/修改时间，保证 iCloud 合并可比。
    private func normalized(_ input: [Company]) -> [Company] {
        let needsTimestamp = input.contains { $0.createdAt == nil || $0.updatedAt == nil }
        let now = Date()
        var result = input
        for i in result.indices {
            if result[i].createdAt == nil { result[i].createdAt = now }
            if result[i].updatedAt == nil { result[i].updatedAt = now }
        }
        if needsTimestamp {
            // 时间戳补齐后异步落盘一次（unlock 流程随后也会按需 persist）。
            Task { @MainActor in persist() }
        }
        return result.sorted(by: Self.sortOrder)
    }

    private static let sortOrder: (Company, Company) -> Bool = {
        if $0.order != $1.order { return $0.order < $1.order }
        return $0.name < $1.name
    }

    // MARK: - 持久化

    @discardableResult
    func persist() -> Bool {
        do {
            let payload = LedgerPayload(
                schemaVersion: 1,
                source: "local",
                companyCount: companies.count,
                companies: companies,
                usage: usage,
                misc: misc,
                miscTimes: miscTimes
            )
            let data = try encoder.encode(payload)
            let blob = try Vault.encrypt(data, using: key)
            try blob.write(to: vaultURL, options: [.atomic])
            return true
        } catch {
            self.loadError = "保存失败：\(error.localizedDescription)"
            return false
        }
    }

    // MARK: - 防抖落盘

    /// 录入类变更先防抖，1.5 秒内无新改动再整体加密写盘。
    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }

    /// 取消防抖并立即落盘：锁定、进入后台、退出前兜底调用。
    func flushPersist() {
        persistTask?.cancel()
        persist()
    }

    // MARK: - 增删改

    func company(id: UUID) -> Company? {
        companies.first { $0.id == id }
    }

    func upsert(_ company: Company) {
        let now = Date()
        if let index = companies.firstIndex(where: { $0.id == company.id }) {
            var updated = company
            updated.createdAt = companies[index].createdAt ?? now
            updated.updatedAt = now
            companies[index] = updated
        } else {
            var newCompany = company
            if newCompany.createdAt == nil { newCompany.createdAt = now }
            newCompany.updatedAt = now
            let maxOrder = companies.map(\.order).max() ?? 0
            newCompany.order = maxOrder + 1
            companies.append(newCompany)
        }
        // 同 id 被重新编辑保存（极端情况下撤销删除标记）。
        localDeletions.removeValue(forKey: company.id)
        saveDeletions()

        companies.sort(by: Self.sortOrder)
        persist()
        scheduleCloudPush()
    }

    func delete(id: UUID) {
        localDeletions[id] = Date()
        saveDeletions()
        companies.removeAll { $0.id == id }
        persist()
        scheduleCloudPush()
    }

    // MARK: - 搜索

    func search(_ query: String) -> [Company] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return companies }

        return companies.filter { company in
            var parts: [String] = [
                company.name,
                company.aliases.joined(separator: " "),
                company.taxNumber,
                company.taxPassword,
                company.personalTaxPassword,
                company.contacts.map { "\($0.name) \($0.phone)" }.joined(separator: " "),
                company.items.map { "\($0.label) \($0.value)" }.joined(separator: " ")
            ]
            for row in company.rawRows {
                parts.append(row.joined(separator: " "))
            }
            return parts.joined(separator: "\n").lowercased().contains(keyword)
        }
    }

    // MARK: - 使用频率

    /// 一次有效复制记为一次使用；只写本机设备桶，不改动公司条目的修订时间，
    /// 因此高频查看/复制不会在 iCloud 整条目合并中覆盖其他字段的编辑。
    func recordCopy(_ companyID: UUID) {
        let key = companyID.uuidString
        var devices = usage[key] ?? [:]
        var mine = devices[deviceID] ?? DeviceUsage(count: 0, lastUsedAt: nil)
        mine.count += 1
        mine.lastUsedAt = Date()
        devices[deviceID] = mine
        usage[key] = devices

        schedulePersist()
        scheduleCloudPush()
    }

    /// 列表展示排序：使用次数降序 → 最近使用降序 → 原始序号 → 名称。
    /// 无使用记录时退化为原始序号顺序，避免初次启用时列表乱跳。
    func frequencyOrdered(_ input: [Company]) -> [Company] {
        // 预计算每家公司的次数与最近时间，排序闭包内直接查表，避免 O(n²) 重复遍历设备桶。
        var info: [UUID: (count: Int, last: Date?)] = [:]
        info.reserveCapacity(input.count)
        for company in input {
            let devices = usage[company.id.uuidString] ?? [:]
            let count = devices.values.reduce(0) { $0 + $1.count }
            let last = devices.values.compactMap(\.lastUsedAt).max()
            info[company.id] = (count, last)
        }
        return input.sorted { a, b in
            let ca = info[a.id]?.count ?? 0
            let cb = info[b.id]?.count ?? 0
            if ca != cb { return ca > cb }

            let la = info[a.id]?.last ?? .distantPast
            let lb = info[b.id]?.last ?? .distantPast
            if la != lb { return la > lb }

            if a.order != b.order { return a.order < b.order }
            return a.name < b.name
        }
    }

    /// 合并两台设备的使用统计：按「公司 → 设备」分桶，同一设备计数取单调最大值、
    /// 时间取最新；不同设备各自保留后在读取时求和，避免整表 LWW 丢次数或重复累加。
    func mergeUsage(local: UsageTable, remote: UsageTable) -> UsageTable {
        var result = local
        for (companyKey, remoteDevices) in remote {
            var devices = result[companyKey] ?? [:]
            for (deviceKey, remoteUsage) in remoteDevices {
                if let current = devices[deviceKey] {
                    devices[deviceKey] = DeviceUsage(
                        count: max(current.count, remoteUsage.count),
                        lastUsedAt: maxDate(current.lastUsedAt, remoteUsage.lastUsedAt)
                    )
                } else {
                    devices[deviceKey] = remoteUsage
                }
            }
            result[companyKey] = devices
        }
        return result
    }

    // MARK: - 同步录入项（misc）

    /// 解锁时把云端快照中的录入项回填到本机：本机已有值则保留本机，缺失项采用云端值。
    private func applyMisc(_ remote: [String: String], remoteTimes: [String: Double]) {
        for key in Self.syncedMiscKeys {
            if let local = UserDefaults.standard.string(forKey: key) {
                misc[key] = local
                // 本机旧数据未带时间戳，记 0，交由后续 sync 按时间戳合并。
                if miscTimes[key] == nil { miscTimes[key] = 0 }
            } else if let remoteValue = remote[key] {
                UserDefaults.standard.set(remoteValue, forKey: key)
                misc[key] = remoteValue
                miscTimes[key] = remoteTimes[key] ?? 0
            }
        }
    }

    /// 写入一个需同步的录入项：更新内存与 UserDefaults，打上当前时间戳，落盘并防抖推送云端。
    func setMisc(_ key: String, value: String) {
        guard Self.syncedMiscKeys.contains(key) else { return }
        misc[key] = value
        miscTimes[key] = Date().timeIntervalSince1970
        UserDefaults.standard.set(value, forKey: key)
        schedulePersist()
        scheduleCloudPush()
    }

    /// 合并两端录入项：按最后写入时间（LWW）新者胜；清空也是一次写入，带最新时间戳即可覆盖旧值。
    /// 时间戳缺失（旧数据记 0）或两端相等时兜底采用云端值，保证存量清空能跨设备对齐。
    private func mergeMisc(
        local: [String: String], localTimes: [String: Double],
        remote: [String: String], remoteTimes: [String: Double]
    ) -> (misc: [String: String], times: [String: Double]) {
        var result = local
        var resultTimes = localTimes
        for key in Self.syncedMiscKeys {
            let lt = localTimes[key] ?? 0
            let rt = remoteTimes[key] ?? 0
            if rt > lt {
                if let remoteValue = remote[key] {
                    result[key] = remoteValue
                    resultTimes[key] = rt
                }
            } else if lt > rt {
                // 保留本机值与时间戳。
            } else if let remoteValue = remote[key] {
                // 时间戳相等（含两端都是 0 的旧数据）：兜底采用云端值，使清空/首次对齐能传播；云端无键则保留本机。
                result[key] = remoteValue
                resultTimes[key] = rt
            }
        }
        return (result, resultTimes)
    }

    private func maxDate(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case (let x?, let y?): return max(x, y)
        case (let x?, nil): return x
        case (nil, let y?): return y
        default: return nil
        }
    }

    // MARK: - 复制提示

    func copy(_ text: String, hint: String = "已复制", companyID: UUID? = nil) {
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        if let companyID { recordCopy(companyID) }

        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) {
            toast = hint
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            await MainActor.run {
                withAnimation(.easeIn(duration: 0.25)) {
                    if self?.toast == hint { self?.toast = nil }
                }
            }
        }
    }

    // MARK: - iCloud 同步

    /// 开启同步：保存密码；若云端已有数据先合并，再推送本机快照。
    func enableCloud(password: String) async throws {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CloudSyncError.noPassword }
        guard cloud.isAvailable else { throw CloudSyncError.unavailable }

        cloud.enabled = true
        cloud.savePassword(trimmed)
        try await syncFromCloud(password: trimmed)
    }

    func disableCloud() {
        cloudPushTask?.cancel()
        cloud.enabled = false
        cloud.syncing = false
    }

    /// 手动立即同步（使用钥匙串中保存的密码）。
    func syncNow() async {
        await safeCloudSync()
    }

    private func safeCloudSync(password: String? = nil) async {
        do {
            try await syncFromCloud(password: password)
        } catch {
            // 错误已写入 cloud.lastError，设置面板可见；这里不打断主界面。
        }
    }

    /// 拉取云端 → 按条目合并 → 落盘 → 推送最新全量密文。
    func syncFromCloud(password explicitPassword: String? = nil) async throws {
        guard cloud.enabled else { return }
        guard !cloud.syncing else { return }
        guard cloud.isAvailable else {
            cloud.lastError = CloudSyncError.unavailable.errorDescription
            throw CloudSyncError.unavailable
        }
        guard let password = explicitPassword ?? cloud.savedPassword else {
            let error = CloudSyncError.noPassword
            cloud.lastError = error.errorDescription
            throw error
        }

        cloud.syncing = true
        cloud.lastError = nil
        defer { cloud.syncing = false }

        do {
            cloud.refreshRemotePresence()
            var didMerge = false

            // 主线程先取不可变快照，后台只碰值类型，不访问隔离状态。
            let localCompanies = companies
            let localUsage = usage
            let localMisc = misc
            let localMiscTimes = miscTimes
            let remoteURL = cloud.fileURL
            let folderURL = cloud.folderURL

            // 后台读取远端密文并解密（PBKDF2 20 万次 + 文件 IO，避免卡主线程）。
            var remotePlain: Data?
            if let url = remoteURL, FileManager.default.fileExists(atPath: url.path) {
                remotePlain = try await Task.detached {
                    let blob = try Data(contentsOf: url)
                    return try CloudCipher.open(blob, password: password)
                }.value
            }

            if let plain = remotePlain {
                // 解码与合并是纯内存计算，数据量小，留在主线程。
                let remotePayload = try decoder.decode(LedgerPayload.self, from: plain)

                let merged = merge(local: localCompanies, remote: remotePayload.companies)
                if merged != companies {
                    companies = merged
                    didMerge = true
                }

                let mergedUsage = mergeUsage(local: localUsage, remote: remotePayload.usage ?? [:])
                if mergedUsage != usage {
                    usage = mergedUsage
                    didMerge = true
                }

                let mergedMisc = mergeMisc(
                    local: localMisc, localTimes: localMiscTimes,
                    remote: remotePayload.misc ?? [:], remoteTimes: remotePayload.miscTimes ?? [:]
                )
                if mergedMisc.misc != misc || mergedMisc.times != miscTimes {
                    misc = mergedMisc.misc
                    miscTimes = mergedMisc.times
                    for (key, value) in mergedMisc.misc where Self.syncedMiscKeys.contains(key) {
                        UserDefaults.standard.set(value, forKey: key)
                    }
                    didMerge = true
                    miscVersion += 1
                }
            }

            if didMerge { persist() }

            // 后台编码、加密并写回云端（PBKDF2 + 文件 IO，不卡主线程）。
            let snapshot = SyncSnapshot(companies: companies, usage: usage, misc: misc, miscTimes: miscTimes)
            try await Task.detached {
                let payload = LedgerPayload(
                    schemaVersion: 1,
                    source: "icloud",
                    companyCount: snapshot.companies.count,
                    companies: snapshot.companies,
                    usage: snapshot.usage,
                    misc: snapshot.misc,
                    miscTimes: snapshot.miscTimes
                )
                let data = try JSONEncoder().encode(payload)
                let blob = try CloudCipher.seal(data, password: password)
                guard let dir = folderURL, let url = remoteURL else { throw CloudSyncError.unavailable }
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try blob.write(to: url, options: [.atomic])
            }.value

            cloud.lastSync = Date()
            cloud.lastError = nil
        } catch {
            cloud.lastError = error.localizedDescription
            throw error
        }
    }

    /// 传到后台同步任务的不可变快照。
    private struct SyncSnapshot {
        let companies: [Company]
        let usage: UsageTable
        let misc: [String: String]
        let miscTimes: [String: Double]
    }

    /// 按稳定 UUID 合并：修订时间新者胜，远端新增取并集；本机删除墓碑内且远端未更新的不复活。
    func merge(local: [Company], remote: [Company]) -> [Company] {
        var byID: [UUID: Company] = [:]
        for company in local {
            if let current = byID[company.id], current.revisionDate >= company.revisionDate {
                continue
            }
            byID[company.id] = company
        }

        for incoming in remote {
            if let deletedAt = localDeletions[incoming.id] {
                if incoming.revisionDate > deletedAt {
                    // 其他设备在本机删除之后又编辑了该条目，视为新版本重新接受。
                    localDeletions.removeValue(forKey: incoming.id)
                    byID[incoming.id] = incoming
                }
                continue
            }

            if let current = byID[incoming.id] {
                if incoming.revisionDate > current.revisionDate {
                    byID[incoming.id] = incoming
                }
            } else {
                byID[incoming.id] = incoming
            }
        }

        saveDeletions()
        return Array(byID.values).sorted(by: Self.sortOrder)
    }

    /// 本地变更后防抖推送（先拉取合并，避免覆盖其他设备的新增）。
    private func scheduleCloudPush() {
        guard cloud.enabled else { return }
        cloudPushTask?.cancel()
        cloudPushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.safeCloudSync()
        }
    }

    // MARK: - 本机删除墓碑持久化

    private func loadDeletions() {
        guard let data = UserDefaults.standard.data(forKey: deletionsKey),
              let raw = try? JSONDecoder().decode([String: Double].self, from: data) else { return }
        var result: [UUID: Date] = [:]
        for (key, value) in raw {
            if let id = UUID(uuidString: key) {
                result[id] = Date(timeIntervalSince1970: value)
            }
        }
        localDeletions = result
    }

    private func saveDeletions() {
        let raw = Dictionary(uniqueKeysWithValues: localDeletions.map {
            ($0.key.uuidString, $0.value.timeIntervalSince1970)
        })
        if let data = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(data, forKey: deletionsKey)
        }
    }

    // MARK: - 内置数据

    /// 把内置种子里的材料分类等默认条目补齐到本机已有公司：
    /// 按公司名 + 分类名去重，本地已有则不覆盖，只补缺失项。
    private func applySeedDefaults() {
        guard let seed = try? loadBundledSeed() else { return }
        var changed = false
        for seedCo in seed.companies {
            guard let idx = companies.firstIndex(where: { $0.name == seedCo.name }) else { continue }
            let seedItems = seedCo.items.filter { $0.kind == .material }
            guard !seedItems.isEmpty else { continue }
            var local = companies[idx]
            var added = false
            for sItem in seedItems {
                let exists = local.items.contains { $0.kind == .material && $0.label == sItem.label }
                if !exists {
                    local.items.append(sItem)
                    added = true
                }
            }
            if added {
                local.updatedAt = Date()
                companies[idx] = local
                changed = true
            }
        }
        if changed { persist() }
    }

    private func loadBundledSeed() throws -> LedgerPayload {
        if let cachedSeed { return cachedSeed }
        guard let url = Bundle.main.url(forResource: "seed", withExtension: "json") else {
            // 未随包提供真实种子数据（如开源仓库 / 去数据化安装包）时以空库启动；
            // 数据由 iCloud 同步或本机加密库提供，也可自行放置 seed.json 后构建。
            return LedgerPayload(
                schemaVersion: 1,
                source: "empty",
                companyCount: 0,
                companies: []
            )
        }
        let decoded = try decoder.decode(LedgerPayload.self, from: Data(contentsOf: url))
        cachedSeed = decoded
        return decoded
    }

    #if DEBUG
    /// 仅 Debug：跳过系统鉴权直接解密，便于自动化截图验证。Release 不包含此入口。
    func debugUnlockWithoutAuth() {
        unlock()
    }
    #endif
}
