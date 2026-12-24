import AppKit
import Carbon.HIToolbox
import XCTest

let todoBundleID = "com.insight.to-do-block.desktop-tests"
private let urlForTestHost = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("todo block.app", isDirectory: true)
@MainActor private let launchedApps = NSMapTable<XCUIApplication, NSRunningApplication>.weakToStrongObjects()

private enum DesktopTestError: Error { case existingTodoInstance, wrongHost }

extension XCTestCase {
    /// 系统可能在 XCTest 操作返回后才发布新的按键状态或辅助功能快照。
    @MainActor
    func waitForDesktopState<Value: Equatable>(
        _ name: String, whilePending: (Value) -> Bool, read: () -> Value
    ) -> Value {
        let first = read()
        guard whilePending(first) else { return first }
        let start = ProcessInfo.processInfo.systemUptime
        var current: Value
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            current = read()
        } while whilePending(current) && ProcessInfo.processInfo.systemUptime - start < 3
        print("\(name) \(first) -> \(current), elapsed \(ProcessInfo.processInfo.systemUptime - start)s")
        return current
    }

    /// 同一标识的已运行实例可能被直接激活，启动参数只有在新进程中才生效。
    @MainActor
    func makeIsolatedTodoApp(
        seedRecovery: Bool = false, arguments: [String] = []
    ) throws -> XCUIApplication {
        let deadline = Date().addingTimeInterval(10)
        while !NSRunningApplication.runningApplications(withBundleIdentifier: todoBundleID).isEmpty {
            guard Date() < deadline else { throw DesktopTestError.existingTodoInstance }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        let url = urlForTestHost
        guard Bundle(url: url)?.bundleIdentifier == todoBundleID else { throw DesktopTestError.wrongHost }
        let app = XCUIApplication(url: url)
        app.launchArguments = ["-UITestRecoveryState", seedRecovery ? "seeded" : "none"] + arguments + ["-UITestInMemoryStore"]
        addTeardownBlock { @MainActor in
            launchedApps.removeObject(forKey: app)
            app.terminate()
        }
        return app
    }
}

extension XCUIApplication {
    enum Key {
        case a, c, x, z, seven, escape, tab, delete, `return`, upArrow, downArrow

        var code: CGKeyCode {
            let value = switch self {
            case .a: kVK_ANSI_A
            case .c: kVK_ANSI_C
            case .x: kVK_ANSI_X
            case .z: kVK_ANSI_Z
            case .seven: kVK_ANSI_7
            case .escape: kVK_Escape
            case .tab: kVK_Tab
            case .delete: kVK_Delete
            case .return: kVK_Return
            case .upArrow: kVK_UpArrow
            case .downArrow: kVK_DownArrow
            }
            return CGKeyCode(value)
        }
    }

    @MainActor
    func launchIsolated() throws {
        launch()
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: todoBundleID)
        guard running.count == 1, let target = running.first,
              target.bundleURL?.resolvingSymlinksInPath() == urlForTestHost.resolvingSymlinksInPath()
        else { throw DesktopTestError.wrongHost }
        launchedApps.setObject(target, forKey: self)
    }

    @MainActor
    private var testProcess: NSRunningApplication? {
        guard let target = launchedApps.object(forKey: self), !target.isTerminated,
              launchArguments.contains("-UITestInMemoryStore"),
              launchArguments.contains("-UITestRecoveryState")
        else { return nil }
        return target
    }

    /// XCTest 的文字合成会让 testmanagerd 管理输入源。用虚拟键码触发真实的按键处理。
    @MainActor
    func sendKey(
        _ key: Key, _ flags: CGEventFlags = [], inPanel panel: XCUIElement? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let target = testProcess,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: key.code, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key.code, keyDown: false)
        else {
            XCTFail("无法为隔离的待办实例发送按键", file: file, line: line)
            return
        }
        down.flags = flags
        up.flags = flags
        if let panel {
            // 系统文件面板由独立进程托管。仅在确认面板和前台应用后，交给系统路由 Esc。
            guard key == .escape, flags.isEmpty, panel.exists, target.isActive else {
                XCTFail("文件面板未在前台，不能发送 Esc", file: file, line: line)
                return
            }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        } else {
            down.postToPid(target.processIdentifier)
            up.postToPid(target.processIdentifier)
        }
        // 等待应用处理按键，避免后续 AX 查询读到上一次布局。
        _ = windows.firstMatch.exists
    }

    /// XCUITest 可能在后台启动应用，进程已就绪却没有创建 SwiftUI 窗口。
    /// 对被测实例重发打开事件，保留启动参数，避免启动另一份同名应用。
    @MainActor
    func todoMainWindow(requiringRows: Bool = false) -> XCUIElement {
        let main = windows.matching(NSPredicate(
            format: "identifier == %@ OR title == %@", "mainWindow", "待办"
        )).firstMatch
        for attempt in 0...2 {
            if main.waitForExistence(timeout: 2) {
                if !requiringRows { return main }
                let row = main.descendants(matching: .textView).matching(identifier: "todo-title").firstMatch
                if row.waitForExistence(timeout: 2) { return main }
                if main.exists { break }
            }
            guard attempt < 2 else { break }
            guard let url = testProcess?.bundleURL else { break }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.arguments = launchArguments
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        }
        return main
    }
}
