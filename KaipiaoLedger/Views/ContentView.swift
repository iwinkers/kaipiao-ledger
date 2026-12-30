import SwiftUI
import AppKit

/// 侧边栏栏目（当前仅“公司信息”，结构上为后续栏目预留）。
enum NavItem: String, CaseIterable, Identifiable {
    case companies
    var id: String { rawValue }

    var title: String { "公司信息" }
    var symbol: String { "building.2" }
}

struct ContentView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var updater: AppUpdater
    @AppStorage("sidebarOpacity") private var sidebarOpacity = 0.0

    @State private var query = ""
    @State private var selection: UUID?
    @State private var navItem: NavItem? = .companies
    @State private var showAdd = false

    private var results: [Company] {
        store.search(query)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationTitle("")
                // 品牌/搜索/导航栏宽度固定：min=ideal=max，分隔条无法拖动改宽。
                .navigationSplitViewColumnWidth(min: 280, ideal: 280, max: 280)
        } content: {
            companyList
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
        } detail: {
            detail
        }
        .sheet(isPresented: $showAdd) {
            EditCompanyView(company: Company())
        }
        .sheet(isPresented: $store.showSettings) {
            AppSettingsView()
                .environmentObject(store)
                .environmentObject(updater)
        }
        .sheet(isPresented: $updater.presented) {
            UpdateView()
                .environmentObject(updater)
        }
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                ToastView(text: toast)
                    .padding(.bottom, 28)
            }
        }
        .onChange(of: store.companies) { _, _ in
            if let selection, store.company(id: selection) == nil {
                self.selection = nil
            }
        }
        .task {
            // 进入主界面后稍作延迟再静默检查，避免与解锁/数据加载争抢。
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            updater.silentCheckIfEnabled()
        }
    }

    // MARK: - 第一栏：品牌 / 搜索 / 栏目

    private var sidebar: some View {
        VStack(spacing: 0) {
            BrandHeader { store.showSettings = true }

            GlassSearchField(
                text: $query,
                prompt: "搜索名称 / 联系人 / 税号 / 账号"
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            List(selection: $navItem) {
                ForEach(NavItem.allCases) { item in
                    navRow(item)
                        .tag(Optional(item))
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            bottomBar
        }
        .background {
            ZStack {
                // 毛玻璃层不随不透明度衰减；实色板按滑杆叠加（0 纯玻璃，1 实底）。
                SidebarMaterial().allowsHitTesting(false)
                Color(nsColor: .windowBackgroundColor)
                    .opacity(sidebarOpacity)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
    }

    private func navRow(_ item: NavItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 22)
            Text(item.title)
                .font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 0)
            Text("\(store.companies.count)")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.secondary.opacity(0.16)))
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 14) {
                Button {
                    showAdd = true
                } label: {
                    Label("新增公司", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderless)
                .help("新增一家公司")

                Button {
                    lock()
                } label: {
                    Image(systemName: "lock")
                }
                .buttonStyle(.borderless)
                .help("立即锁定")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    // MARK: - 第二栏：公司列表

    private var companyList: some View {
        List(selection: $selection) {
            ForEach(results) { company in
                CompanyRow(company: company)
                    .tag(company.id)
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
        .navigationTitle("公司信息")
        .overlay {
            if results.isEmpty {
                if !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ContentUnavailableView(
                        "暂无公司",
                        systemImage: "building.2",
                        description: Text("点击左下角“新增公司”添加第一条记录。")
                    )
                }
            }
        }
    }

    // MARK: - 第三栏：详情

    @ViewBuilder
    private var detail: some View {
        if let id = selection, let company = store.company(id: id) {
            CompanyDetailView(company: company)
                .id(company.id)
        } else if !query.isEmpty && results.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            ContentUnavailableView(
                "选择一家公司",
                systemImage: "building.2",
                description: Text("共 \(store.companies.count) 家公司，可在上方搜索，或点击左下角“新增公司”。")
            )
        }
    }

    private func lock() {
        selection = nil
        store.lock()
        auth.reset()
    }
}

/// 公司列表行。
struct CompanyRow: View {
    let company: Company

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(company.name)
                    .font(.headline)
                    .lineLimit(1)
                if !company.aliases.isEmpty {
                    Text(company.aliases.joined(separator: "/"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("\(company.order)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 3)
    }

    private var subtitle: String {
        if let contact = company.contacts.first {
            return [contact.name, contact.phone].filter { !$0.isEmpty }.joined(separator: "  ")
        }
        if !company.taxNumber.isEmpty {
            return "税号 \(company.taxNumber)"
        }
        return "暂无联系人信息"
    }
}
