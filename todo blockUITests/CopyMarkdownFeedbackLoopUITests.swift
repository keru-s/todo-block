import AppKit
import XCTest

@MainActor
final class CopyMarkdownFeedbackLoopUITests: XCTestCase {
    func testShiftClickAndTitleDragCopyAllRows() throws {
        continueAfterFailure = false
        let app = try makeIsolatedTodoApp(arguments: ["-UITestSeedCopyMarkdown"])
        try app.launchIsolated()
        let window = app.todoMainWindow(requiringRows: true)
        let titles = window.descendants(matching: .textView).matching(identifier: "todo-title")
        let first = titles.element(boundBy: 0), third = titles.element(boundBy: 2)
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        XCTAssertEqual(titles.allElementsBoundByIndex.compactMap { $0.value as? String }, ["Alpha", "Beta", "Gamma"])
        let badge = window.staticTexts["已选 3 项"]
        let board = NSPasteboard.general
        func copySelection() {
            XCTAssertTrue(badge.waitForExistence(timeout: 3))
            let before = board.changeCount
            app.sendKey(.c, .maskCommand)
            let value = waitForDesktopState("复制", whilePending: { $0 == nil }) {
                board.changeCount == before ? nil : board.string(forType: .string)
            }
            XCTAssertEqual(value, "- [ ] Alpha\n- [ ] Beta\n- [ ] Gamma")
            first.click()
            XCTAssertTrue(badge.waitForNonExistence(timeout: 3))
        }

        first.click()
        func shifted() -> [Bool] {
            [CGEventSourceStateID.hidSystemState, .combinedSessionState].map { CGEventSource.flagsState($0).contains(.maskShift) }
        }
        let before = shifted()
        let frame = third.frame
        let offset = CGVector(dx: frame.midX - window.frame.minX, dy: frame.midY - window.frame.minY)
        let target = window.coordinate(withNormalizedOffset: .zero).withOffset(offset)
        XCUIElement.perform(withKeyModifiers: .shift) { target.click() }
        XCTAssertEqual(waitForDesktopState("Shift", whilePending: { $0 != before }, read: shifted), before)
        copySelection()
        first.click(forDuration: 0.8, thenDragTo: third)
        copySelection()
    }
}
