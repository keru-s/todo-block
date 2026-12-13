//
//  todo_blockUITests.swift
//  todo blockUITests
//
//  Created by 宋科儒 on 2026/1/17.
//

import AppKit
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
    private func filteredOutline(_ markdown: String) throws -> (XCUIApplication, XCUIElementQuery) {
        continueAfterFailure = false
        let app = try makeIsolatedTodoApp(arguments: ["-showsCompletedInMainWindow", "NO"])
        app.launch()
        let window = app.todoMainWindow()
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        let titles = window.descendants(matching: .textView).matching(identifier: "todo-title")
        XCTAssertEqual(titles.count, 0)

        // 通过应用的清单粘贴入口准备层级和勾选状态，只在剪贴板仍属于本次测试时恢复。
        let board = NSPasteboard.general
        let saved = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        board.clearContents()
        XCTAssertTrue(board.setString(markdown, forType: .string))
        let change = board.changeCount
        defer {
            if board.changeCount == change {
                board.clearContents()
                if !saved.isEmpty { board.writeObjects(saved) }
            }
        }
        app.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(titles.firstMatch.waitForExistence(timeout: 5))
        return (app, titles)
    }

    @MainActor
    func testFilteredGroupMovingDownKeepsVisibleSiblingsIndependent() throws {
        let (app, titles) = try filteredOutline("""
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
        let (app, titles) = try filteredOutline("""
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
