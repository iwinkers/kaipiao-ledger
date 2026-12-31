import SwiftUI

/// 单批次：购买数量 / 销售数量（文本录入，允许空批次）。
struct FabricLot: Identifiable, Codable {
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
struct FabricGroup: Identifiable, Codable {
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

    /// 按「购买合计 + 销售合计」之和降序排列；数量越多越靠前，持平保持原顺序。
    private var orderedGroups: [(id: String, index: Int, total: Double)] {
        groups.enumerated().map { offset, group in
            let match = FabricPairing.match(lots: group.lots)
            return (id: group.id, index: offset, total: match.purchaseTotal + match.saleTotal)
        }
        .sorted { $0.total > $1.total }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Text("交易信息")
                        .font(.system(size: 30, weight: .bold))
                    Spacer(minLength: 0)
                    Button {
                        groups.append(FabricGroup(name: "新布料"))
                        sync()
                    } label: {
                        Label("添加布料", systemImage: "plus")
                            .font(.system(size: 15, weight: .medium))
                    }
                    .buttonStyle(.borderless)
                    .help("添加一种布料")
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16),
                                    GridItem(.flexible(), spacing: 16),
                                    GridItem(.flexible(), spacing: 16)],
                          spacing: 16) {
                    ForEach(orderedGroups, id: \.id) { item in
                        FabricGroupCard(group: $groups[item.index], onSync: sync, onDeleteGroup: {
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
            .padding(.horizontal, 28)
            .padding(.bottom, 28)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("")
        .onAppear {
            if groups.isEmpty { groups = decode(groupsJSON) }
        }
    }

    // MARK: - 分组卡片

    private struct FabricGroupCard: View {
        @Binding var group: FabricGroup
        let onSync: () -> Void
        let onDeleteGroup: () -> Void

        @State private var confirmDelete = false

        private var match: FabricGroupMatch { FabricPairing.match(lots: group.lots) }

        var body: some View {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    // 标题行：名称（固定不可改）+ 删除布料
                    HStack(spacing: 10) {
                        TextField("布料名称", text: $group.name)
                            .font(.system(size: 17, weight: .semibold))
                            .textFieldStyle(.plain)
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

                    // 批次行
                    ForEach($group.lots) { $lot in
                        LotRow(
                            lot: $lot,
                            onDelete: {
                                group.lots.removeAll { $0.id == lot.id }
                                onSync()
                            },
                            onEdit: onSync
                        )
                    }

                    Button {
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
                HStack(spacing: 12) {
                    TextField("购买数量", text: $lot.purchase)
                        .textFieldStyle(.plain)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onChange(of: lot.purchase) { _, _ in onEdit() }
                    TextField("销售数量", text: $lot.sale)
                        .textFieldStyle(.plain)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onChange(of: lot.sale) { _, _ in onEdit() }
                    Button(action: onDelete) {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("删除此批次")
                    .frame(width: 24)
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 4)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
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
