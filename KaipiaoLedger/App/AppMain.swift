import AppKit

// 纯 AppKit 手动入口：自建主窗口（对齐少年先生的电台 / 应用搭），避开 SwiftUI WindowGroup
// 事后设置标题栏、工具栏属性被 SwiftUI 渲染层覆盖、顶部标题栏区域与下方内容出现色差的问题。
@main
enum AppMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}
