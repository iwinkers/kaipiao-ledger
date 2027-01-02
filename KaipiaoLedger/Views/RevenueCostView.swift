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
            .frame(width: 800, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("")
        .onAppear {
            if processRows.isEmpty { processRows = decode(processRowsJSON) }
            if salesRows.isEmpty { salesRows = decode(salesRowsJSON) }
        }
        .onChange(of: store.miscVersion) { _, _ in
            processRows = decode(processRowsJSON)
            salesRows = decode(salesRowsJSON)
        }
        .onChange(of: productionCostText) { _, newValue in
            store.setMisc("transProductionCost", value: newValue)
        }
    }

    // MARK: - 收入归集

    private var revenueCard: some View {
        let maxCount = max(processRows.count, salesRows.count)
        return GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<maxCount, id: \.self) { idx in
                    HStack(alignment: .top, spacing: 16) {
                        if idx < processRows.count {
                            DetailRow(
                                row: $processRows[idx],
                                label: rowLabel(title: "加工收入", count: processRows.count, idx: idx),
                                icon: "hammer.fill",
                                placeholder: "加工收入金额",
                                canDelete: idx != 0,
                                onDelete: {
                                    processRows.removeAll { $0.id == processRows[idx].id }
                                    syncProcessRows()
                                },
                                onEdit: syncProcessRows
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }

                        if idx < salesRows.count {
                            DetailRow(
                                row: $salesRows[idx],
                                label: rowLabel(title: "销售收入", count: salesRows.count, idx: idx),
                                icon: "cart.fill",
                                placeholder: "销售收入金额",
                                canDelete: idx != 0,
                                onDelete: {
                                    salesRows.removeAll { $0.id == salesRows[idx].id }
                                    syncSalesRows()
                                },
                                onEdit: syncSalesRows
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }

                HStack(alignment: .top, spacing: 16) {
                    addButton(title: "加工收入") {
                        processRows.append(MoneyRow(text: ""))
                        syncProcessRows()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    addButton(title: "销售收入") {
                        salesRows.append(MoneyRow(text: ""))
                        syncSalesRows()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(alignment: .top, spacing: 16) {
                    resultRow(icon: "hammer.fill", label: "加工收入总计", amount: result.processTotal)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    resultRow(icon: "cart.fill", label: "销售收入总计", amount: result.salesTotal)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(alignment: .top, spacing: 16) {
                    resultRow(icon: "sum", label: "加工销售总计", amount: result.grandTotal)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ratioRow(icon: "percent", label: "加工收入占比", ratio: result.processRatio)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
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

    private func addButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("添加\(title)", systemImage: "plus")
                .font(.system(size: 13))
        }
        .buttonStyle(.borderless)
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
                    .lineLimit(1)
                    .frame(width: 96, alignment: .leading)
                TextField(placeholder, text: AmountInput.binding($row.text))
                    .font(.system(size: 16))
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .onChange(of: row.text) { _, _ in onEdit() }
                if canDelete {
                    Button(action: onDelete) {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .help("删除此行")
                } else {
                    Image(systemName: "minus.circle")
                        .opacity(0)
                        .frame(width: 24, height: 24)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 成本分摊

    private var costCard: some View {
        GroupBox {
            HStack(alignment: .top, spacing: 16) {
                costField(icon: "wallet.bifold", label: "生产成本合计", text: $productionCostText, placeholder: "本月生产成本合计")
                    .frame(maxWidth: .infinity, alignment: .leading)
                costResult(icon: "building.2", label: "生产成本", amount: result.productionCost)
                    .frame(maxWidth: .infinity, alignment: .leading)
                costResult(icon: "gearshape.fill", label: "加工成本", amount: result.processCost)
                    .frame(maxWidth: .infinity, alignment: .leading)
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

    /// 标签在上、录入框在下的成本分摊输入列。
    private func costField(icon: String, label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            labelRow(icon: icon, label: label)
            TextField(placeholder, text: AmountInput.binding(text))
                .font(.system(size: 16))
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(maxWidth: 200, alignment: .leading)
                .frame(height: 30)
        }
    }

    /// 标签在上、结果数字在下的成本分摊结果列。
    private func costResult(icon: String, label: String, amount: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            labelRow(icon: icon, label: label)
            Text(money(amount))
                .font(.system(size: 18, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .textSelection(.enabled)
        }
    }

    private func labelRow(icon: String, label: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
            Text(label)
                .font(.system(size: 16))
                .lineLimit(1)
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
                .lineLimit(1)
                .textSelection(.enabled)
            Image(systemName: "minus.circle")
                .opacity(0)
                .frame(width: 24, height: 24)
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
                .lineLimit(1)
                .foregroundStyle(.secondary)
            Image(systemName: "minus.circle")
                .opacity(0)
                .frame(width: 24, height: 24)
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
