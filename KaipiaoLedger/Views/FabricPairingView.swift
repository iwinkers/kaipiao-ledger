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

/// 布料购买 / 销售批次配对：先进先出（FIFO）。
///
/// 每一笔销售依次占用最早尚未用完的购买批次；购买批次用完即转下一批，
/// 全部购买批次占用完仍未满足的部分记为缺口；购买批次未用完的部分结转为库存。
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
            while need > 1e-9 {
                guard let i = remaining.firstIndex(where: { $0 > 1e-9 }) else { break }
                let take = min(remaining[i], need)
                parts.append(FabricAllocation(purchaseIndex: i, qty: take))
                remaining[i] -= take
                need -= take
            }
            let shortfall = max(need, 0)
            matches.append(FabricSaleMatch(
                saleIndex: j,
                saleQty: sales[j],
                parts: parts,
                shortfall: shortfall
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

/// 交易信息页面：按布料录入购买 / 销售批次，FIFO 配对批次出入库。
struct FabricPairingView: View {
    @AppStorage("fabricGroupsJSON") private var groupsJSON = ""
    @State private var groups: [FabricGroup] = []

    private var hasData: Bool {
        groups.contains { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("交易信息")
                    .font(.system(size: 30, weight: .bold))

                Text("按先进先出（FIFO）配对：每一笔销售依次占用最早尚未用完的购买批次；购买批次未用完的部分结转为库存，超出购买数量的部分记为缺口。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                Button {
                    addGroup()
                } label: {
                    Label("新增布料", systemImage: "plus")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)

                ForEach($groups) { $group in
                    FabricGroupCard(group: $group, onSync: sync, onDeleteGroup: {
                        groups.removeAll { $0.id == group.id }
                        sync()
                    })
                }

                if groups.isEmpty {
                    ContentUnavailableView(
                        "暂无布料",
                        systemImage: "shippingbox",
                        description: Text("点击「新增布料」录入第一种布料的购买、销售批次。")
                    )
                }
            }
            .padding(.top, 10)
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

        private var match: FabricGroupMatch { FabricPairing.match(lots: group.lots) }

        var body: some View {
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: "shippingbox")
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        TextField("布料名称", text: $group.name)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 28)
                        Button(role: .destructive) {
                            onDeleteGroup()
                        } label: {
                            Image(systemName: "trash.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("删除这种布料")
                    }

                    // 表头
                    HStack(spacing: 12) {
                        Text("批次")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 60, alignment: .leading)
                        Text("购买数量")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                        Text("销售数量")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                        Color.clear.frame(width: 28)
                    }
                    .padding(.horizontal, 4)

                    ForEach($group.lots) { $lot in
                        LotRow(
                            lot: $lot,
                            index: group.lots.firstIndex(where: { $0.id == lot.id }) ?? 0,
                            onDelete: {
                                group.lots.removeAll { $0.id == lot.id }
                                onSync()
                            }
                        )
                    }

                    Button {
                        group.lots.append(FabricLot())
                        onSync()
                    } label: {
                        Label("添加批次", systemImage: "plus")
                            .font(.system(size: 13))
                    }
                    .buttonStyle(.borderless)

                    Divider()

                    summaryRow
                    pairingSection
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label(group.name.isEmpty ? "未命名布料" : group.name, systemImage: "shippingbox")
                    .font(.system(size: 16, weight: .semibold))
            }
        }

        // MARK: 汇总

        private var summaryRow: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    summaryItem(label: "购买合计", amount: match.purchaseTotal)
                    summaryItem(label: "销售合计", amount: match.saleTotal)
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: match.balance >= -1e-9 ? "archivebox" : "exclamationmark.triangle.fill")
                        .foregroundStyle(match.balance >= -1e-9 ? Color.secondary : Color.orange)
                        .frame(width: 20)
                    Text(match.balance >= -1e-9 ? "结余库存" : "购买缺口")
                        .font(.system(size: 15))
                    Spacer()
                    Text(amountText(abs(match.balance)))
                        .font(.system(size: 17, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(match.balance >= -1e-9 ? Color.primary : Color.orange)
                        .textSelection(.enabled)
                }
            }
        }

        private func summaryItem(label: String, amount: Double) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(.system(size: 15))
                Text(amountText(amount))
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                    .textSelection(.enabled)
            }
        }

        // MARK: 配对明细

        private var pairingSection: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("批次配对")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)

                let saleMatches = match.matches.filter { $0.saleQty > 1e-9 }
                if saleMatches.isEmpty && match.leftover.isEmpty {
                    Text("录入购买 / 销售数量后，这里显示批次配对结果。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(saleMatches, id: \.saleIndex) { match in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("销售批次 \(match.saleIndex + 1) · 卖出 \(amountText(match.saleQty))")
                            .font(.system(size: 14, weight: .semibold))
                        if !match.parts.isEmpty {
                            Text(match.parts.map { "购买批次 \($0.purchaseIndex + 1) 占用 \(amountText($0.qty))" }.joined(separator: "；"))
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 12)
                        }
                        if match.shortfall > 1e-9 {
                            Text("超出购买 \(amountText(match.shortfall))，无对应批次")
                                .font(.system(size: 13))
                                .foregroundStyle(.orange)
                                .padding(.leading, 12)
                        }
                    }
                }

                if !match.leftover.isEmpty {
                    Text("未配对库存：" + match.leftover.map { "购买批次 \($0.purchaseIndex + 1) 剩 \(amountText($0.remaining))" }.joined(separator: "；"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }
        }

        // MARK: 单批次行

        private struct LotRow: View {
            @Binding var lot: FabricLot
            let index: Int
            let onDelete: () -> Void

            var body: some View {
                HStack(spacing: 12) {
                    Text("批次 \(index + 1)")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .leading)
                    TextField("购买数量", text: $lot.purchase)
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 28)
                    TextField("销售数量", text: $lot.sale)
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 28)
                    Button(action: onDelete) {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("删除此批次")
                }
            }
        }

        private func amountText(_ value: Double) -> String {
            String(format: "%.2f", value)
        }
    }

    // MARK: - 增删与持久化

    private func addGroup() {
        groups.append(FabricGroup(name: ""))
        sync()
    }

    private func sync() {
        groupsJSON = encode(groups)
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

    /// 首次打开按工作簿预置的布料种类；用户可自行增删改名。
    private static let seedGroups: [FabricGroup] = [
        "人棉梭织坯布", "全棉梭织坯布", "棉粘坯布", "棉弹力梭织坯布",
        "全棉坯布", "人棉坯布", "粘棉坯布", "粘棉梭织坯布",
        "人丝人棉坯布", "棉粘梭织坯布", "棉涤坯布", "天丝棉梭织坯布"
    ].map { FabricGroup(name: $0) }
}
