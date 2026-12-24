//
//  CopyMarkdownFeedbackLoopUITests.swift
//  todo blockUITests
//
//  反馈回路：复现「多选 todo 后 Cmd+C 复制 Markdown 无反应」。
//  bug 修复前这些测试应保持红色，修复后变绿。
//
//  数据安全：测试以 -UITestInMemoryStore 启动 app（见 todo_blockApp.swift），
//  使用内存 SwiftData 容器，不读写用户真实数据。
//  注意：测试进程会清空并读取系统剪贴板（NSPasteboard.general）。
//

import AppKit
import XCTest

final class CopyMarkdownFeedbackLoopUITests: XCTestCase {

    private var app: XCUIApplication!

    @MainActor
    private func launchCopyFixture() throws {
        app = try makeIsolatedTodoApp(arguments: ["-UITestSeedCopyMarkdown"])
        NSPasteboard.general.clearContents()
        addTeardownBlock { @MainActor in NSPasteboard.general.clearContents() }
        app.launch()
    }

    // MARK: - 场景 1：Shift 点击多选 → Cmd+C

    /// 静态调查已确认：Shift 点击多选后 first responder 仍是标题 text view
    /// 且文字选区为空，commandAvailability(.copy) 返回 .unavailable。
    /// 期望（修复后）：剪贴板写入包含三条 todo 的 Markdown checklist。
    @MainActor
    func testShiftClickMultiSelectThenCopyWritesMarkdown() throws {
        try launchCopyFixture()
        let titles = seededTitles()
        let first = titles.element(boundBy: 0)
        let third = titles.element(boundBy: 2)

        first.click()
        shiftClick(third)

        XCTAssertTrue(
            selectionCountBadge("已选 3 项").waitForExistence(timeout: 3),
            "Shift 点击后未形成 3 项多选，测试前置条件不成立"
        )

        let menuState = inspectCopyMenuItem()
        app.sendKey(.c, .maskCommand)
        let clipboard = waitForPasteboardString(timeout: 2)

        assertClipboardContainsMarkdown(
            clipboard,
            scenario: "Shift 点击多选",
            copyMenuItemState: menuState
        )
    }

    // MARK: - 场景 2：从标题文字起手拖选（路径 A）→ Cmd+C

    /// 未解之谜：该路径会把 first responder 移交给行（ TodoEditorRowView ），
    /// 理论上不命中 activeTextView 门控，但用户实测复制仍失败。
    /// 本测试用于暴露第三个断点（菜单 disabled 状态过期 / perform 早退）。
    @MainActor
    func testDragFromTitleMultiSelectThenCopyWritesMarkdown() throws {
        try launchCopyFixture()
        let titles = seededTitles()
        let first = titles.element(boundBy: 0)
        let third = titles.element(boundBy: 2)

        first.click(forDuration: 0.8, thenDragTo: third)

        XCTAssertTrue(
            selectionCountBadge("已选 3 项").waitForExistence(timeout: 3),
            "从标题拖选后未形成 3 项多选，测试前置条件不成立"
        )

        // 先按 Cmd+C（模拟真人操作：拖选完直接复制，不会先点开菜单），
        // 再读菜单状态做诊断，避免开菜单/Escape 改变 first responder 干扰复现。
        app.sendKey(.c, .maskCommand)
        let clipboard = waitForPasteboardString(timeout: 2)
        let menuState = inspectCopyMenuItem()

        assertClipboardContainsMarkdown(
            clipboard,
            scenario: "标题起手拖选（路径 A）",
            copyMenuItemState: menuState
        )
    }

    // MARK: - 数据准备

    @MainActor
    private func seededTitles() -> XCUIElementQuery {
        let titles = app.todoMainWindow().descendants(matching: .textView)
            .matching(identifier: "todo-title")

        XCTAssertTrue(titles.element(boundBy: 2).waitForExistence(timeout: 5))
        XCTAssertEqual(titles.count, 3)
        XCTAssertEqual(titles.element(boundBy: 0).value as? String, "Alpha")
        XCTAssertEqual(titles.element(boundBy: 1).value as? String, "Beta")
        XCTAssertEqual(titles.element(boundBy: 2).value as? String, "Gamma")
        return titles
    }

    @MainActor
    private func selectionCountBadge(_ title: String) -> XCUIElement {
        app.todoMainWindow().staticTexts[title]
    }

    // MARK: - 场景 3 诊断：读取「复制」菜单项 enabled 状态

    /// 打开编辑菜单读取「复制」项是否可用，随后关闭菜单。
    /// 用于区分「菜单项被禁用（Cmd+C 根本没派发）」和「perform 执行了但没写剪贴板」。
    @MainActor
    private func inspectCopyMenuItem() -> String {
        let menuBarItem = ["编辑", "Edit"]
            .map { app.menuBars.menuBarItems[$0] }
            .first { $0.exists }
        guard let menuBarItem else {
            return "未找到编辑菜单"
        }
        menuBarItem.click()

        let copyItem = app.menuItems["复制"]
        let exists = copyItem.waitForExistence(timeout: 3)
        let state = exists
            ? "复制菜单项存在，isEnabled=\(copyItem.isEnabled)"
            : "复制菜单项不存在"

        // 关闭菜单，把焦点还给主窗口。
        app.sendKey(.escape)
        usleep(200_000)
        return state
    }

    // MARK: - 断言

    private func assertClipboardContainsMarkdown(
        _ clipboard: String?,
        scenario: String,
        copyMenuItemState: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let diagnostics = """
            场景：\(scenario)
            菜单诊断：\(copyMenuItemState)
            剪贴板实际内容：\(clipboard.map { "\"\($0)\"" } ?? "<空>")
            """
        guard let clipboard else {
            XCTFail(
                "Cmd+C 后剪贴板仍为空（bug 复现）。\n\(diagnostics)",
                file: file,
                line: line
            )
            return
        }
        XCTAssertTrue(
            clipboard.contains("- [ ] Alpha")
                && clipboard.contains("- [ ] Beta")
                && clipboard.contains("- [ ] Gamma"),
            "剪贴板内容不是三条 todo 的 Markdown checklist。\n\(diagnostics)",
            file: file,
            line: line
        )
    }

    // MARK: - 底层交互

    /// XCUITest 没有 modifier+click API，用 CGEvent 合成 Shift+点击。
    /// 注意：要先把鼠标 move 到目标位置再按下，否则 AppKit 可能用旧光标位置做 hit-test。
    private func shiftClick(_ element: XCUIElement) {
        let frame = element.frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let source = CGEventSource(stateID: .hidSystemState)
        let move = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        )
        let mouseDown = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseDown,
            mouseCursorPosition: point,
            mouseButton: .left
        )
        let mouseUp = CGEvent(
            mouseEventSource: source,
            mouseType: .leftMouseUp,
            mouseCursorPosition: point,
            mouseButton: .left
        )
        move?.post(tap: .cghidEventTap)
        usleep(100_000)
        mouseDown?.flags = .maskShift
        mouseUp?.flags = .maskShift
        mouseDown?.post(tap: .cghidEventTap)
        usleep(60_000)
        mouseUp?.post(tap: .cghidEventTap)
        usleep(200_000)
    }

    private func waitForPasteboardString(timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let string = NSPasteboard.general.string(forType: .string),
               string.isEmpty == false {
                return string
            }
            usleep(100_000)
        }
        return nil
    }
}
