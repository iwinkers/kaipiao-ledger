import SwiftUI
import AppKit

/// 侧边栏栏目（公司台账 / 收入与成本 / 交易信息配对 / 计提税费计算器）。
enum NavItem: String, CaseIterable, Identifiable {
    case companies
    case revenueCost
    case fabric
    case taxCalc

    var id: String { rawValue }

    var title: String {
        switch self {
        case .companies: return "公司信息"
        case .revenueCost: return "收入与成本"
        case .fabric: return "交易信息"
        case .taxCalc: return "税费计算器"
        }
    }

    var symbol: String {
        switch self {
        case .companies: return "building.2"
        case .revenueCost: return "briefcase"
        case .fabric: return "arrow.left.arrow.right"
        case .taxCalc: return "sum"
        }
    }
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
    /// 搜索 + 频率排序结果缓存，仅在 query / 公司列表 / 使用统计变化时重算。
    @State private var cachedResults: [Company] = []
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme

    private var results: [Company] { cachedResults }

    private func recomputeResults() {
        // 列表按复制使用频率排序（无使用记录时回退原始序号）。
        cachedResults = store.frequencyOrdered(store.search(query))
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationTitle("")
                .navigationSplitViewColumnWidth(min: 246, ideal: 246, max: 246)
        } content: {
            if navItem == .taxCalc {
                TaxCalculatorView()
            } else if navItem == .revenueCost {
                RevenueCostView()
            } else if navItem == .fabric {
                FabricPairingView()
            } else {
                companyList
                    .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
            }
        } detail: {
            if navItem == .taxCalc || navItem == .revenueCost || navItem == .fabric {
                // 工具页无需第三栏：压成零宽占位，避免空列占宽。
                Color.clear
                    .navigationSplitViewColumnWidth(min: 0, ideal: 0, max: 0)
            } else {
                detail
            }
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
        .onAppear {
            NSApp.windows.forEach { $0.title = "" }
            recomputeResults()
        }
        .onChange(of: navItem) { _, _ in NSApp.windows.forEach { $0.title = "" } }
        .onChange(of: query) { _, _ in recomputeResults() }
        .onChange(of: store.companies) { _, _ in
            if let selection, store.company(id: selection) == nil {
                self.selection = nil
            }
            recomputeResults()
        }
        .onChange(of: store.usage) { _, _ in recomputeResults() }
        .task {
            // 进入主界面后稍作延迟再静默检查，避免与解锁/数据加载争抢。
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            updater.silentCheckIfEnabled()
        }
    }

    // MARK: - 第一栏：品牌 / 搜索 / 栏目

    private var sidebar: some View {
        VStack(spacing: 0) {
            BrandHeader(onTapIcon: { store.showSettings = true }, onLock: { lock() })

            GlassSearchField(
                text: $query,
                prompt: "搜索名称 / 联系人 / 税号"
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            VStack(spacing: 2) {
                ForEach(NavItem.allCases) { item in
                    navRow(item)
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
        let selected = navItem == item
        let active = controlActiveState == .key
        let iconColor: Color = selected ? (active ? .white : .accentColor) : .accentColor
        return Button {
            navItem = item
        } label: {
            HStack(spacing: 9) {
                Image(systemName: item.symbol)
                    .font(.system(size: 15))
                    .frame(width: 22)
                    .foregroundStyle(iconColor)
                Text(item.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected && active ? .white : .primary)
                Spacer(minLength: 6)
                if item == .companies {
                    Text("\(store.companies.count)")
                        .font(.system(size: 12.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.16)))
                }
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            selected
                ? (colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
                : .clear,
            in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 第二栏：公司列表

    private var companyList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("公司信息")
                    .font(.system(size: 30, weight: .bold))
                Spacer(minLength: 0)
                Button {
                    showAdd = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.borderless)
                .help("新增一家公司")
            }
            .padding(.horizontal, 20)
            .padding(.top, -5)
            .padding(.bottom, 12)

            List(selection: $selection) {
                ForEach(results) { company in
                    CompanyRow(company: company)
                        .tag(company.id)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
        .navigationTitle("")
        .overlay {
            if results.isEmpty {
                if !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ContentUnavailableView(
                        "暂无公司",
                        systemImage: "building.2",
                        description: Text("点击「公司信息」标题旁的 + 添加第一条记录。")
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
                description: Text("共 \(store.companies.count) 家公司，可在上方搜索，或点击标题旁的 + 新增公司。")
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
        // 列表只显示公司名称；联系人、电话、税号等在详情页查看，且仍可被搜索命中。
        Text(company.name)
            .font(.system(size: 17, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 7)
    }
}
