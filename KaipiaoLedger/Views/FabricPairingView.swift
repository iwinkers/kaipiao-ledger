import SwiftUI

/// 单批次：购买数量 / 销售数量（文本录入，允许空批次）。
struct FabricLot: Identifiable, Codable, Equatable {
    var id: String
    var purchase: String
    var sale: String

    init(id: String = UUID().uuidString, purchase: String = "", sale: String = "") {
        self.id = id
        self.purchase = purchase
        self.sale = sale
    }
}

/// 一种布料分组。
struct FabricGroup: Identifiable, Codable, Equatable {
    /// 每种布料默认预置的批次行数。
    static let defaultLotCount = 10

    var id: String
    var name: String
    var lots: [FabricLot]

    init(id: String = UUID().uuidString, name: String, lots: [FabricLot]? = nil) {
        self.id = id
        self.name = name
        self.lots = lots ?? Self.defaultLots()
    }

    static func defaultLots() -> [FabricLot] {
        (0..<defaultLotCount).map { _ in FabricLot() }
    }
}

/// 一笔销售占用某个购买批次的数量。
struct FabricAllocation {
    let purchaseIndex: Int // 0 起
    let qty: Double
}

/// 一笔销售批次的 FIFO 配对结果。
struct FabricSaleMatch {
    let saleIndex: Int // 0 起
    let saleQty: Double
    let parts: [FabricAllocation]
    let shortfall: Double
}

/// 一种布料的整组配对结果。
struct FabricGroupMatch {
    let purchaseTotal: Double
    let saleTotal: Double
    let balance: Double // 购买合计 − 销售合计（正为结余库存，负为缺口）
    let matches: [FabricSaleMatch]
    let leftover: [(purchaseIndex: Int, remaining: Double)]
}

/// 布料购买 / 销售批次配对：先进先出，购买整笔不拆。
///
/// 一笔购买批次整笔只归属于一处，不拆成几份配给多笔销售；
/// 一笔销售按先进先出由多笔整批购买相加凑成；全部购买用完仍未满足的部分记为缺口，
/// 未被任何销售用到的购买批次结转为库存。
enum FabricPairing {
    static func parse(_ text: String) -> Double {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned) else { return 0 }
        return value
    }

    static func match(lots: [FabricLot]) -> FabricGroupMatch {
        let purchases = lots.map { parse($0.purchase) }
        let sales = lots.map { parse($0.sale) }
        var remaining = purchases
        var matches: [FabricSaleMatch] = []

        for j in sales.indices {
            var need = sales[j]
            var parts: [FabricAllocation] = []
            var covered = 0.0
            while covered < need - 1e-9 {
                guard let i = remaining.firstIndex(where: { $0 > 1e-9 }) else { break }
                let lot = remaining[i]
                parts.append(FabricAllocation(purchaseIndex: i, qty: lot))
                remaining[i] = 0
                covered += lot
            }
            matches.append(FabricSaleMatch(
                saleIndex: j,
                saleQty: sales[j],
                parts: parts,
                shortfall: max(need - covered, 0)
            ))
        }

        let leftover = remaining.enumerated()
            .filter { $0.element > 1e-9 }
            .map { (purchaseIndex: $0.offset, remaining: $0.element) }

        let purchaseTotal = purchases.reduce(0, +)
        let saleTotal = sales.reduce(0, +)
        return FabricGroupMatch(
            purchaseTotal: purchaseTotal,
            saleTotal: saleTotal,
            balance: purchaseTotal - saleTotal,
            matches: matches,
            leftover: leftover
        )
    }
}

/// 交易信息页面：按布料录入购买 / 销售批次，汇总合计并按先进先出显示配对关系。
struct FabricPairingView: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage("fabricGroupsJSON") private var groupsJSON = ""
    @State private var groups: [FabricGroup] = []
    /// 分组排序结果缓存（只存 id 与合计，不存原始下标，避免增删后下标失效越界）。
    @State private var orderedGroups: [(id: String, total: Double)] = []
    /// 操作历史快照栈：变更前入栈，撤回时弹回上一步。
    @State private var history: [[FabricGroup]] = []

    /// 变更前记录当前快照（值类型深拷贝），上限 50 步。
    private func pushHistory() {
        history.append(groups)
        if history.count > 50 { history.removeFirst() }
    }

    /// 撤回上一步：弹回最近一次快照并落盘。
    private func undo() {
        guard let previous = history.popLast() else { return }
        groups = previous
        sync()
    }

    private func recomputeOrdered() {
        // 按「购买合计 + 销售合计」之和降序排列；数量越多越靠前，持平保持原顺序。
        orderedGroups = groups.map { group in
            let match = FabricPairing.match(lots: group.lots)
            return (id: group.id, total: match.purchaseTotal + match.saleTotal)
        }
        .sorted { $0.total > $1.total }
    }

    /// 按 id 在 groups 中取安全绑定；元素已被删除时返回常量占位，避免下标越界崩溃。
    private func binding(forGroup id: String) -> Binding<FabricGroup> {
        if let idx = groups.firstIndex(where: { $0.id == id }) {
            return $groups[idx]
        }
        return .constant(FabricGroup(name: ""))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Text("交易信息")
                        .font(.system(size: 30, weight: .bold))
                    Button {
                        undo()
                    } label: {
                        Image(systemName: "arrow.uturn.left.circle")
                            .font(.system(size: 22))
                    }
                    .buttonStyle(.borderless)
                    .disabled(history.isEmpty)
                    .help("撤回上一步操作")
                    Spacer(minLength: 0)
                    Button {
                        pushHistory()
                        groups.append(FabricGroup(name: "新布料"))
                        sync()
                    } label: {
                        Label("添加布料", systemImage: "plus")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .buttonStyle(.borderless)
                    .help("添加一种布料")
                }
                .overlay(alignment: .center) {
                    Text("仰恩")
                        .font(.system(size: 30, weight: .bold))
                        .lineLimit(1)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 6),
                          spacing: 12) {
                    ForEach(orderedGroups, id: \.id) { item in
                        FabricGroupCard(group: binding(forGroup: item.id), onSync: sync, onPrepareChange: pushHistory, onDeleteGroup: {
                            pushHistory()
                            groups.removeAll { $0.id == item.id }
                            sync()
                        })
                    }
                }

                if groups.isEmpty {
                    ContentUnavailableView(
                        "暂无布料",
                        systemImage: "shippingbox",
                        description: Text("没有可录入的布料批次。")
                    )
                }
            }
            .padding(.top, -5)
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("")
        .onAppear {
            if groups.isEmpty { groups = decode(groupsJSON) }
            recomputeOrdered()
        }
        .onChange(of: groups) { _, _ in recomputeOrdered() }
    }

    // MARK: - 分组卡片

    private struct FabricGroupCard: View {
        @Binding var group: FabricGroup
        let onSync: () -> Void
        let onPrepareChange: () -> Void
        let onDeleteGroup: () -> Void

        @State private var confirmDelete = false
        @State private var cachedMatch: FabricGroupMatch?
        @State private var matchSignature = ""

        private var match: FabricGroupMatch {
            let signature = group.lots.map { "\($0.purchase)|\($0.sale)" }.joined(separator: ";")
            if cachedMatch == nil || matchSignature != signature {
                let result = FabricPairing.match(lots: group.lots)
                cachedMatch = result
                matchSignature = signature
                return result
            }
            return cachedMatch!
        }

        var body: some View {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    // 标题行：名称（固定不可改）+ 删除布料
                    HStack(spacing: 10) {
                        TextField("布料名称", text: $group.name)
                            .font(.system(size: 17, weight: .semibold))
                            .textFieldStyle(.plain)
                            .lineLimit(1)
                            .fixedSize(horizontal: false, vertical: false)
                            .onChange(of: group.name) { _, _ in onSync() }
                        Spacer()
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Image(systemName: "trash.circle")
                                .font(.system(size: 21))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("删除这种布料")
                    }
                    .frame(height: 28)

                    // 列表头：列标题与批次行两列等宽、文字居中对齐，右侧留删除按钮宽度占位。
                    HStack(spacing: 10) {
                        Text("购买数量")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                        Text("销售数量")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                        Color.clear.frame(width: 24)
                    }
                    .frame(height: 18)
                    .padding(.horizontal, 2)

                    // 批次行：普通 VStack，避免嵌套懒加载在网格内高度塌缩导致展开明细时行高被压扁。
                    VStack(spacing: 4) {
                        ForEach($group.lots) { $lot in
                            LotRow(
                                lot: $lot,
                                onDelete: {
                                    onPrepareChange()
                                    group.lots.removeAll { $0.id == lot.id }
                                    onSync()
                                },
                                onEdit: onSync
                            )
                        }
                    }

                    Button {
                        onPrepareChange()
                        group.lots.append(FabricLot())
                        onSync()
                    } label: {
                        Label("添加批次", systemImage: "plus")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                    // 合计行
                    totalRow

                    // 配对明细（默认折叠）
                    DisclosureGroup {
                        pairingSection
                    } label: {
                        Text("批次配对明细")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .confirmationDialog(
                "确定删除「\(group.name)」？",
                isPresented: $confirmDelete,
                titleVisibility: .visible
            ) {
                Button("删除该布料", role: .destructive) {
                    onDeleteGroup()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("该布料及其全部批次将从台账中删除，此操作不可撤销。")
            }
        }

        // MARK: 表头 / 合计

        private var totalRow: some View {
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                HStack(spacing: 12) {
                    Text("合计")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(amountText(match.purchaseTotal))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(amountText(match.saleTotal))
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(width: 24)
                }
                HStack(spacing: 8) {
                    Image(systemName: match.balance >= -1e-9 ? "archivebox" : "exclamationmark.triangle.fill")
                        .foregroundStyle(match.balance >= -1e-9 ? Color.secondary : Color.orange)
                    Text(match.balance >= -1e-9 ? "结余库存" : "购买缺口")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(amountText(abs(match.balance)))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(match.balance >= -1e-9 ? Color.primary : Color.orange)
                }
                .padding(.horizontal, 4)
            }
        }

        // MARK: 配对明细

        private var pairingSection: some View {
            VStack(alignment: .leading, spacing: 8) {
                let saleMatches = match.matches.filter { $0.saleQty > 1e-9 }
                if saleMatches.isEmpty && match.leftover.isEmpty {
                    Text("录入购买 / 销售数量后，这里按先进先出显示各批次的配对关系。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(saleMatches, id: \.saleIndex) { sale in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("销售批次 \(sale.saleIndex + 1) · 卖出 \(amountText(sale.saleQty))")
                            .font(.system(size: 13, weight: .semibold))
                        if !sale.parts.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(sale.parts, id: \.purchaseIndex) { part in
                                    Text("└ 购买批次 \(part.purchaseIndex + 1)，整批 \(amountText(part.qty))")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.leading, 12)
                        }
                        if sale.shortfall > 1e-9 {
                            Text("超出购买 \(amountText(sale.shortfall))，无对应批次")
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                                .padding(.leading, 12)
                        }
                    }
                }

                if !match.leftover.isEmpty {
                    Text("未配对库存：" + match.leftover.map { "购买批次 \($0.purchaseIndex + 1) 剩 \(amountText($0.remaining))" }.joined(separator: "；"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 4)
        }

        // MARK: 单批次行

        private struct LotRow: View {
            @Binding var lot: FabricLot
            let onDelete: () -> Void
            let onEdit: () -> Void

            var body: some View {
                HStack(spacing: 10) {
                    TextField("", text: $lot.purchase)
                        .textFieldStyle(.plain)
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32, alignment: .leading)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .onChange(of: lot.purchase) { _, _ in onEdit() }
                    TextField("", text: $lot.sale)
                        .textFieldStyle(.plain)
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32, alignment: .leading)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                        .onChange(of: lot.sale) { _, _ in onEdit() }
                    Button(action: onDelete) {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("删除此批次")
                    .frame(width: 24)
                }
                .frame(height: 40)
                .padding(.horizontal, 2)
            }
        }

        private func amountText(_ value: Double) -> String {
            String(format: "%.2f", value)
        }
    }

    // MARK: - 增删与持久化

    private func sync() {
        groupsJSON = encode(groups)
        store.setMisc("fabricGroupsJSON", value: groupsJSON)
    }

    private func decode(_ raw: String) -> [FabricGroup] {
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([FabricGroup].self, from: data),
              !decoded.isEmpty else {
            return Self.seedGroups
        }
        return decoded
    }

    private func encode(_ groups: [FabricGroup]) -> String {
        guard let data = try? JSONEncoder().encode(groups) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// 首次打开按工作簿预置的布料种类；名称固定不可改，批次可增删。
    private static let seedGroups: [FabricGroup] = [
        "人棉梭织坯布", "全棉梭织坯布", "棉粘坯布", "棉弹力梭织坯布",
        "全棉坯布", "人棉坯布", "粘棉坯布", "粘棉梭织坯布",
        "人丝人棉坯布", "棉粘梭织坯布", "棉涤坯布", "天丝棉梭织坯布"
    ].map { FabricGroup(name: $0) }
}
