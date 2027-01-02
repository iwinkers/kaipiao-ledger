import SwiftUI

/// 计提税费计算结果。
struct TaxCalcResult {
    /// 增值税应纳税额（销项 − 进项 − 上月留抵）。
    var taxable: Double
    /// 税负率（应纳税额 / 产品销售收入）。
    var rate: Double
    /// 城建税（减半后，元）。
    var cityTax: Double
    /// 教育费附加（减半后，元）。
    var education: Double
    /// 地方教育附加（减半后，元）。
    var localEducation: Double

    static let zero = TaxCalcResult(taxable: 0, rate: 0, cityTax: 0, education: 0, localEducation: 0)
}

/// 计提税费计算器：口径与《计提税费计算公式》工作表一致。
///
/// 应纳税额 = 销项税额 − 进项税额 − 上月留抵（留抵按表内口径填负数）。
/// 城建 7%、教附 3%、地附 2%；先按税率四舍五入到分，再减半并截断到分（四舍不五入）。
enum TaxCalculator {
    /// 四舍五入到分。
    static func round2(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    /// 向零截断到分（四舍不五入）。
    static func trunc2(_ value: Double) -> Double {
        Darwin.trunc(value * 100) / 100
    }

    static func parse(_ text: String) -> Double {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned) else { return 0 }
        return value
    }

    static func calculate(outputVAT: Double,
                          inputVAT: Double,
                          sales: Double,
                          retainedCredit: Double) -> TaxCalcResult {
        let taxable = outputVAT - inputVAT - retainedCredit
        guard taxable > 0 else {
            return TaxCalcResult(taxable: max(taxable, 0), rate: 0, cityTax: 0, education: 0, localEducation: 0)
        }

        let cityFull = round2(taxable * 0.07)
        let eduFull = round2(taxable * 0.03)
        let localFull = round2(taxable * 0.02)

        let rate = sales > 0 ? taxable / sales : 0

        return TaxCalcResult(
            taxable: taxable,
            rate: rate,
            cityTax: trunc2(cityFull / 2),
            education: trunc2(eduFull / 2),
            localEducation: trunc2(localFull / 2)
        )
    }
}

/// 计提税费计算器页面。
struct TaxCalculatorView: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage("taxCalcOutputVAT") private var outputVATText = ""
    @AppStorage("taxCalcInputVAT") private var inputVATText = ""
    @AppStorage("taxCalcSales") private var salesText = ""
    @AppStorage("taxCalcRetained") private var retainedText = ""

    private var result: TaxCalcResult {
        TaxCalculator.calculate(
            outputVAT: TaxCalculator.parse(outputVATText),
            inputVAT: TaxCalculator.parse(inputVATText),
            sales: TaxCalculator.parse(salesText),
            retainedCredit: TaxCalculator.parse(retainedText)
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("计提税费计算器")
                    .font(.system(size: 30, weight: .bold))

                HStack(alignment: .top, spacing: 16) {
                    inputCard
                    resultCard
                }

                Text("城建税 7%、教育费附加 3%、地方教育附加 2%；均按减半征收，先四舍五入到分，再减半并截断到分。应纳税额为负或为零时不计提附加税费。")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                Divider()

                StampTaxView()

                Divider()

                EnterpriseIncomeTaxView()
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
        .onChange(of: outputVATText) { _, v in store.setMisc("taxCalcOutputVAT", value: v) }
        .onChange(of: inputVATText) { _, v in store.setMisc("taxCalcInputVAT", value: v) }
        .onChange(of: salesText) { _, v in store.setMisc("taxCalcSales", value: v) }
        .onChange(of: retainedText) { _, v in store.setMisc("taxCalcRetained", value: v) }
    }

    // MARK: - 输入

    private var inputCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                calcField(icon: "arrow.up.circle", label: "销项税额", text: $outputVATText, placeholder: "本月销项税额")
                calcField(icon: "arrow.down.circle", label: "进项税额", text: $inputVATText, placeholder: "本月进项税额")
                calcField(icon: "banknote", label: "产品销售收入", text: $salesText, placeholder: "本月产品销售收入")
                calcField(icon: "bookmark", label: "上月留抵", text: $retainedText, placeholder: "留抵填负数，如 -5000")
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

    private func calcField(icon: String, label: String, text: Binding<String>, placeholder: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(label)
                .font(.system(size: 16))
                .frame(width: 116, alignment: .leading)
            TextField(placeholder, text: AmountInput.binding(text))
                .font(.system(size: 16))
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 30)
        }
    }

    // MARK: - 结果

    private var resultCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "banknote.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                    Text("应纳税额")
                        .font(.system(size: 16))
                    Spacer()
                    Text(money(result.taxable))
                        .font(.system(size: 18, weight: .semibold))
                        .monospacedDigit()
                }
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "percent")
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                    Text("税负率")
                        .font(.system(size: 16))
                    Spacer()
                    Text(rateText(result.rate))
                        .font(.system(size: 16))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Divider()

                resultRow(icon: "building.columns", label: "城建税（7%）", amount: result.cityTax)
                resultRow(icon: "graduationcap.fill", label: "教育费附加（3%）", amount: result.education)
                resultRow(icon: "book.fill", label: "地方教育附加（2%）", amount: result.localEducation)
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

    private func resultRow(icon: String, label: String, amount: Double) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(label)
                .font(.system(size: 16))
            Spacer()
            Text(money(amount))
                .font(.system(size: 18, weight: .semibold))
                .monospacedDigit()
                .textSelection(.enabled)
        }
    }

    // MARK: - 格式化

    private func money(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private func rateText(_ rate: Double) -> String {
        String(format: "%.2f%%", rate * 100)
    }
}
