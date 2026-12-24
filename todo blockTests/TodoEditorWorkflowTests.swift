import AppKit
import SwiftData
import XCTest
@testable import todo_block

@MainActor
final class TodoEditorWorkflowTests: XCTestCase {
    private let store = TodoStore.shared
    private let day = Calendar.current.startOfDay(for: .now)
    private var container: ModelContainer!
    private var window: NSWindow!
    private var group: DaySection!
    private var section: TodoEditorSectionView!
    private var actions: TodoListActionModule!
    private var entry: TodoEditorEntry { actions.editorEntry }
    private var selection: SelectionManager { actions.selectionManager }

    override func tearDown() async throws {
        XCTAssertFalse(window?.isVisible == true || window?.isKeyWindow == true)
        window?.contentView = nil
        store.reset()
    }

    private func load(_ titles: String, _ depths: [Int], completed: String = "", filtered: Bool = true) throws {
        store.reset()
        container = try TestStore.memory()
        store.initialize(with: container.mainContext)
        XCTAssertEqual(titles.count, depths.count)
        for (name, depth) in zip(titles, depths) {
            _ = store.createItem(title: String(name), isCompleted: completed.contains(name), dayDate: day, indentLevel: depth)
        }
        group = try XCTUnwrap(store.daySection(on: day))
        store.undoManager.clear()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 400), styleMask: [], backing: .buffered, defer: true)
        actions = TodoListActionModule(store: store, selectionManager: SelectionManager(), commandScope: .day(day),
                                       activeTextViewProvider: { [weak window] in window?.firstResponder as? TodoEditorTextView })
        selection.hidesCompletedItems = filtered
        section = TodoEditorSectionView(snapshot: snapshot(), editorEntry: entry)
        window.contentView = section
    }

    private func snapshot() -> TodoEditorSectionSnapshot {
        let daySection = TodoEditorSectionSnapshot(section: group, items: store.items(for: day), selectionManager: selection)
        return selection.hidesCompletedItems ? daySection.hidingCompleted() : daySection
    }

    private func render() -> [TodoEditorTextView] {
        section.apply(snapshot: snapshot())
        section.layoutSubtreeIfNeeded()
        return section.orderedRows.flatMap { $0.subviews.compactMap { $0 as? TodoEditorTextView } }
    }

    private func check(_ titles: String, _ depths: [Int], line: UInt = #line) {
        let views = render()
        XCTAssertEqual(views.map(\.string), titles.map(String.init), line: line)
        XCTAssertEqual(snapshot().items.map(\.indentLevel), depths, line: line)
        let offsets = views.map { $0.frame.minX }
        XCTAssertTrue(zip(views, views.dropFirst()).allSatisfy {
            $0.convert(.zero as NSPoint, to: nil).y > $1.convert(.zero as NSPoint, to: nil).y
        }, line: line)
        let columns = Set(offsets).sorted(), levels = Set(depths).sorted()
        XCTAssertEqual(offsets.map { columns.firstIndex(of: $0) }, depths.map { levels.firstIndex(of: $0) }, line: line)
    }

    private func id(_ title: String) throws -> UUID {
        try XCTUnwrap(snapshot().items.first { $0.title == title }?.id)
    }

    private func focus(_ title: String) throws -> TodoEditorTextView {
        entry.selectItem(try id(title), shiftPressed: false, cursorPosition: 0)
        let text = try XCTUnwrap(render().first { $0.string == title })
        XCTAssertTrue(window.makeFirstResponder(text))
        return text
    }

    private func complete(_ title: String) throws {
        let text = try focus(title)
        text.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        XCTAssertFalse(render().contains { $0.string == title })
    }

    private func remove(_ title: String) throws {
        let text = try focus(title)
        text.selectAll(nil)
        text.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        XCTAssertEqual(text.string, "")
        XCTAssertTrue(render().contains(text))
        text.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        XCTAssertFalse(render().contains(text))
    }

    func testHiddenRowsNeverBecomeTabParentsOrChangeUndoDepth() throws {
        for depth in 1...2 {
            try load("ABC", [0, 0, 0])
            let b = try focus("B")
            for _ in 0..<depth { b.doCommand(by: #selector(NSResponder.insertTab(_:))) }
            check("ABC", [0, depth, 0])
            try complete("B")
            let c = try focus("C")
            for _ in 0..<2 { c.doCommand(by: #selector(NSResponder.insertTab(_:))) }
            check("AC", [0, 1])
            try focus("A").doCommand(by: #selector(NSResponder.insertTab(_:)))
            check("AC", [0, 1])
            XCTAssertTrue(store.undo())
            check("AC", [0, 0])
        }
    }

    func testCompletedParentWithOpenChildRemainsAnIndentTarget() throws {
        try load("ABHC", [0, 1, 0, 0], completed: "AH")
        check("ABC", [0, 1, 0])
        try focus("C").doCommand(by: #selector(NSResponder.insertTab(_:)))
        check("ABC", [0, 1, 1])
        XCTAssertTrue(store.undo())
        check("ABC", [0, 1, 0])
    }

    func testGroupMoveKeepsSiblingsIndependentForCompletionMoveAndDeletion() throws {
        for filtered in [true, false] {
            try load(filtered ? "ABCDEHF" : "ABCDEF", filtered ? [0, 1, 2, 3, 3, 2, 0] : [0, 1, 2, 3, 3, 0],
                     completed: "H", filtered: filtered)
            let c = try id("C")
            entry.selectItem(c, shiftPressed: false, cursorPosition: 0)
            entry.moveItemByKeyboard(itemId: c, direction: .down)
            check("ABFCDE", [0, 1, 0, 1, 2, 2])
            if filtered {
                try complete("D")
                check("ABFCE", [0, 1, 0, 1, 2])
                XCTAssertTrue(store.undo())
                XCTAssertTrue(store.undo())
                check("ABCDEF", [0, 1, 2, 3, 3, 0])
                entry.selectItem(c, shiftPressed: false, cursorPosition: 0)
                XCTAssertEqual(actions.perform(.moveDown), .performed)
                check("ABFCDE", [0, 1, 0, 1, 2, 2])
                entry.moveItemByKeyboard(itemId: try id("D"), direction: .down)
                check("ABFCED", [0, 1, 0, 1, 2, 2])
                XCTAssertTrue(store.undo())
            }
            try remove("D")
            check("ABFCE", [0, 1, 0, 1, 2])
            XCTAssertTrue(store.undo())
            XCTAssertTrue(store.undo())
            check("ABFCDE", [0, 1, 0, 1, 2, 2])
        }
    }

    func testOutdentRoundTripKeepsHiddenSiblingAndHeaderTotals() throws {
        try load("ABHC", [0, 1, 1, 0], completed: "H")
        let c = try focus("C")
        for _ in 0..<2 { c.doCommand(by: #selector(NSResponder.insertTab(_:))) }
        check("ABC", [0, 1, 2])
        for _ in 0..<2 { c.doCommand(by: #selector(NSResponder.insertBacktab(_:))) }
        check("ABC", [0, 1, 0])
        try remove("C")
        check("AB", [0, 1])
        let stack = try XCTUnwrap(section.subviews.first as? NSStackView)
        let header = try XCTUnwrap(stack.arrangedSubviews.first as? TodoEditorSectionHeader)
        let progress = try XCTUnwrap(header.arrangedSubviews.last as? NSTextField)
        XCTAssertEqual(progress.accessibilityLabel(), "共 3 项，已完成 1 项")
        XCTAssertEqual(snapshot().allItems.map(\.title), ["A", "B", "H"])
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.undo())
        check("ABC", [0, 1, 0])
        XCTAssertEqual(progress.accessibilityLabel(), "共 4 项，已完成 1 项")
        XCTAssertEqual(snapshot().allItems.filter(\.isCompleted).map(\.title), ["H"])
    }

    func testMovingPastHiddenSiblingCannotAdoptDeeperNeighbor() throws {
        try load("ABHC", [0, 2, 1, 1])
        try complete("H")
        let c = try id("C")
        entry.selectItem(c, shiftPressed: false, cursorPosition: 0)
        entry.moveItemByKeyboard(itemId: c, direction: .up)
        check("ACB", [0, 1, 1])
        try complete("C")
        check("AB", [0, 1])
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.undo())
        check("ABC", [0, 2, 1])
        entry.selectItem(c, shiftPressed: false, cursorPosition: 0)
        XCTAssertEqual(actions.perform(.moveUp), .performed)
        try remove("C")
        check("AB", [0, 1])
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.undo())
        check("ACB", [0, 1, 1])
    }

    func testFirstRootCannotIndentOrMergeItsChildren() throws {
        try load("ABC", [0, 1, 1], filtered: false)
        try focus("A").doCommand(by: #selector(NSResponder.insertTab(_:)))
        try remove("B")
        check("AC", [0, 1])
    }

    func testSelectionMoveHidesOnlyEmptyCompletedParentAndUndoRestoresOrder() throws {
        try load("ABC", [0, 1, 0], completed: "A")
        check("ABC", [0, 1, 0])
        XCTAssertTrue(entry.beginDragSelection(try id("B"), 0))
        entry.updateDragSelection(try id("C"))
        entry.endDragSelection()
        XCTAssertEqual(selection.selectedItemIds.count, 2)
        XCTAssertEqual(actions.perform(.moveUp), .performed)
        check("BC", [1, 0])
        XCTAssertTrue(store.undo())
        check("ABC", [0, 1, 0])
    }

    func testDropBelowSelectedSiblingsUsesRemainingVisibleParent() throws {
        try load("AHBC", [0, 0, 0, 0], completed: "H")
        let b = try id("B")
        XCTAssertTrue(entry.beginDragSelection(b, 0))
        entry.updateDragSelection(try id("C"))
        entry.endDragSelection()
        XCTAssertTrue(entry.prepareItemDrag(b))
        let index = snapshot().sourceIndex(forVisibleIndex: 3)
        entry.moveDraggedItem(b, .scheduled(date: day), index, 1)
        check("ABC", [0, 1, 1])
        XCTAssertTrue(store.undo())
        check("ABC", [0, 0, 0])
    }

    func testSelectedChildrenMoveAboveParentThenSingleClickDeletesOnlyOne() throws {
        try load("ABC", [0, 1, 1], filtered: false)
        entry.selectItem(try id("B"), shiftPressed: false, cursorPosition: 0)
        entry.selectItem(try id("C"), shiftPressed: true, cursorPosition: 0)
        XCTAssertEqual(actions.perform(.moveUp), .performed)
        check("BCA", [0, 0, 0])
        try remove("B")
        check("CA", [0, 0])
    }

    func testLastVisibleChildRejectsMoveIntoHiddenRoot() throws {
        try load("ABC", [0, 1, 0])
        try complete("C")
        let b = try id("B")
        entry.selectItem(b, shiftPressed: false, cursorPosition: 0)
        XCTAssertEqual(actions.commandAvailability(.moveUp), .available)
        XCTAssertFalse(actions.commandAvailability(.moveDown).allowsAttempt)
        entry.moveItemByKeyboard(itemId: b, direction: .down)
        check("AB", [0, 1])
    }

    func testBackspaceAfterFilteredCompletionReturnsTextInputToVisibleParent() async throws {
        try load("ABC", [0, 0, 0])
        try focus("B").doCommand(by: #selector(NSResponder.insertTab(_:)))
        try complete("B")
        try remove("C")
        check("A", [0])
        let parent = try XCTUnwrap(render().first)
        let deadline = ContinuousClock.now + .seconds(1)
        while window.firstResponder !== parent, ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertTrue(window.firstResponder === parent)
        parent.insertText("7", replacementRange: parent.selectedRange())
        XCTAssertEqual(snapshot().items.map(\.title), ["7A"])
    }

    func testShiftAndDragCopyTheWholeSelectionWithoutUsingTheGeneralPasteboard() throws {
        for drag in [true, false] {
            try load("ABC", [0, 0, 0])
            let a = try id("A"), c = try id("C")
            _ = try focus("A")
            if drag {
                XCTAssertTrue(entry.beginDragSelection(a, 0))
                entry.updateDragSelection(c)
                entry.endDragSelection()
            } else {
                let last = try XCTUnwrap(render().last)
                last.onMouseFocus?(true, 0)
                last.onMouseInteractionEnded?(false)
            }
            XCTAssertEqual(selection.selectedItemIds.count, 3)
            _ = render()
            XCTAssertTrue(window.firstResponder is TodoEditorRowView)
            XCTAssertEqual(actions.commandAvailability(.copy), .available)
            let board = TodoListActionModule.pasteboard
            let before = board.changeCount
            XCTAssertEqual(actions.perform(.copy), .performed)
            XCTAssertNotEqual(board.changeCount, before)
            XCTAssertEqual(board.string(forType: .string), "- [ ] A\n- [ ] B\n- [ ] C")
            entry.selectItem(a, shiftPressed: false, cursorPosition: 0)
            XCTAssertFalse(entry.hasMultipleSelection)
        }
    }
}
