import SwiftUI

/// 金额 / 数量录入框的字符清洗：只保留数字、小数点、千分位逗号；负号仅允许出现在开头。
/// 其余字母、中文、空格与符号全部剔除；多个小数点只保留第一个。
enum AmountInput {
    /// 清洗原始文本，返回可入库的合法金额串。
    static func sanitize(_ raw: String, allowNegative: Bool = true) -> String {
        var out = ""
        var sawDot = false
        for ch in raw {
            if ch.isNumber {
                out.append(ch)
            } else if ch == "." {
                if !sawDot {
                    sawDot = true
                    out.append(ch)
                }
            } else if ch == "," {
                out.append(ch)
            } else if ch == "-", allowNegative, out.isEmpty {
                out.append(ch)
            }
        }
        return out
    }

    /// 把普通 Binding 包成录入即清洗的 Binding；合法字符原样保留，非法字符在写入时剔除。
    static func binding(_ binding: Binding<String>, allowNegative: Bool = true) -> Binding<String> {
        Binding(
            get: { binding.wrappedValue },
            set: { binding.wrappedValue = sanitize($0, allowNegative: allowNegative) }
        )
    }
}
