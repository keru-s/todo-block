import XCTest

@MainActor
final class EditorSmokeTests: XCTestCase {
    func testDroppingSelectedSiblingsBelowThemselvesUsesRemainingVisibleParent() throws {
        continueAfterFailure = false
        let app = try makeIsolatedTodoApp(arguments: ["-showsCompletedInMainWindow", "NO"])
        app.launchEnvironment["TODO_UI_TEST_OUTLINE"] = """
            - [ ] A
            - [x] H
            - [ ] B
            - [ ] C
            """
        try app.launchIsolated()
        let titles = app.todoMainWindow(requiringRows: true).descendants(matching: .textView).matching(identifier: "todo-title")
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        let a = row("A"), b = row("B"), c = row("C")
        XCTAssertEqual(titles.count, 3)
        b.click(forDuration: 0.8, thenDragTo: c)
        XCTAssertTrue(app.todoMainWindow().staticTexts["已选 2 项"].waitForExistence(timeout: 3))

        // 从 B 的六点手柄拖到 C 下半行的一级缩进位置，坐标相对于标题左侧。
        let leading = CGVector(dx: 0, dy: 0.5)
        let handle = b.coordinate(withNormalizedOffset: leading).withOffset(CGVector(dx: -36, dy: 0))
        let belowC = c.coordinate(withNormalizedOffset: leading).withOffset(CGVector(dx: 8, dy: 8))
        handle.click(forDuration: 0.25, thenDragTo: belowC)
        XCTAssertGreaterThan(b.frame.minX, a.frame.minX)
        XCTAssertEqual(b.frame.minX, c.frame.minX, accuracy: 1)
        XCTAssertFalse(row("H").exists)
        XCTAssertEqual(titles.count, 3)
        app.sendKey(.z, .maskCommand)
        XCTAssertEqual(b.frame.minX, a.frame.minX, accuracy: 1)
        XCTAssertEqual(c.frame.minX, a.frame.minX, accuracy: 1)
        XCTAssertEqual(titles.count, 3)
    }

    func testKeyboardAndSortMenuKeepEditingTheVisibleParent() throws {
        continueAfterFailure = false
        let app = try makeIsolatedTodoApp(arguments: ["-showsCompletedInMainWindow", "NO", "-UITestSeedCopyMarkdown"])
        try app.launchIsolated()
        let titles = app.todoMainWindow(requiringRows: true).descendants(matching: .textView).matching(identifier: "todo-title")
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        let alpha = row("Alpha"), beta = row("Beta"), gamma = row("Gamma")
        XCTAssertTrue(gamma.waitForExistence(timeout: 5))
        beta.click()
        app.sendKey(.upArrow, .maskCommand)
        XCTAssertTrue(waitForDesktopState("上移", whilePending: { !$0 }) { beta.frame.minY < alpha.frame.minY })
        let menu = app.menuBars.menuBarItems["排序"]
        menu.click()
        let down = menu.menus.firstMatch.menuItems["下移当前待办"]
        XCTAssertTrue(down.waitForExistence(timeout: 3))
        XCTAssertTrue(down.isEnabled)
        XCTAssertFalse(menu.menus.firstMatch.menuItems["上移当前待办"].isEnabled)
        down.click()
        XCTAssertTrue(waitForDesktopState("排序", whilePending: { !$0 }) { beta.frame.minY > alpha.frame.minY })
        beta.click()
        app.sendKey(.tab)
        XCTAssertTrue(waitForDesktopState("缩进", whilePending: { !$0 }) { beta.frame.minX > alpha.frame.minX })
        app.sendKey(.return, .maskCommand)
        XCTAssertTrue(beta.waitForNonExistence(timeout: 3))

        gamma.click()
        app.sendKey(.a, .maskCommand)
        app.sendKey(.delete)
        XCTAssertTrue(gamma.waitForNonExistence(timeout: 3))
        XCTAssertEqual(titles.count, 2)
        app.sendKey(.delete)
        XCTAssertEqual(waitForDesktopState("删除空行", whilePending: { $0 == 2 }) { titles.count }, 1)
        app.sendKey(.seven)
        let edited = titles.matching(NSPredicate(format: "value CONTAINS %@", "7")).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 3))
        XCTAssertEqual((edited.value as? String)?.replacingOccurrences(of: "7", with: ""), "Alpha")
        XCTAssertFalse(beta.exists)
    }
}
