import AppKit
import XCTest

private let todoBundleID = "com.insight.to-do-block"

extension XCTestCase {
    /// 同一标识的已运行实例可能被直接激活，启动参数只有在新进程中才生效。
    @MainActor
    func makeIsolatedTodoApp(arguments: [String] = []) throws -> XCUIApplication {
        let deadline = Date().addingTimeInterval(10)
        while !NSRunningApplication.runningApplications(withBundleIdentifier: todoBundleID).isEmpty {
            try XCTSkipIf(Date() >= deadline, "请先退出正在使用的 ToDo Block，再运行界面测试")
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let app = XCUIApplication()
        app.launchArguments = ["-UITestRecoveryState", "none"] + arguments + ["-UITestInMemoryStore"]
        addTeardownBlock { @MainActor in app.terminate() }
        return app
    }
}

extension XCUIApplication {
    /// XCUITest 可能在后台启动应用，进程已就绪却没有创建 SwiftUI 窗口。
    /// 对被测实例重发打开事件，保留启动参数，避免启动另一份同名应用。
    @MainActor
    func todoMainWindow() -> XCUIElement {
        for _ in 0..<2 {
            if windows.firstMatch.waitForExistence(timeout: 3) { break }
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: todoBundleID)
            guard running.count == 1, let url = running.first?.bundleURL,
                  launchArguments.contains("-UITestInMemoryStore"),
                  launchArguments.contains("-UITestRecoveryState")
            else { break }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.arguments = launchArguments
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        }
        return windows["待办"].exists ? windows["待办"] : windows.firstMatch
    }
}
