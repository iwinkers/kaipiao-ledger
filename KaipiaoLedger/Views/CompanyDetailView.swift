import SwiftUI

struct CompanyDetailView: View {
    let company: Company

    @EnvironmentObject private var store: DataStore
    @State private var showEdit = false
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 16) {
                header
                GroupBox {
                    VStack(alignment: .leading, spacing: 18) {
                        if !company.contacts.isEmpty {
                            section(title: "联系人", symbol: "person.2.fill") {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(company.contacts) { contact in
                                        HStack(spacing: 12) {
                                            Image(systemName: "person.crop.circle.fill")
                                                .foregroundStyle(.secondary)
                                                .frame(width: 20)
                                            Text(contact.name.isEmpty ? "未命名" : contact.name)
                                                .frame(width: 96, alignment: .leading)
                                                .font(.system(size: 15, weight: .medium))
                                            Text(contact.phone)
                                                .font(.system(size: 15).monospacedDigit())
                                                .textSelection(.enabled)
                                            Spacer()
                                            CopyIconButton(value: contact.phone,
                                                           hint: "手机号已复制",
                                                           companyID: company.id)
                                        }
                                    }
                                }
                            }
                        }

                        if hasTaxSection {
                            section(title: "税务信息", symbol: "building.columns.fill") {
                                VStack(alignment: .leading, spacing: 12) {
                                    if !company.taxNumber.isEmpty {
                                        InfoRow(icon: "building.columns",
                                                label: "国税税号 / 统一社会信用代码",
                                                value: company.taxNumber,
                                                companyID: company.id)
                                    }
                                    if !company.taxPassword.isEmpty {
                                        InfoRow(icon: "key",
                                                label: "国税密码",
                                                value: company.taxPassword,
                                                secret: true,
                                                companyID: company.id)
                                    }
                                    if !company.personalTaxPassword.isEmpty {
                                        InfoRow(icon: "key.fill",
                                                label: "个税密码",
                                                value: company.personalTaxPassword,
                                                secret: true,
                                                companyID: company.id)
                                    }
                                }
                            }
                        }

                        if !materialItems.isEmpty {
                            section(title: "材料分类", symbol: "shippingbox.fill") {
                                VStack(alignment: .leading, spacing: 12) {
                                    ForEach(materialItems) { item in
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(item.label.isEmpty ? item.kind.title : item.label)
                                                .font(.system(size: 15, weight: .bold))
                                                .foregroundStyle(.primary)
                                            Text(item.value)
                                                .font(.system(size: 14))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(4)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .textSelection(.enabled)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }

                        if !otherItems.isEmpty {
                            section(title: "账号 · 备注 · 其他", symbol: "creditcard.fill") {
                                VStack(alignment: .leading, spacing: 12) {
                                    ForEach(otherItems) { item in
                                        InfoRow(
                                            icon: item.kind.symbol,
                                            label: item.label.isEmpty ? item.kind.title : item.label,
                                            value: item.value,
                                            secret: item.secret,
                                            companyID: company.id
                                        )
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                }
                .padding(.top, -5)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
                .frame(maxWidth: 560, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $showEdit) {
            EditCompanyView(company: company)
        }
        .confirmationDialog(
            "确定删除「\(company.name)」？",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("删除该公司", role: .destructive) {
                store.delete(id: company.id)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("其全部联系人、账号、密码与备注将从加密台账中删除，此操作不可撤销。")
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 10) {
            Spacer()
            Button {
                showEdit = true
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help("编辑")
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help("删除")
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .center) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(company.name)
                    .font(.system(size: 30, weight: .bold))
                    .lineLimit(1)
                ForEach(company.aliases, id: \.self) { alias in
                    Text(alias)
                        .font(.subheadline)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var hasTaxSection: Bool {
        !company.taxNumber.isEmpty || !company.taxPassword.isEmpty || !company.personalTaxPassword.isEmpty
    }

    /// 材料分类条目单独成组；其余条目归账号 · 备注 · 其他。
    private var materialItems: [InfoItem] {
        company.items.filter { $0.kind == .material }
    }

    private var otherItems: [InfoItem] {
        company.items.filter { $0.kind != .material }
    }

    // MARK: - 分区

    private func section<Content: View>(title: String, symbol: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.system(size: 16, weight: .semibold))
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

}

// MARK: - 信息行

struct InfoRow: View {
    let icon: String
    let label: String
    let value: String
    var secret: Bool = false
    var companyID: UUID? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                SecretValueText(value: value, secret: secret)
            }

            Spacer(minLength: 8)

            CopyIconButton(value: value, companyID: companyID)
        }
    }
}

/// 密码默认掩码，可切换显示；普通值可选择文本。
struct SecretValueText: View {
    let value: String
    let secret: Bool

    @State private var revealed = false

    var body: some View {
        HStack(spacing: 6) {
            Text(display)
                .font(.system(size: 15))
                .textSelection(.enabled)
            if secret {
                Button {
                    revealed.toggle()
                } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                        .font(.system(size: 12))
                }
                .buttonStyle(.borderless)
                .help(revealed ? "隐藏" : "显示")
            }
        }
    }

    private var display: String {
        if secret && !revealed {
            return "••••••••"
        }
        return value
    }
}

/// 复制按钮，带短暂打勾反馈；复制动作统一走 DataStore 的 toast。
struct CopyIconButton: View {
    let value: String
    var hint: String = "已复制"
    var companyID: UUID? = nil

    @EnvironmentObject private var store: DataStore
    @State private var done = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button {
            store.copy(value, hint: hint, companyID: companyID)
            resetTask?.cancel()
            withAnimation(.easeOut(duration: 0.15)) { done = true }
            resetTask = Task {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                await MainActor.run {
                    withAnimation(.easeIn(duration: 0.2)) { done = false }
                }
            }
        } label: {
            Image(systemName: done ? "checkmark" : "doc.on.doc")
                .foregroundStyle(done ? .green : .secondary)
                .frame(width: 18)
        }
        .buttonStyle(.borderless)
        .help("复制")
        .disabled(value.isEmpty)
        .onDisappear { resetTask?.cancel() }
    }
}
