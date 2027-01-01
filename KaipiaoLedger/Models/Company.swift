import Foundation

/// 一条附加信息的类型，用于图标与分组展示。
enum ItemKind: String, Codable, CaseIterable, Identifiable {
    case bankAccount
    case email
    case credential
    case customs
    case tax
    case note
    case material
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bankAccount: return "银行账号"
        case .email: return "邮箱"
        case .credential: return "密码 / 凭据"
        case .customs: return "海关代码"
        case .tax: return "税号"
        case .note: return "备注"
        case .material: return "材料分类"
        case .other: return "其他"
        }
    }

    var symbol: String {
        switch self {
        case .bankAccount: return "creditcard"
        case .email: return "envelope"
        case .credential: return "key.fill"
        case .customs: return "globe.asia.australia"
        case .tax: return "building.columns"
        case .note: return "note.text"
        case .material: return "shippingbox"
        case .other: return "tag"
        }
    }
}

/// 联系人（一家公司可能有多名联系人）。
struct Contact: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var phone: String

    init(id: UUID = UUID(), name: String = "", phone: String = "") {
        self.id = id
        self.name = name
        self.phone = phone
    }
}

/// 银行账号、邮箱、海关代码、平台密码、备注等统一条目。
struct InfoItem: Identifiable, Codable, Equatable {
    var id: UUID
    var label: String
    var value: String
    var kind: ItemKind
    var secret: Bool

    init(id: UUID = UUID(),
         label: String = "",
         value: String = "",
         kind: ItemKind = .other,
         secret: Bool = false) {
        self.id = id
        self.label = label
        self.value = value
        self.kind = kind
        self.secret = secret
    }
}

/// 一家公司（对应原表中的一个序号，可能含别名与多行补充信息）。
struct Company: Identifiable, Codable, Equatable {
    var id: UUID
    var order: Int
    var name: String
    var aliases: [String]
    var taxNumber: String
    var taxPassword: String
    var personalTaxPassword: String
    var contacts: [Contact]
    var items: [InfoItem]
    /// 原始 Excel 行（A–I 九列），保证任何特殊内容都可追溯。
    var rawRows: [[String]]
    /// 创建 / 最后修改时间，用于 iCloud 按条目合并（旧数据解码为 nil 后补齐）。
    var createdAt: Date?
    var updatedAt: Date?

    init(id: UUID = UUID(),
         order: Int = 0,
         name: String = "",
         aliases: [String] = [],
         taxNumber: String = "",
         taxPassword: String = "",
         personalTaxPassword: String = "",
         contacts: [Contact] = [],
         items: [InfoItem] = [],
         rawRows: [[String]] = [],
         createdAt: Date? = nil,
         updatedAt: Date? = nil) {
        self.id = id
        self.order = order
        self.name = name
        self.aliases = aliases
        self.taxNumber = taxNumber
        self.taxPassword = taxPassword
        self.personalTaxPassword = personalTaxPassword
        self.contacts = contacts
        self.items = items
        self.rawRows = rawRows
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 合并时比较用的修订时间；缺失时间戳的历史记录视为最早。
    var revisionDate: Date {
        updatedAt ?? createdAt ?? .distantPast
    }
}

/// 单台设备上对某家公司的使用计数。同一设备只写自己的桶，合并时取最大值。
struct DeviceUsage: Codable, Equatable {
    var count: Int
    var lastUsedAt: Date?
}

/// 使用频率表：公司 UUID 字符串 -> (设备 ID -> 该设备计数)。
typealias UsageTable = [String: [String: DeviceUsage]]

/// seed.json / 加密 vault.dat 的外层结构。
struct LedgerPayload: Codable {
    var schemaVersion: Int
    var source: String?
    var companyCount: Int
    var companies: [Company]
    /// 按设备分桶的复制使用统计；旧版本数据解码为 nil（空）。
    var usage: UsageTable?
    /// 需跨设备同步的零散录入项（收入成本、交易配对、税费计算器），键为 AppStorage 键名，值为原始字符串；旧版本解码为 nil。
    var misc: [String: String]?
    /// 与 misc 各键对应的最后写入时间（epoch 秒），用于 LWW 合并：清空/新录入带最新时间戳即可覆盖旧值；旧版本解码为 nil。
    var miscTimes: [String: Double]?
}
