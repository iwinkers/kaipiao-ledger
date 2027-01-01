import AppKit
import SwiftUI

/// 纯 AppKit 应用入口：持有三个状态对象，并自建主窗口（标题栏透明、原生工具栏、
/// 整窗窗口底色），使标题栏 / 工具栏区域与下方内容背景完全同色。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSToolbarDelegate {
    let store = DataStore()
    let auth = AuthManager()
    let updater = AppUpdater()

    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        buildMainMenu()
        buildMainWindow()
        observeLifecycle()
    }

    /// 普通文档型应用：关闭主窗口后直接退出。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// 退出前把防抖中的录入落盘，避免丢失。
    func applicationWillTerminate(_ notification: Notification) {
        store.flushPersist()
    }

    // MARK: - 主窗口

    private func buildMainWindow() {
        let root = RootView()
            .environmentObject(store)
            .environmentObject(auth)
            .environmentObject(updater)
            .frame(minWidth: 1350, minHeight: 640)
        let host = NSHostingController(rootView: root)
        let w = NSWindow(contentViewController: host)
        w.title = ""
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.titleVisibility = .visible
        w.titlebarAppearsTransparent = true
        w.toolbarStyle = .unified
        w.isOpaque = true
        w.backgroundColor = .windowBackgroundColor

        // 常驻原生工具栏骨架：固定标题栏高度，提供系统原生的侧边栏开关；
        // 工具栏不铺独立背景，透出下方窗口底色，避免顶部一条浅色材质。
        let toolbar = NSToolbar(identifier: "MainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        w.toolbar = toolbar

        w.minSize = NSSize(width: 1350, height: 640)
        w.setContentSize(NSSize(width: 1180, height: 760))
        w.center()
        mainWindow = w
        w.makeKeyAndOrderFront(nil)
    }

    // MARK: - 生命周期通知（替代 SwiftUI scenePhase）

    private func observeLifecycle() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.flushPersist() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.flushPersist() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            MainActor.assumeIsolated {
                guard self.auth.authenticated,
                      !self.store.isLocked,
                      self.store.cloud.enabled else { return }
                Task { await self.store.syncNow() }
            }
        }
    }

    // MARK: - 工具栏

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .flexibleSpace]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .flexibleSpace]
    }

    // MARK: - 菜单

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App 菜单
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "关于 少年先生的会计助手", action: #selector(showAbout), keyEquivalent: ""))
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "退出少年先生的会计助手", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // 文件菜单
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // 编辑菜单（输入框复制 / 粘贴 / 全选等标准命令）
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // 窗口菜单
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "缩放", action: #selector(NSWindow.zoom(_:)), keyEquivalent: ""))
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        // 帮助菜单
        let helpItem = NSMenuItem()
        helpItem.submenu = NSMenu(title: "帮助")
        mainMenu.addItem(helpItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func showAbout() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "少年先生的会计助手"
        ])
    }

    @objc private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        store.showSettings = true
    }
}
