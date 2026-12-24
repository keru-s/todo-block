//
//  todo_blockUITestsLaunchTests.swift
//  todo blockUITests
//
//  Created by 宋科儒 on 2026/1/17.
//

import XCTest

final class todo_blockUITestsLaunchTests: XCTestCase {

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        true
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunch() throws {
        let app = try makeIsolatedTodoApp()
        try app.launchIsolated()

        XCTAssertTrue(app.todoMainWindow().waitForExistence(timeout: 10))

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Launch Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
