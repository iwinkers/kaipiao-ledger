import SwiftUI

/// 收入与成本归集结果：口径与《少年先生 (1).xlsx》工作表一致。
struct TransactionResult {
    /// 加工收入总计。
    var processTotal: Double
    /// 销售收入总计。
    var salesTotal: Double
    /// 加工销售总计（加工 + 销售）。
    var grandTotal: Double
    /// 加工收入占比（加工总计 / 加工销售总计）。
    var processRatio: Double
    /// 生产成本合计（输入）。
    var productionCostTotal: Double
    /// 加工成本（合计 × 加工占比）。
    var processCost: Double
    /// 生产成本（合计 − 加工成本）。
    var productionCost: Double
}

enum TransactionInfo {
    static func parse(_ text: String) -> Double {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned) else { return 0 }
        return value
    }

    static func sum(_ rows: [String]) -> Double {
        rows.reduce(0.0) { $0 + parse($1) }
    }

    static func calculate(processRows: [String], salesRows: [String], productionCostTotal: Double) -> TransactionResult {
        let processTotal = sum(processRows)
        let salesTotal = sum(salesRows)
        let grandTotal = processTotal + salesTotal
        let processRatio = grandTotal > 0 ? processTotal / grandTotal : 0

        let processCost = productionCostTotal * processRatio
        let productionCost = productionCostTotal - processCost

        return TransactionResult(
            processTotal: processTotal,
            salesTotal: salesTotal,
            grandTotal: grandTotal,
            processRatio: processRatio,
            productionCostTotal: productionCostTotal,
            processCost: processCost,
            productionCost: productionCost
        )
    }
}

/// 可增删的金额明细行。
private struct MoneyRow: Identifiable {
    let id = UUID()
    var text: String
}

/// 收入与成本页面：加工/销售收入归集与成本分摊。
struct RevenueCostView: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage("transProductionCost") private var productionCostText = ""
    @AppStorage("transProcessRows") private var processRowsJSON = ""
    @AppStorage("transSalesRows") private var salesRowsJSON = ""

    @State private var processRows: [MoneyRow] = []
    @State private var salesRows: [MoneyRow] = []

    private var result: TransactionResult {
        TransactionInfo.calculate(
            processRows: processRows.map(\.text),
            salesRows: salesRows.map(\.text),
            productionCostTotal: TransactionInfo.parse(productionCostText)
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("收入与成本")
                        .font(.system(size: 30, weight: .bold))
                    Spacer(minLength: 0)
                }
                .overlay(alignment: .center) {
                    Text("长行")
                        .font(.system(size: 30, weight: .bold))
                        .lineLimit(1)
                }

                VStack(alignment: .leading, spacing: 16) {
                    revenueCard
                    costCard
                }

                Text("加工销售总计 = 加工收入总计 + 销售收入总计；加工收入占比 = 加工收入总计 / 加工销售总计。加工成本按加工收入占比分摊生产成本合计，生产成本 = 生产成本合计 − 加工成本。")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding(.top, -5)
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .frame(width: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("")
        .onAppear {
            if processRows.isEmpty { processRows = decode(processRowsJSON) }
            if salesRows.isEmpty { salesRows = decode(salesRowsJSON) }
        }
        .onChange(of: productionCostText) { _, newValue in
            store.setMisc("transProductionCost", value: newValue)
        }
    }

    // MARK: - 收入归集

    private var revenueCard: some View {
        GroupBox {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    rowGroup(title: "加工收入", rows: $processRows, placeholder: "加工收入金额", icon: "hammer.fill", onSync: syncProcessRows)
                    resultRow(icon: "hammer.fill", label: "加工收入总计", amount: result.processTotal)
                    resultRow(icon: "sum", label: "加工销售总计", amount: result.grandTotal)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 14) {
                    rowGroup(title: "销售收入", rows: $salesRows, placeholder: "销售收入金额", icon: "cart.fill", onSync: syncSalesRows)
                    resultRow(icon: "cart.fill", label: "销售收入总计", amount: result.salesTotal)
                    ratioRow(icon: "percent", label: "加工收入占比", ratio: result.processRatio)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 0)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("收入归集", systemImage: "tray.full")
                .font(.system(size: 17, weight: .semibold))
        }
    }

    private func rowGroup(title: String, rows: Binding<[MoneyRow]>, placeholder: String, icon: String, onSync: @escaping () -> Void) -> some View {
        let count = rows.wrappedValue.count
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(rows.wrappedValue.indices, id: \.self) { idx in
                DetailRow(
                    row: rows[idx],
                    label: rowLabel(title: title, count: count, idx: idx),
                    icon: icon,
                    placeholder: placeholder,
                    canDelete: idx != 0,
                    onDelete: {
                        rows.wrappedValue.removeAll { $0.id == rows.wrappedValue[idx].id }
                        onSync()
                    },
                    onEdit: onSync
                )
            }
            Button {
                rows.wrappedValue.append(MoneyRow(text: ""))
                onSync()
            } label: {
                Label("添加\(title)", systemImage: "plus")
                    .font(.system(size: 13))
            }
            .buttonStyle(.borderless)
        }
    }

    /// 单行直接用名称；多行依次为「名称（1）」「名称（2）」…。
    private func rowLabel(title: String, count: Int, idx: Int) -> String {
        count <= 1 ? title : "\(title)（\(idx + 1)）"
    }

    private struct DetailRow: View {
        @Binding var row: MoneyRow
        let label: String
        let icon: String
        let placeholder: String
        let canDelete: Bool
        let onDelete: () -> Void
        let onEdit: () -> Void

        var body: some View {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                Text(label)
                    .font(.system(size: 16))
                    .frame(width: 76, alignment: .leading)
                TextField(placeholder, text: $row.text)
                    .font(.system(size: 16))
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 30)
                    .onChange(of: row.text) { _, _ in onEdit() }
                if canDelete {
                    Button(action: onDelete) {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("删除此行")
                } else {
                    Color.clear.frame(width: 24)
                }
            }
        }
    }

    // MARK: - 成本分摊

    private var costCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                calcField(icon: "wallet.bifold", label: "生产成本合计", text: $productionCostText, placeholder: "本月生产成本合计")
                Divider()
                resultRow(icon: "gearshape.fill", label: "加工成本", amount: result.processCost)
                resultRow(icon: "building.2", label: "生产成本", amount: result.productionCost)
            }
            .padding(.leading, 0)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("成本分摊", systemImage: "briefcase")
                .font(.system(size: 17, weight: .semibold))
        }
    }

    private func calcField(icon: String, label: String, text: Binding<String>, placeholder: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(label)
                .font(.system(size: 16))
                .frame(width: 116, alignment: .leading)
            TextField(placeholder, text: text)
                .font(.system(size: 16))
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 30)
        }
    }

    // MARK: - 行

    private func resultRow(icon: String, label: String, amount: Double) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(label)
                .font(.system(size: 16))
                .lineLimit(1)
            Spacer()
            Text(money(amount))
                .font(.system(size: 18, weight: .semibold))
                .monospacedDigit()
                .textSelection(.enabled)
        }
    }

    private func ratioRow(icon: String, label: String, ratio: Double) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(label)
                .font(.system(size: 16))
                .lineLimit(1)
            Spacer()
            Text(rateText(ratio))
                .font(.system(size: 16))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 明细行持久化

    private func decode(_ raw: String) -> [MoneyRow] {
        guard let data = raw.data(using: .utf8),
              let texts = try? JSONDecoder().decode([String].self, from: data),
              !texts.isEmpty else {
            return [MoneyRow(text: "")]
        }
        return texts.map { MoneyRow(text: $0) }
    }

    private func syncProcessRows() {
        processRowsJSON = encode(processRows.map(\.text))
        store.setMisc("transProcessRows", value: processRowsJSON)
    }

    private func syncSalesRows() {
        salesRowsJSON = encode(salesRows.map(\.text))
        store.setMisc("transSalesRows", value: salesRowsJSON)
    }

    private func encode(_ rows: [String]) -> String {
        guard let data = try? JSONEncoder().encode(rows) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: - 格式化

    private func money(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private func rateText(_ rate: Double) -> String {
        String(format: "%.2f%%", rate * 100)
    }
}
