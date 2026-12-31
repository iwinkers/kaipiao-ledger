import SwiftUI

struct EditCompanyView: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Company
    private let isNew: Bool

    init(company: Company) {
        _draft = State(initialValue: company)
        self.isNew = company.name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack(spacing: 12) {
                        TextField("公司名称", text: $draft.name)
                        TextField("别名", text: aliasesText)
                    }
                } header: {
                    sectionHeader("基本信息")
                }

                Section {
                    ForEach($draft.contacts) { $contact in
                        HStack(spacing: 10) {
                            TextField("姓名", text: $contact.name)
                                .frame(width: 130)
                            TextField("手机号", text: $contact.phone)
                            Button(role: .destructive) {
                                removeContact(contact.id)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .help("删除该联系人")
                        }
                    }
                    Button {
                        draft.contacts.append(Contact())
                    } label: {
                        Label("添加联系人", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                } header: {
                    sectionHeader("联系人")
                }

                Section {
                    TextField("国税税号 / 统一社会信用代码", text: $draft.taxNumber)
                    TextField("国税密码", text: $draft.taxPassword)
                    TextField("个税密码", text: $draft.personalTaxPassword)
                } header: {
                    sectionHeader("税务信息")
                }

                Section {
                    ForEach($draft.items) { $item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                TextField("标签（如 瑞丰 / 邮箱 / 海关代码）", text: $item.label)
                                    .frame(minWidth: 220)
                                Picker("类型", selection: $item.kind) {
                                    ForEach(ItemKind.allCases) { kind in
                                        Text(kind.title).tag(kind)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 140)

                                Toggle("密码", isOn: $item.secret)
                                    .toggleStyle(.checkbox)
                                    .help("开启后默认掩码显示")

                                Button(role: .destructive) {
                                    removeItem(item.id)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                }
                                .buttonStyle(.borderless)
                                .help("删除该条目")
                            }
                            TextField("内容", text: $item.value, axis: .vertical)
                                .lineLimit(1...5)
                        }
                        .padding(.vertical, 4)
                        .onChange(of: item.kind) { _, kind in
                            if kind == .credential {
                                item.secret = true
                            }
                        }
                    }
                    Button {
                        draft.items.append(InfoItem())
                    } label: {
                        Label("添加条目", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                } header: {
                    sectionHeader("账号 · 海关代码 · 邮箱 · 备注等")
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "添加" : "保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 680)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
    }

    private var aliasesText: Binding<String> {
        Binding(
            get: { draft.aliases.joined(separator: "，") },
            set: { newValue in
                draft.aliases = newValue
                    .components(separatedBy: CharacterSet(charactersIn: ",，、"))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
        )
    }

    private func removeContact(_ id: UUID) {
        draft.contacts.removeAll { $0.id == id }
    }

    private func removeItem(_ id: UUID) {
        draft.items.removeAll { $0.id == id }
    }

    private func save() {
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.taxNumber = draft.taxNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.taxPassword = draft.taxPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.personalTaxPassword = draft.personalTaxPassword.trimmingCharacters(in: .whitespacesAndNewlines)

        draft.contacts = draft.contacts.filter {
            !$0.name.trimmingCharacters(in: .whitespaces).isEmpty
                || !$0.phone.trimmingCharacters(in: .whitespaces).isEmpty
        }.map { contact in
            var c = contact
            c.name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
            c.phone = c.phone.trimmingCharacters(in: .whitespacesAndNewlines)
            return c
        }

        draft.items = draft.items.filter {
            !$0.label.trimmingCharacters(in: .whitespaces).isEmpty
                || !$0.value.trimmingCharacters(in: .whitespaces).isEmpty
        }.map { item in
            var i = item
            i.label = i.label.trimmingCharacters(in: .whitespacesAndNewlines)
            i.value = i.value.trimmingCharacters(in: .whitespacesAndNewlines)
            return i
        }

        store.upsert(draft)
        dismiss()
    }
}
