import XCTest

@MainActor
final class BackupMenuUITests: XCTestCase {
    private let restore = "恢复到最近一次导入前…"
    private let fileMenu = ["文件", "File"]
    private let editMenu = ["编辑", "Edit"]
    private var app: XCUIApplication!

    private func launch(withRecovery: Bool) throws -> XCUIElement {
        continueAfterFailure = false
        app = try makeIsolatedTodoApp(seedRecovery: withRecovery, arguments: withRecovery ? ["-UITestSeedContent"] : [])
        try app.launchIsolated()
        let window = app.todoMainWindow(requiringRows: withRecovery)
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        return window
    }

    private func menuItem(_ title: String, in menus: [String], enabled: Bool, click: Bool = false, line: UInt = #line) throws {
        let bar = try XCTUnwrap(menus.map { app.menuBars.menuBarItems[$0] }.first { $0.exists }, line: line)
        let menu = bar.menus.firstMatch
        let item = menu.menuItems[title]
        bar.click()
        XCTAssertTrue(menu.waitForExistence(timeout: 3) && item.waitForExistence(timeout: 3), title, line: line)
        XCTAssertEqual(waitForDesktopState(title, whilePending: { $0 != enabled }) { item.isEnabled }, enabled, title, line: line)
        if click { item.click() } else { app.sendKey(.escape) }
        let open = waitForDesktopState(title, whilePending: { $0 }) {
            bar.isSelected || (item.exists && item.isHittable)
        }
        XCTAssertFalse(open, "菜单未关闭：\(title)", line: line)
    }

    func testFilePanelsCancelWithoutCreatingRecoveryOrOpeningPreview() throws {
        _ = try launch(withRecovery: false)
        try menuItem(restore, in: fileMenu, enabled: false)
        for name in ["导入备份", "导出备份"] {
            try menuItem(name + "…", in: fileMenu, enabled: true, click: true)
            let panel = app.windows[name]
            XCTAssertTrue(panel.waitForExistence(timeout: 5))
            app.sendKey(.escape, inPanel: panel)
            XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
            XCTAssertFalse(app.windows["导入备份预览"].exists)
            XCTAssertEqual(app.dialogs.count, 0)
            try menuItem(restore, in: fileMenu, enabled: false)
        }
    }

    func testRestoreCancelPreservesContentRecoveryAndHistory() throws {
        let window = try launch(withRecovery: true)
        let fields = window.descendants(matching: .textView).matching(identifier: "todo-title")
        let title = fields.firstMatch
        XCTAssertEqual(fields.count, 1)
        XCTAssertEqual(title.value as? String, "守卫待办")
        XCTAssertTrue(window.buttons["守卫分组"].exists)
        title.click()
        app.sendKey(.x, .maskShift)
        let edited = waitForDesktopState("编辑", whilePending: { $0?.contains("X") != true }) { title.value as? String }
        XCTAssertTrue(edited?.contains("X") == true)
        app.sendKey(.escape)

        func checkHistory() throws {
            try menuItem("撤销", in: editMenu, enabled: true)
            try menuItem("恢复", in: editMenu, enabled: false)
        }
        try checkHistory()
        try menuItem(restore, in: fileMenu, enabled: true, click: true)
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        XCTAssertTrue(sheet.staticTexts["恢复到最近一次导入前？"].exists)
        XCTAssertTrue(sheet.buttons["恢复"].exists)
        XCTAssertTrue(sheet.buttons["取消"].exists)
        sheet.buttons["取消"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertEqual(fields.count, 1)
        XCTAssertEqual(title.value as? String, edited)
        XCTAssertTrue(window.buttons["守卫分组"].exists)
        try menuItem(restore, in: fileMenu, enabled: true)
        try checkHistory()
    }
}
