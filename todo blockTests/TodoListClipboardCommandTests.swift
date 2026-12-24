import AppKit
import SwiftData
import XCTest
@testable import todo_block

@MainActor
final class TodoListClipboardCommandTests: XCTestCase {
    private var container: ModelContainer!
    private var selectionManager: SelectionManager!

    override func setUp() async throws {
        container = try TestStore.memory()
        TodoStore.shared.reset()
        TodoStore.shared.initialize(with: container.mainContext)
        selectionManager = SelectionManager()
    }

    func testCutPastePreservesEmbeddedListsBlankLinesAndWhitespace() {
        let store = TodoStore.shared
        let title = "  title\ncontinuation\n\n- [x] embedded\n  "
        let item = store.createItem(title: title, dayDate: .now)
        selectionManager.selectAll(orderedItemIds: [item.id])
        let module = TodoListActionModule(store: store, selectionManager: selectionManager, commandScope: .today)
        XCTAssertEqual(module.perform(.cut), .performed)
        XCTAssertEqual(TodoListActionModule.pasteboard.string(forType: .string), "- [ ] " + title)
        XCTAssertEqual(module.perform(.paste), .performed)
        XCTAssertEqual(store.todayItems().map(\.title), [title])
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.todayItems().isEmpty)
        TodoListActionModule.pasteboard.clearContents()
        TodoListActionModule.pasteboard.setString("- [x] external", forType: .string)
        XCTAssertEqual(module.perform(.paste), .performed)
        XCTAssertEqual(store.todayItems().map(\.title), ["external"])
        XCTAssertTrue(store.todayItems().first?.isCompleted == true)
    }

    func testToggleLongTermSelectionSpansBothGroupsInOneUndo() {
        let store = TodoStore.shared
        let urgent = store.createItem(title: "A", dayDate: .now, containerKind: .longTermUrgent)
        let important = store.createItem(title: "B", dayDate: .now, containerKind: .longTermImportant)
        let module = TodoListActionModule(store: store, selectionManager: selectionManager, commandScope: .longTerm)
        store.undoManager.clear()
        XCTAssertEqual(module.perform(.selectAll), .performed)
        XCTAssertEqual(module.perform(.toggleCompletion), .performed)
        XCTAssertTrue(urgent.isCompleted && important.isCompleted)
        XCTAssertTrue(store.undo())
        XCTAssertFalse(urgent.isCompleted || important.isCompleted)
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.redo())
        XCTAssertTrue(urgent.isCompleted && important.isCompleted)
    }

    func testToggleSelectionNeverWritesOutsideTheCommandScope() {
        let store = TodoStore.shared
        let today = store.createItem(title: "today", dayDate: .now)
        let yesterday = store.createItem(title: "yesterday", dayDate: Calendar.current.startOfDay(for: .now).addingTimeInterval(-1))
        let other = store.createItem(title: "long term", dayDate: .now, containerKind: .longTermUrgent)
        selectionManager.configureSelection(
            focusedItemId: .some(today.id), selectedItemIds: [today.id, yesterday.id, other.id])
        let module = TodoListActionModule(store: store, selectionManager: selectionManager, commandScope: .today)
        XCTAssertEqual(module.perform(.toggleCompletion), .performed)
        XCTAssertTrue(today.isCompleted)
        XCTAssertFalse(yesterday.isCompleted || other.isCompleted)
        module.updateCommandScope(.scheduledMonth(year: 2000, month: 1))
        XCTAssertEqual(module.toggleCompleted(itemId: today.id), .rejected(.itemNoLongerAvailable))
        XCTAssertTrue(today.isCompleted)
    }

    func testCutDeletesSelectionAsOneStepAndUndoDoesNotRewritePasteboard() {
        let store = TodoStore.shared
        let day = Date()
        let parent = store.createItem(title: "parent", dayDate: day)
        let child = store.createItem(title: "child", dayDate: day, afterItem: parent, indentLevel: 1)
        selectionManager.configureSelection(focusedItemId: .some(parent.id), selectedItemIds: [parent.id], lastSelectedId: .some(parent.id))
        let module = TodoListActionModule(
            store: store,
            selectionManager: selectionManager,
            commandScope: .today
        )
        store.undoManager.clear()

        XCTAssertEqual(module.perform(.cut), .performed)
        XCTAssertNil(store.todoItemsCache[parent.id])
        XCTAssertNil(store.todoItemsCache[child.id])
        XCTAssertEqual(
            TodoListActionModule.pasteboard.string(forType: .string),
            "- [ ] parent\n  - [ ] child"
        )

        TodoListActionModule.pasteboard.clearContents()
        TodoListActionModule.pasteboard.setString("external clipboard", forType: .string)

        XCTAssertTrue(store.undo())
        XCTAssertNotNil(store.todoItemsCache[parent.id])
        XCTAssertNotNil(store.todoItemsCache[child.id])
        XCTAssertEqual(TodoListActionModule.pasteboard.string(forType: .string), "external clipboard")

        XCTAssertTrue(store.redo())
        XCTAssertNil(store.todoItemsCache[parent.id])
        XCTAssertNil(store.todoItemsCache[child.id])
        XCTAssertEqual(TodoListActionModule.pasteboard.string(forType: .string), "external clipboard")
    }
}
