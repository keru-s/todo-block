//
//  todo_blockUITests.swift
//  todo blockUITests
//
//  Created by 宋科儒 on 2026/1/17.
//

import XCTest

final class todo_blockUITests: XCTestCase {
    @MainActor
    func testFilteredTabCannotMakeHiddenSecondLevelItemAParent() throws {
        try checkFilteredTab(previousTabCount: 1)
    }

    @MainActor
    func testFilteredTabSkipsAHiddenItemWithAnIndentationGap() throws {
        try checkFilteredTab(previousTabCount: 2)
    }

    @MainActor
    private func filteredList() throws -> (XCUIApplication, XCUIElement, XCUIElement, XCUIElement) {
        continueAfterFailure = false
        // 启动参数仅对本进程生效，不改用户的显示偏好。
        let app = try makeIsolatedTodoApp(arguments: ["-showsCompletedInMainWindow", "NO", "-UITestSeedCopyMarkdown"])
        try app.launchIsolated()

        let titles = app.todoMainWindow(requiringRows: true).descendants(matching: .textView).matching(identifier: "todo-title")
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        let gamma = row("Gamma")
        XCTAssertTrue(gamma.waitForExistence(timeout: 10))
        return (app, row("Alpha"), row("Beta"), gamma)
    }

    @MainActor
    private func checkFilteredTab(previousTabCount: Int) throws {
        let (app, alpha, beta, gamma) = try filteredList()
        beta.click()
        for _ in 0..<previousTabCount {
            app.sendKey(.tab)
        }
        XCTAssertGreaterThan(beta.frame.minX, alpha.frame.minX)
        app.sendKey(.return, .maskCommand)
        XCTAssertTrue(beta.waitForNonExistence(timeout: 3))

        gamma.click()
        app.sendKey(.tab)
        let secondLevel = gamma.frame.minX
        XCTAssertGreaterThan(secondLevel, alpha.frame.minX)
        app.sendKey(.tab)
        XCTAssertFalse(beta.exists)
        XCTAssertEqual(gamma.frame.minX, secondLevel, accuracy: 1)

        // 改为缩进整个父子组，也不能让已隐藏的 Beta 变成 Gamma 的父项。
        let root = alpha.frame.minX
        alpha.click()
        app.sendKey(.tab)
        XCTAssertFalse(beta.exists)
        XCTAssertEqual(alpha.frame.minX, root, accuracy: 1)
        XCTAssertEqual(gamma.frame.minX, secondLevel, accuracy: 1)

        app.sendKey(.z, .maskCommand)
        XCTAssertEqual(gamma.frame.minX, alpha.frame.minX, accuracy: 1)
        XCTAssertFalse(beta.exists)
    }

    @MainActor
    private func clickSortCommand(
        _ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        let menu = app.menuBars.menuBarItems["排序"]
        menu.click()
        let item = menu.menus.firstMatch.menuItems[title]
        guard item.waitForExistence(timeout: 3), menu.isSelected, item.isHittable, item.isEnabled else {
            return XCTFail("排序菜单没有可用的\(title)", file: file, line: line)
        }
        item.click()
        let open = waitForDesktopState("排序菜单", whilePending: { $0 }) {
            menu.isSelected || (item.exists && item.isHittable)
        }
        XCTAssertFalse(open, "排序命令执行后菜单仍打开", file: file, line: line)
    }

    // 定向按键异步入队。只等待旧行数消失，任何其他错误行数立即失败。
    @MainActor
    private func assertRowCount(
        _ titles: XCUIElementQuery, from old: Int, to expected: Int,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let count = waitForDesktopState("AX rows", whilePending: { $0 == old }) { titles.count }
        XCTAssertEqual(count, expected, file: file, line: line)
    }

    @MainActor
    private func seededOutline(
        _ markdown: String, showsCompleted: Bool = false
    ) throws -> (XCUIApplication, XCUIElementQuery) {
        continueAfterFailure = false
        let app = try makeIsolatedTodoApp(arguments: [
            "-showsCompletedInMainWindow", showsCompleted ? "YES" : "NO"
        ])
        app.launchEnvironment["TODO_UI_TEST_OUTLINE"] = markdown
        try app.launchIsolated()
        let titles = app.todoMainWindow(requiringRows: true).descendants(matching: .textView).matching(identifier: "todo-title")
        XCTAssertTrue(titles.firstMatch.waitForExistence(timeout: 10))
        return (app, titles)
    }

    @MainActor
    func testFilteredGroupMovingDownKeepsVisibleSiblingsIndependent() throws {
        let (app, titles) = try seededOutline("""
            - [ ] A
              - [ ] B
                - [ ] C
                  - [ ] D
                  - [ ] E
                - [x] H
            - [ ] F
            """)
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        let c = row("C"), d = row("D"), e = row("E")
        XCTAssertEqual(titles.count, 6)
        let original = c.frame.origin
        c.click()
        app.sendKey(.downArrow, .maskCommand)
        XCTAssertGreaterThan(c.frame.minY, row("F").frame.minY)
        XCTAssertEqual(d.frame.minX, e.frame.minX, accuracy: 1)
        d.click()
        app.sendKey(.return, .maskCommand)
        XCTAssertTrue(d.waitForNonExistence(timeout: 3))
        XCTAssertTrue(e.exists, "勾选 D 不应连带隐藏同级的 E")
        app.sendKey(.z, .maskCommand)
        XCTAssertTrue(d.waitForExistence(timeout: 3))
        app.sendKey(.z, .maskCommand)
        XCTAssertEqual(c.frame.minX, original.x, accuracy: 1)
        XCTAssertEqual(c.frame.minY, original.y, accuracy: 1)

        c.click()
        clickSortCommand("下移当前待办", in: app)
        XCTAssertEqual(c.frame.minX, row("B").frame.minX, accuracy: 1)
        XCTAssertGreaterThan(c.frame.minY, row("F").frame.minY)
        d.click()
        app.sendKey(.downArrow, .maskCommand)
        XCTAssertGreaterThan(d.frame.minY, e.frame.minY)
        app.sendKey(.z, .maskCommand)
        XCTAssertLessThan(d.frame.minY, e.frame.minY)
        d.click()
        app.sendKey(.a, .maskCommand)
        app.sendKey(.delete)
        app.sendKey(.delete)
        XCTAssertTrue(d.waitForNonExistence(timeout: 3))
        XCTAssertTrue(e.exists)
        assertRowCount(titles, from: 6, to: 5)
        XCTAssertFalse(row("H").exists)
    }

    @MainActor
    func testFilteredTabCanChooseACompletedButVisibleParent() throws {
        let (app, titles) = try seededOutline("""
            - [x] A
              - [ ] B
            - [x] H
            - [ ] C
            """)
        XCTAssertEqual(titles.count, 3)
        let a = titles.element(boundBy: 0), b = titles.element(boundBy: 1), c = titles.element(boundBy: 2)
        XCTAssertEqual(a.value as? String, "A")
        XCTAssertEqual(b.value as? String, "B")
        XCTAssertEqual(c.value as? String, "C")
        XCTAssertEqual(c.frame.minX, a.frame.minX, accuracy: 1)
        XCTAssertGreaterThan(b.frame.minX, a.frame.minX)
        c.click()
        app.sendKey(.tab)
        XCTAssertEqual(titles.count, 3)
        XCTAssertEqual(c.frame.minX, b.frame.minX, accuracy: 1)
        app.sendKey(.z, .maskCommand)
        XCTAssertEqual(c.frame.minX, a.frame.minX, accuracy: 1)
        XCTAssertEqual(titles.count, 3)
    }

    @MainActor
    func testShowAllMoveCanDeleteJustOneOfTwoSiblings() throws {
        let (app, titles) = try seededOutline("""
            - [ ] A
              - [ ] B
                - [ ] C
                  - [ ] D
                  - [ ] E
            - [ ] F
            """, showsCompleted: true)
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        XCTAssertEqual(titles.count, 6)
        row("C").click()
        app.sendKey(.downArrow, .maskCommand)
        XCTAssertGreaterThan(row("C").frame.minY, row("F").frame.minY)
        XCTAssertEqual(row("D").frame.minX, row("E").frame.minX, accuracy: 1)
        row("D").click()
        app.sendKey(.a, .maskCommand)
        app.sendKey(.delete)
        app.sendKey(.delete)
        XCTAssertTrue(row("D").waitForNonExistence(timeout: 3))
        XCTAssertTrue(row("E").exists, "删除 D 时不应带走 E")
        assertRowCount(titles, from: 6, to: 5)
        app.sendKey(.z, .maskCommand)
        assertRowCount(titles, from: 5, to: 6)
        XCTAssertTrue(row("E").exists)
        app.sendKey(.z, .maskCommand)
        XCTAssertTrue(row("D").waitForExistence(timeout: 3))
        XCTAssertEqual(row("D").frame.minX, row("E").frame.minX, accuracy: 1)
    }

    @MainActor
    func testFilteredOutdentRoundTripDoesNotDeleteHiddenSibling() throws {
        let (app, titles) = try seededOutline("""
            - [ ] A
              - [ ] B
              - [x] H
            - [ ] C
            """)
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        let c = row("C")
        c.click()
        for _ in 0..<2 { app.sendKey(.tab) }
        XCTAssertGreaterThan(c.frame.minX, row("B").frame.minX)
        for _ in 0..<2 { app.sendKey(.tab, .maskShift) }
        XCTAssertEqual(c.frame.minX, row("A").frame.minX, accuracy: 1)
        app.sendKey(.a, .maskCommand)
        app.sendKey(.delete)
        app.sendKey(.delete)
        XCTAssertTrue(c.waitForNonExistence(timeout: 3))
        // 进度包含隐藏项。启动参数固定隐藏状态，避免切换用户的持久偏好。
        let header = app.todoMainWindow().staticTexts
        XCTAssertTrue(header["共 3 项，已完成 1 项"].waitForExistence(timeout: 3))
        app.sendKey(.z, .maskCommand)
        app.sendKey(.z, .maskCommand)
        XCTAssertTrue(c.waitForExistence(timeout: 3))
        XCTAssertTrue(header["共 4 项，已完成 1 项"].exists)
    }

    @MainActor
    func testMenuMoveKeepsOrderWhenCompletedParentDisappears() throws {
        let (app, titles) = try seededOutline("""
            - [x] A
              - [ ] B
            - [ ] C
            """)
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        let a = row("A"), b = row("B"), c = row("C")
        XCTAssertTrue(a.exists)
        b.click(forDuration: 0.8, thenDragTo: c)
        XCTAssertTrue(app.todoMainWindow().staticTexts["已选 2 项"].waitForExistence(timeout: 3))
        clickSortCommand("上移当前待办", in: app)
        XCTAssertTrue(a.waitForNonExistence(timeout: 3))
        XCTAssertLessThan(b.frame.minY, c.frame.minY)
        app.sendKey(.z, .maskCommand)
        XCTAssertTrue(a.waitForExistence(timeout: 3))
        XCTAssertLessThan(a.frame.minY, b.frame.minY)
        XCTAssertLessThan(b.frame.minY, c.frame.minY)
    }

    @MainActor
    func testMovingUpPastHiddenSiblingDoesNotAdoptSkippedLevelNeighbor() throws {
        let (app, titles) = try seededOutline("""
            - [ ] A
            - [ ] B
            - [ ] H
            - [ ] C
            """)
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        let b = row("B"), c = row("C"), h = row("H")
        b.click()
        app.sendKey(.tab)
        app.sendKey(.tab)
        h.click()
        app.sendKey(.tab)
        c.click()
        app.sendKey(.tab)
        h.click()
        app.sendKey(.return, .maskCommand)
        XCTAssertTrue(h.waitForNonExistence(timeout: 3))
        let originalX = b.frame.minX
        XCTAssertGreaterThan(originalX, c.frame.minX)
        c.click()
        app.sendKey(.upArrow, .maskCommand)
        XCTAssertLessThan(c.frame.minY, b.frame.minY)
        app.sendKey(.return, .maskCommand)
        XCTAssertTrue(c.waitForNonExistence(timeout: 3))
        XCTAssertTrue(b.exists, "勾选 C 不应带走 B")
        app.sendKey(.z, .maskCommand)
        XCTAssertTrue(c.waitForExistence(timeout: 3))
        app.sendKey(.z, .maskCommand)
        XCTAssertGreaterThan(c.frame.minY, b.frame.minY)
        XCTAssertEqual(b.frame.minX, originalX, accuracy: 1)
        c.click()
        clickSortCommand("上移当前待办", in: app)
        XCTAssertLessThan(c.frame.minY, b.frame.minY)
        XCTAssertEqual(b.frame.minX, c.frame.minX, accuracy: 1)
        c.click()
        app.sendKey(.a, .maskCommand)
        app.sendKey(.delete)
        app.sendKey(.delete)
        XCTAssertTrue(c.waitForNonExistence(timeout: 3))
        XCTAssertTrue(b.exists, "删除 C 不应带走 B")
        XCTAssertFalse(h.exists)
        // 删除空行和清空标题是两次独立编辑。
        app.sendKey(.z, .maskCommand)
        assertRowCount(titles, from: 2, to: 3)
        app.sendKey(.z, .maskCommand)
        XCTAssertTrue(c.waitForExistence(timeout: 3))
        XCTAssertEqual(b.frame.minX, c.frame.minX, accuracy: 1)
    }

    @MainActor
    func testTabOnFirstRootCannotMakeDeletionAffectBothChildren() throws {
        let (app, titles) = try seededOutline("""
            - [ ] A
              - [ ] B
              - [ ] C
            """, showsCompleted: true)
        let a = titles.element(boundBy: 0), b = titles.element(boundBy: 1)
        a.click()
        app.sendKey(.tab)
        b.click()
        app.sendKey(.a, .maskCommand)
        app.sendKey(.delete)
        app.sendKey(.delete)
        assertRowCount(titles, from: 3, to: 2)
        XCTAssertEqual(titles.element(boundBy: 0).value as? String, "A")
        XCTAssertEqual(titles.element(boundBy: 1).value as? String, "C")
    }

    @MainActor
    func testDroppingSelectedSiblingsBelowThemselvesUsesRemainingVisibleParent() throws {
        let (app, titles) = try seededOutline("""
            - [ ] A
            - [x] H
            - [ ] B
            - [ ] C
            """)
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

    @MainActor
    func testMovingTwoSelectedChildrenAboveTheirParentKeepsThemIndependent() throws {
        let (app, titles) = try seededOutline("""
            - [ ] A
              - [ ] B
              - [ ] C
            """, showsCompleted: true)
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        let a = row("A"), b = row("B"), c = row("C")
        b.click(forDuration: 0.8, thenDragTo: c)
        XCTAssertTrue(app.todoMainWindow().staticTexts["已选 2 项"].waitForExistence(timeout: 3))
        clickSortCommand("上移当前待办", in: app)
        XCTAssertLessThan(b.frame.minY, c.frame.minY)
        XCTAssertLessThan(c.frame.minY, a.frame.minY)
        XCTAssertEqual(b.frame.minX, c.frame.minX, accuracy: 1)
        b.click()
        XCTAssertFalse(app.todoMainWindow().staticTexts["已选 2 项"].exists)
        app.sendKey(.a, .maskCommand)
        app.sendKey(.delete)
        app.sendKey(.delete)
        XCTAssertTrue(b.waitForNonExistence(timeout: 3))
        XCTAssertTrue(c.exists, "只删除 B，C 必须保留")
        XCTAssertTrue(a.exists)
    }

    @MainActor
    func testFilteredLastChildCannotMoveIntoAHiddenRootByMenuOrShortcut() throws {
        let (app, alpha, beta, gamma) = try filteredList()
        beta.click()
        app.sendKey(.tab)
        XCTAssertGreaterThan(beta.frame.minX, alpha.frame.minX)
        gamma.click()
        app.sendKey(.return, .maskCommand)
        XCTAssertTrue(gamma.waitForNonExistence(timeout: 3))
        beta.click()
        let position = beta.frame.origin
        let menu = app.menuBars.menuBarItems["排序"]
        menu.click()
        let up = menu.menuItems["上移当前待办"]
        let down = menu.menuItems["下移当前待办"]
        XCTAssertTrue(down.waitForExistence(timeout: 3))
        XCTAssertTrue(up.isEnabled)
        XCTAssertFalse(down.isEnabled)
        app.sendKey(.escape)
        app.sendKey(.downArrow, .maskCommand)
        XCTAssertFalse(gamma.exists)
        XCTAssertEqual(beta.frame.minY, position.y, accuracy: 1)
        XCTAssertEqual(beta.frame.minX, position.x, accuracy: 1)
    }

    @MainActor
    func testFilteredBackspaceKeepsEditingTheVisibleParent() throws {
        let (app, alpha, beta, gamma) = try filteredList()
        beta.click()
        app.sendKey(.tab)
        app.sendKey(.return, .maskCommand)
        XCTAssertTrue(beta.waitForNonExistence(timeout: 3))

        gamma.click()
        app.sendKey(.a, .maskCommand)
        app.sendKey(.delete)
        let titles = app.todoMainWindow().descendants(matching: .textView).matching(identifier: "todo-title")
        XCTAssertTrue(gamma.waitForNonExistence(timeout: 3))
        XCTAssertEqual(titles.count, 2)
        app.sendKey(.delete)
        assertRowCount(titles, from: 2, to: 1)
        XCTAssertTrue(alpha.exists)
        // 不再点选，直接输入。仅有行选择而没有文本焦点时，文字不会进入 Alpha。
        app.sendKey(.seven)
        let edited = titles.matching(NSPredicate(format: "value CONTAINS %@", "7")).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 3))
        XCTAssertTrue((edited.value as? String)?.replacingOccurrences(of: "7", with: "") == "Alpha")
        XCTAssertFalse(beta.exists)
    }

    @MainActor
    func testLaunchPerformance() throws {
        let app = try makeIsolatedTodoApp()
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            app.launch()
        }
    }
}
