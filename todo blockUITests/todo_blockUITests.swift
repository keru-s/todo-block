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
        app.launch()

        let titles = app.todoMainWindow().descendants(matching: .textView).matching(identifier: "todo-title")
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
            app.typeKey(.tab, modifierFlags: [])
        }
        XCTAssertGreaterThan(beta.frame.minX, alpha.frame.minX)
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(beta.waitForNonExistence(timeout: 3))

        gamma.click()
        app.typeKey(.tab, modifierFlags: [])
        let secondLevel = gamma.frame.minX
        XCTAssertGreaterThan(secondLevel, alpha.frame.minX)
        app.typeKey(.tab, modifierFlags: [])
        XCTAssertFalse(beta.exists)
        XCTAssertEqual(gamma.frame.minX, secondLevel, accuracy: 1)

        // 改为缩进整个父子组，也不能让已隐藏的 Beta 变成 Gamma 的父项。
        let root = alpha.frame.minX
        alpha.click()
        app.typeKey(.tab, modifierFlags: [])
        XCTAssertFalse(beta.exists)
        XCTAssertEqual(alpha.frame.minX, root, accuracy: 1)
        XCTAssertEqual(gamma.frame.minX, secondLevel, accuracy: 1)

        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(gamma.frame.minX, alpha.frame.minX, accuracy: 1)
        XCTAssertFalse(beta.exists)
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
        app.launch()
        let titles = app.todoMainWindow().descendants(matching: .textView).matching(identifier: "todo-title")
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
        app.typeKey(.downArrow, modifierFlags: .command)
        XCTAssertGreaterThan(c.frame.minY, row("F").frame.minY)
        XCTAssertEqual(d.frame.minX, e.frame.minX, accuracy: 1)
        d.click()
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(d.waitForNonExistence(timeout: 3))
        XCTAssertTrue(e.exists, "勾选 D 不应连带隐藏同级的 E")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(d.waitForExistence(timeout: 3))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(c.frame.minX, original.x, accuracy: 1)
        XCTAssertEqual(c.frame.minY, original.y, accuracy: 1)

        c.click()
        let menu = app.menuBars.menuBarItems["排序"]
        menu.click()
        let down = menu.menuItems["下移当前待办"]
        XCTAssertTrue(down.waitForExistence(timeout: 3))
        XCTAssertTrue(down.isEnabled)
        down.click()
        XCTAssertEqual(c.frame.minX, row("B").frame.minX, accuracy: 1)
        XCTAssertGreaterThan(c.frame.minY, row("F").frame.minY)
        d.click()
        app.typeKey(.downArrow, modifierFlags: .command)
        XCTAssertGreaterThan(d.frame.minY, e.frame.minY)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertLessThan(d.frame.minY, e.frame.minY)
        d.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertFalse(d.exists)
        XCTAssertTrue(e.exists)
        XCTAssertEqual(titles.count, 5)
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
        app.typeKey(.tab, modifierFlags: [])
        XCTAssertEqual(titles.count, 3)
        XCTAssertEqual(c.frame.minX, b.frame.minX, accuracy: 1)
        app.typeKey("z", modifierFlags: .command)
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
        app.typeKey(.downArrow, modifierFlags: .command)
        XCTAssertGreaterThan(row("C").frame.minY, row("F").frame.minY)
        XCTAssertEqual(row("D").frame.minX, row("E").frame.minX, accuracy: 1)
        row("D").click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertFalse(row("D").exists)
        XCTAssertTrue(row("E").exists, "删除 D 时不应带走 E")
        XCTAssertEqual(titles.count, 5)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(titles.count, 6)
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
        for _ in 0..<2 { app.typeKey(.tab, modifierFlags: []) }
        XCTAssertGreaterThan(c.frame.minX, row("B").frame.minX)
        for _ in 0..<2 { app.typeKey(.tab, modifierFlags: .shift) }
        XCTAssertEqual(c.frame.minX, row("A").frame.minX, accuracy: 1)
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertFalse(c.exists)
        // 进度包含隐藏项。启动参数固定隐藏状态，避免切换用户的持久偏好。
        let header = app.todoMainWindow().staticTexts
        XCTAssertTrue(header["共 3 项，已完成 1 项"].waitForExistence(timeout: 3))
        app.typeKey("z", modifierFlags: .command)
        app.typeKey("z", modifierFlags: .command)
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
        let menu = app.menuBars.menuBarItems["排序"]
        menu.click()
        menu.menuItems["上移当前待办"].click()
        XCTAssertTrue(a.waitForNonExistence(timeout: 3))
        XCTAssertLessThan(b.frame.minY, c.frame.minY)
        app.typeKey("z", modifierFlags: .command)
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
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [])
        h.click()
        app.typeKey(.tab, modifierFlags: [])
        c.click()
        app.typeKey(.tab, modifierFlags: [])
        h.click()
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(h.waitForNonExistence(timeout: 3))
        let originalX = b.frame.minX
        XCTAssertGreaterThan(originalX, c.frame.minX)
        c.click()
        app.typeKey(.upArrow, modifierFlags: .command)
        XCTAssertLessThan(c.frame.minY, b.frame.minY)
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(c.waitForNonExistence(timeout: 3))
        XCTAssertTrue(b.exists, "勾选 C 不应带走 B")
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(c.waitForExistence(timeout: 3))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertGreaterThan(c.frame.minY, b.frame.minY)
        XCTAssertEqual(b.frame.minX, originalX, accuracy: 1)
        c.click()
        let menu = app.menuBars.menuBarItems["排序"]
        menu.click()
        let up = menu.menuItems["上移当前待办"]
        XCTAssertTrue(up.waitForExistence(timeout: 3))
        XCTAssertTrue(up.isEnabled)
        up.click()
        XCTAssertLessThan(c.frame.minY, b.frame.minY)
        XCTAssertEqual(b.frame.minX, c.frame.minX, accuracy: 1)
        c.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertFalse(c.exists)
        XCTAssertTrue(b.exists, "删除 C 不应带走 B")
        XCTAssertFalse(h.exists)
        // 删除空行和清空标题是两次独立编辑。
        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(titles.count, 3)
        app.typeKey("z", modifierFlags: .command)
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
        app.typeKey(.tab, modifierFlags: [])
        b.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertEqual(titles.count, 2)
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
        app.typeKey("z", modifierFlags: .command)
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
        let menu = app.menuBars.menuBarItems["排序"]
        menu.click()
        let up = menu.menuItems["上移当前待办"]
        XCTAssertTrue(up.waitForExistence(timeout: 3))
        XCTAssertTrue(up.isEnabled)
        up.click()
        XCTAssertLessThan(b.frame.minY, c.frame.minY)
        XCTAssertLessThan(c.frame.minY, a.frame.minY)
        XCTAssertEqual(b.frame.minX, c.frame.minX, accuracy: 1)
        b.click()
        XCTAssertFalse(app.todoMainWindow().staticTexts["已选 2 项"].exists)
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertFalse(b.exists)
        XCTAssertTrue(c.exists, "只删除 B，C 必须保留")
        XCTAssertTrue(a.exists)
    }

    @MainActor
    func testFilteredLastChildCannotMoveIntoAHiddenRootByMenuOrShortcut() throws {
        let (app, alpha, beta, gamma) = try filteredList()
        beta.click()
        app.typeKey(.tab, modifierFlags: [])
        XCTAssertGreaterThan(beta.frame.minX, alpha.frame.minX)
        gamma.click()
        app.typeKey(.return, modifierFlags: .command)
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
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: .command)
        XCTAssertFalse(gamma.exists)
        XCTAssertEqual(beta.frame.minY, position.y, accuracy: 1)
        XCTAssertEqual(beta.frame.minX, position.x, accuracy: 1)
    }

    @MainActor
    func testFilteredBackspaceKeepsEditingTheVisibleParent() throws {
        let (app, alpha, beta, gamma) = try filteredList()
        beta.click()
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(beta.waitForNonExistence(timeout: 3))

        gamma.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey(.delete, modifierFlags: [])
        let titles = app.todoMainWindow().descendants(matching: .textView).matching(identifier: "todo-title")
        XCTAssertTrue(gamma.waitForNonExistence(timeout: 3))
        XCTAssertEqual(titles.count, 2)
        app.typeKey(.delete, modifierFlags: [])
        XCTAssertEqual(titles.count, 1)
        XCTAssertTrue(alpha.exists)
        // 不再点选，直接输入。仅有行选择而没有文本焦点时，文字不会进入 Alpha。
        app.typeKey("7", modifierFlags: [])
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
