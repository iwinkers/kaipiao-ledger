import SwiftUI

// MARK: - 印花税计算器

/// 印花税计算口径与《印花税计算器》工作表一致：
/// 本季度发生额 = 本年度 − 上季度；进项为 10 个采购科目，销项为产品销售收入。
/// 印花税 = (进项本季 + 销项本季) × 0.03%，先四舍五入到分；减半征收 = 印花税 / 2，截断到分（四舍不五入）。
enum StampTax {
    /// 进项类采购科目（顺序与工作表一致）。
    static let subjects = [
        "原材料", "低值易耗品", "委托加工材料", "电力", "固定资产",
        "机物料", "配件", "包装物", "劳保用品", "房租费"
    ]

    struct Result {
        /// 进项本季度发生额。
        var inputQuarter: Double
        /// 销项（产品销售收入）本季度发生额。
        var salesQuarter: Double
        /// 进项 + 销项合计。
        var total: Double
        /// 印花税（合计 × 0.03%，四舍五入到分）。
        var stamp: Double
        /// 减半征收（印花税 / 2，截断到分）。
        var stampHalf: Double
    }

    static func calculate(current: [String], previous: [String],
                          salesCurrent: String, salesPrevious: String) -> Result {
        var inputCurrent = 0.0
        var inputPrevious = 0.0
        for i in subjects.indices {
            inputCurrent += TaxCalculator.parse(current[safe: i])
            inputPrevious += TaxCalculator.parse(previous[safe: i])
        }
        let inputQuarter = inputCurrent - inputPrevious
        let salesQuarter = TaxCalculator.parse(salesCurrent) - TaxCalculator.parse(salesPrevious)
        let total = inputQuarter + salesQuarter
        let stamp = TaxCalculator.round2(total * 0.03 / 100)
        let stampHalf = TaxCalculator.trunc2(stamp / 2)
        return Result(inputQuarter: inputQuarter, salesQuarter: salesQuarter,
                      total: total, stamp: stamp, stampHalf: stampHalf)
    }
}

/// 印花税计算器板块。
struct StampTaxView: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage("stampInputCurrent") private var currentJSON = ""
    @AppStorage("stampInputPrevious") private var previousJSON = ""
    @AppStorage("stampSalesCurrent") private var salesCurrentText = ""
    @AppStorage("stampSalesPrevious") private var salesPreviousText = ""

    @State private var current: [String] = Array(repeating: "", count: StampTax.subjects.count)
    @State private var previous: [String] = Array(repeating: "", count: StampTax.subjects.count)

    private var result: StampTax.Result {
        StampTax.calculate(current: current, previous: previous,
                           salesCurrent: salesCurrentText, salesPrevious: salesPreviousText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("印花税计算器")
                .font(.system(size: 20, weight: .bold))

            HStack(alignment: .top, spacing: 16) {
                inputCard
                resultCard
            }

            Text("本季度发生额 = 本年度 − 上季度；印花税 =（进项 + 销项）× 0.03%，四舍五入到分；减半征收 = 印花税 ÷ 2，截断到分（四舍不五入）。")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
        .onAppear { decode() }
        .onChange(of: store.miscVersion) { _, _ in decode() }
        .onChange(of: salesCurrentText) { _, v in store.setMisc("stampSalesCurrent", value: v) }
        .onChange(of: salesPreviousText) { _, v in store.setMisc("stampSalesPrevious", value: v) }
    }

    // MARK: 输入

    private var inputCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text("科目").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .leading)
                    Text("本年度").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("上季度").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(StampTax.subjects.indices, id: \.self) { i in
                    row(label: StampTax.subjects[i],
                        current: rowBinding($current, i), previous: rowBinding($previous, i))
                }
                Divider()
                row(label: "产品销售收入",
                    current: $salesCurrentText, previous: $salesPreviousText, isSales: true)
            }
            .padding(.leading, 0)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("计税依据", systemImage: "number")
                .font(.system(size: 17, weight: .semibold))
        }
    }

    /// 对数组元素做安全下标绑定：读取越界回空串，写入前先补位，避免数组长度不足时下标越界崩溃。
    private func rowBinding(_ array: Binding<[String]>, _ index: Int) -> Binding<String> {
        Binding(
            get: { array.wrappedValue[safe: index] },
            set: { newValue in
                var v = array.wrappedValue
                while v.count <= index { v.append("") }
                v[index] = newValue
                array.wrappedValue = v
            }
        )
    }

    private func row(label: String,
                     current: Binding<String>, previous: Binding<String>,
                     isSales: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 15))
                .frame(width: 110, alignment: .leading)
                .lineLimit(1)
            TextField("本年度", text: AmountInput.binding(current))
                .font(.system(size: 15))
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 28)
            TextField("上季度", text: AmountInput.binding(previous))
                .font(.system(size: 15))
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 28)
        }
        .onChange(of: current.wrappedValue) { _, _ in syncInputs() }
        .onChange(of: previous.wrappedValue) { _, _ in syncInputs() }
        .opacity(isSales ? 0.9 : 1)
    }

    // MARK: 结果

    private var resultCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                resultRow(icon: "arrow.down.circle", label: "每季度进项金额", amount: result.inputQuarter)
                resultRow(icon: "arrow.up.circle", label: "每季度销项金额", amount: result.salesQuarter)
                Divider()
                resultRow(icon: "sum", label: "进项 + 销项合计", amount: result.total)
                resultRow(icon: "doc.text", label: "印花税（0.03%）", amount: result.stamp)
                resultRow(icon: "scissors", label: "减半征收", amount: result.stampHalf, highlight: true)
            }
            .padding(.leading, 0)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("计算结果", systemImage: "sum")
                .font(.system(size: 17, weight: .semibold))
        }
    }

    private func resultRow(icon: String, label: String, amount: Double, highlight: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(label)
                .font(.system(size: 15))
            Spacer()
            Text(String(format: "%.2f", amount))
                .font(.system(size: 18, weight: highlight ? .bold : .semibold))
                .monospacedDigit()
                .textSelection(.enabled)
        }
    }

    // MARK: 持久化

    private func decode() {
        current = decode(currentJSON)
        previous = decode(previousJSON)
    }

    private func decode(_ raw: String) -> [String] {
        var texts: [String] = []
        if let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            texts = decoded
        }
        while texts.count < StampTax.subjects.count { texts.append("") }
        return Array(texts.prefix(StampTax.subjects.count))
    }

    private func syncInputs() {
        currentJSON = encode(current)
        previousJSON = encode(previous)
        store.setMisc("stampInputCurrent", value: currentJSON)
        store.setMisc("stampInputPrevious", value: previousJSON)
    }

    private func encode(_ rows: [String]) -> String {
        guard let data = try? JSONEncoder().encode(rows) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

// MARK: - 企业所得税计算器

/// 企业所得税计算口径与《企业所得税计算器》工作表一致（忠实表内公式字面）：
/// 300 万以下：销售利润 × 5% ÷ 25%；300 万以上：销售利润 × 25% ÷ 25%。
enum EnterpriseIncomeTax {
    static func below(_ profit: Double) -> Double { profit * 0.05 / 0.25 }
    static func above(_ profit: Double) -> Double { profit * 0.25 / 0.25 }
}

/// 企业所得税计算器板块。
struct EnterpriseIncomeTaxView: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage("eitProfit") private var profitText = ""

    private var profit: Double { TaxCalculator.parse(profitText) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("企业所得税计算器")
                .font(.system(size: 20, weight: .bold))

            HStack(alignment: .top, spacing: 16) {
                GroupBox {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: "banknote")
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                            Text("销售利润")
                                .font(.system(size: 16))
                                .frame(width: 116, alignment: .leading)
                            TextField("本季度销售利润", text: AmountInput.binding($profitText))
                                .font(.system(size: 16))
                                .textFieldStyle(.roundedBorder)
                                .monospacedDigit()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 30)
                        }
                    }
                    .padding(.leading, 0)
                    .padding(.trailing, 12)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Label("计税依据", systemImage: "number")
                        .font(.system(size: 17, weight: .semibold))
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: "building.columns")
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                            Text("300 万以下（5%）")
                                .font(.system(size: 16))
                            Spacer()
                            Text(String(format: "%.2f", EnterpriseIncomeTax.below(profit)))
                                .font(.system(size: 18, weight: .semibold))
                                .monospacedDigit()
                                .textSelection(.enabled)
                        }
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: "building.columns.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                            Text("300 万以上（25%）")
                                .font(.system(size: 16))
                            Spacer()
                            Text(String(format: "%.2f", EnterpriseIncomeTax.above(profit)))
                                .font(.system(size: 18, weight: .semibold))
                                .monospacedDigit()
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.leading, 0)
                    .padding(.trailing, 12)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Label("计算结果", systemImage: "sum")
                        .font(.system(size: 17, weight: .semibold))
                }
            }

            Text("以销售利润 300 万元为分界：300 万以下按利润 × 5% ÷ 25%，300 万以上按利润 × 25% ÷ 25%，两档并列展示。")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
        .onChange(of: profitText) { _, v in store.setMisc("eitProfit", value: v) }
    }
}

private extension Array where Element == String {
    subscript(safe index: Int) -> String {
        indices.contains(index) ? self[index] : ""
    }
}
