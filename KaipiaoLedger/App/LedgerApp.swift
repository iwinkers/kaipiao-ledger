import SwiftUI

@main
struct LedgerApp: App {
    @StateObject private var store = DataStore()
    @StateObject private var auth = AuthManager()
    @StateObject private var updater = AppUpdater()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(auth)
                .environmentObject(updater)
                .frame(minWidth: 980, minHeight: 640)
        }
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
    }
}

struct RootView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var auth: AuthManager
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if auth.authenticated && !store.isLocked {
                ContentView()
                    .transition(.opacity.combined(with: .scale(scale: 0.995)))
            } else {
                LockView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: auth.authenticated)
        .onChange(of: auth.authenticated) { _, authenticated in
            if authenticated {
                store.unlock()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // 退到后台 / 非活跃时先把防抖中的录入落盘，避免丢失。
            if phase == .inactive || phase == .background {
                store.flushPersist()
            }
            // 回到前台且已解锁、已开启同步时，补拉一次云端变更。
            if phase == .active,
               auth.authenticated,
               !store.isLocked,
               store.cloud.enabled {
                Task { await store.syncNow() }
            }
        }
        .onAppear {
            #if DEBUG
            // 仅 Debug：带 -uiTestUnlock 启动时跳过系统验证，便于自动化检查界面。
            if ProcessInfo.processInfo.arguments.contains("-uiTestUnlock") {
                auth.authenticated = true
                return
            }
            #endif
            // 处于 8/24 小时免密宽限期时直接放行；否则停留在锁屏等待验证。
            auth.tryGraceUnlock()
        }
    }
}

/// 底部轻提示（复制成功等）。
struct ToastView: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(text)
                .font(.callout)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    }
}
