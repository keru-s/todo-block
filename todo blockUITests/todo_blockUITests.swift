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
    private func checkFilteredTab(previousTabCount: Int) throws {
        continueAfterFailure = false
        // 启动参数仅对本进程生效，不改用户的显示偏好。
        let app = try makeIsolatedTodoApp(arguments: ["-showsCompletedInMainWindow", "NO", "-UITestSeedCopyMarkdown"])
        app.launch()

        let titles = app.todoMainWindow().descendants(matching: .textView).matching(identifier: "todo-title")
        func row(_ title: String) -> XCUIElement {
            titles.matching(NSPredicate(format: "value == %@", title)).firstMatch
        }
        let alpha = row("Alpha")
        let beta = row("Beta")
        let gamma = row("Gamma")
        XCTAssertTrue(gamma.waitForExistence(timeout: 10))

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

        app.typeKey("z", modifierFlags: .command)
        XCTAssertEqual(gamma.frame.minX, alpha.frame.minX, accuracy: 1)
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
