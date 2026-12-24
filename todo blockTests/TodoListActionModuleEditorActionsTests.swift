//
//  TodoListActionModuleEditorActionsTests.swift
//  todo blockTests
//

import SwiftData
import XCTest
@testable import todo_block

@MainActor
final class TodoListActionModuleEditorActionsTests: XCTestCase {
    private var container: ModelContainer?
    private var selectionManager = SelectionManager()

    override func setUp() async throws {
        let container = try TestStore.memory()
        self.container = container

        TodoStore.shared.reset()
        TodoStore.shared.initialize(with: container.mainContext)
        selectionManager = SelectionManager()
    }

    func testToggleCompletedActionTogglesParentAndChildren() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let parent = store.createItem(title: "parent", dayDate: day, indentLevel: 0)
        let child = store.createItem(title: "child", dayDate: day, afterItem: parent, indentLevel: 1)
        let actions = makeModule(store: store).editorEntry

        actions.toggleCompleted(parent.id)

        XCTAssertTrue(parent.isCompleted)
        XCTAssertTrue(child.isCompleted)
    }

    func testToggleCompletedActionAppliesTappedStateToTheWholeSelection() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let first = store.createItem(title: "first", dayDate: day)
        let second = store.createItem(title: "second", dayDate: day, afterItem: first)
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(first.id), selectedItemIds: [first.id, second.id])

        actions.toggleCompleted(first.id)

        XCTAssertTrue(first.isCompleted)
        XCTAssertTrue(second.isCompleted)
        XCTAssertEqual(selectionManager.selectedItemIds, [first.id, second.id])

        actions.toggleCompleted(first.id)

        XCTAssertFalse(first.isCompleted)
        XCTAssertFalse(second.isCompleted)
        XCTAssertEqual(selectionManager.selectedItemIds, [first.id, second.id])
    }

    func testKeyboardMoveActionMovesBlockAndRestoresFocus() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let moving = store.createItem(title: "moving", dayDate: day, indentLevel: 0)
        let child = store.createItem(title: "child", dayDate: day, afterItem: moving, indentLevel: 1)
        let next = store.createItem(title: "next", dayDate: day, afterItem: child, indentLevel: 0)
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(next.id), selectedItemIds: [moving.id, next.id], lastSelectedId: .some(next.id), cursorPosition: 3)
        store.undoManager.clear()

        actions.moveItemByKeyboard(itemId: moving.id, direction: .down)

        XCTAssertEqual(store.items(for: day).map(\.id), [next.id, moving.id, child.id])
        XCTAssertEqual(selectionManager.focusedItemId, moving.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [moving.id])
        XCTAssertEqual(selectionManager.cursorPosition, 3)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(selectionManager.focusedItemId, next.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [moving.id, next.id])
        XCTAssertEqual(selectionManager.cursorPosition, 3)

        XCTAssertTrue(store.redo())
        XCTAssertEqual(selectionManager.focusedItemId, moving.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [moving.id])
        XCTAssertEqual(selectionManager.cursorPosition, 3)
    }

    func testInvalidKeyboardMoveDoesNotChangeSelectionOrHistory() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let first = store.createItem(title: "first", dayDate: day)
        let second = store.createItem(title: "second", dayDate: day, afterItem: first)
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(second.id), selectedItemIds: [first.id, second.id], lastSelectedId: .some(second.id), cursorPosition: 2)
        store.undoManager.clear()

        actions.moveItemByKeyboard(itemId: first.id, direction: .up)

        XCTAssertEqual(store.items(for: day).map(\.id), [first.id, second.id])
        XCTAssertEqual(selectionManager.focusedItemId, second.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [first.id, second.id])
        XCTAssertEqual(selectionManager.cursorPosition, 2)
        XCTAssertFalse(store.canUndo)
    }

    func testDragSelectionActionsSelectContinuousRange() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let first = store.createItem(title: "first", dayDate: day)
        let second = store.createItem(title: "second", dayDate: day)
        let third = store.createItem(title: "third", dayDate: day)
        let actions = makeModule(store: store).editorEntry

        actions.beginDragSelection(first.id, nil)
        actions.updateDragSelection(third.id)
        actions.endDragSelection()

        XCTAssertEqual(selectionManager.selectedItemIds, [first.id, second.id, third.id])
        XCTAssertEqual(selectionManager.focusedItemId, third.id)
    }

    func testEnterSplitIntoChildUpdatesCurrentItemAndFocusesChild() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let item = store.createItem(title: "abcde", dayDate: day, indentLevel: 1)
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id], lastSelectedId: .some(item.id), cursorPosition: 2)
        store.undoManager.clear()

        _ = actions.enterPressed(
            item.id,
            .splitIntoChild(newCurrentTitle: "ab", childTitle: "cde")
        )

        let items = store.items(for: day)
        XCTAssertEqual(items.map(\.title), ["ab", "cde"])
        XCTAssertEqual(items.map(\.indentLevel), [1, 2])
        XCTAssertEqual(selectionManager.focusedItemId, items.last?.id)
        XCTAssertEqual(selectionManager.cursorPosition, 0)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(for: day).map(\.title), ["abcde"])
        XCTAssertEqual(selectionManager.focusedItemId, item.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [item.id])
        XCTAssertEqual(selectionManager.cursorPosition, 2)

        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(for: day).map(\.title), ["ab", "cde"])
        XCTAssertEqual(selectionManager.focusedItemId, items.last?.id)
        XCTAssertEqual(selectionManager.cursorPosition, 0)
    }

    func testEnterAtEndWithDescendantsCreatesFirstDirectChild() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let parent = store.createItem(title: "parent", dayDate: day, indentLevel: 0)
        let firstChild = store.createItem(
            title: "first child",
            dayDate: day,
            afterItem: parent,
            indentLevel: 1
        )
        _ = store.createItem(
            title: "second child",
            dayDate: day,
            afterItem: firstChild,
            indentLevel: 1
        )
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(parent.id), selectedItemIds: [parent.id], lastSelectedId: .some(parent.id), cursorPosition: parent.title.count)
        store.undoManager.clear()

        _ = actions.enterPressed(parent.id, .insertSiblingBelow)

        let items = store.items(for: day)
        XCTAssertEqual(items.map(\.title), ["parent", "", "first child", "second child"])
        XCTAssertEqual(items.map(\.indentLevel), [0, 1, 1, 1])
        XCTAssertEqual(selectionManager.focusedItemId, items[1].id)
        XCTAssertEqual(selectionManager.cursorPosition, 0)
    }

    func testEnterAtEndOnNestedItemCreatesChildAtThatLevel() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let root = store.createItem(title: "root", dayDate: day, indentLevel: 0)
        let parent = store.createItem(title: "parent", dayDate: day, afterItem: root, indentLevel: 1)
        let child = store.createItem(title: "child", dayDate: day, afterItem: parent, indentLevel: 2)
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(parent.id), selectedItemIds: [parent.id], lastSelectedId: .some(parent.id))
        store.undoManager.clear()

        _ = actions.enterPressed(parent.id, .insertSiblingBelow)

        let items = store.items(for: day)
        guard let insertedId = selectionManager.focusedItemId else {
            return XCTFail("Expected the new item to receive focus")
        }
        XCTAssertNotEqual(insertedId, child.id)
        XCTAssertEqual(items.map(\.id), [root.id, parent.id, insertedId, child.id])
        XCTAssertEqual(items.map(\.indentLevel), [0, 1, 2, 2])
    }

    func testEnterOnEmptyItemWithDescendantsKeepsSiblingLevel() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let parent = store.createItem(dayDate: day, indentLevel: 0)
        let child = store.createItem(title: "child", dayDate: day, afterItem: parent, indentLevel: 1)
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(parent.id), selectedItemIds: [parent.id], lastSelectedId: .some(parent.id))
        store.undoManager.clear()

        _ = actions.enterPressed(parent.id, .insertSiblingBelow)

        let items = store.items(for: day)
        guard let insertedId = selectionManager.focusedItemId else {
            return XCTFail("Expected the new item to receive focus")
        }
        XCTAssertNotEqual(insertedId, child.id)
        XCTAssertEqual(items.map(\.id), [parent.id, insertedId, child.id])
        XCTAssertEqual(items.map(\.indentLevel), [0, 0, 1])
    }

    func testEnterAfterReplacingSuffixUndoesTextAndNewItemTogether() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let parent = store.createItem(title: "parent", dayDate: day, indentLevel: 0)
        _ = store.createItem(title: "child", dayDate: day, afterItem: parent, indentLevel: 1)
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(parent.id), selectedItemIds: [parent.id], lastSelectedId: .some(parent.id), cursorPosition: 2, textSelectionLength: 4)
        store.undoManager.clear()

        _ = actions.enterPressed(
            parent.id,
            .insertSiblingBelowAfterTextReplacement(
                beforeTitle: "parent",
                newCurrentTitle: "pa",
                beforeSelection: TodoTextSelection(location: 2, length: 4)
            )
        )

        let itemsAfterEnter = store.items(for: day)
        XCTAssertEqual(itemsAfterEnter.map(\.title), ["pa", "", "child"])
        XCTAssertEqual(selectionManager.focusedItemId, itemsAfterEnter[1].id)
        XCTAssertEqual(selectionManager.cursorPosition, 0)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(for: day).map(\.title), ["parent", "child"])
        XCTAssertEqual(selectionManager.focusedItemId, parent.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [parent.id])
        XCTAssertEqual(selectionManager.cursorPosition, 2)
        XCTAssertEqual(selectionManager.textSelectionLength, 4)
        XCTAssertFalse(store.undo())
    }

    func testMoveDraggedItemToLongTermSidebarKeepsParentChildBlock() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let parent = store.createItem(title: "parent", dayDate: day, indentLevel: 1)
        let child = store.createItem(title: "child", dayDate: day, afterItem: parent, indentLevel: 2)
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(child.id), selectedItemIds: [parent.id, child.id], lastSelectedId: .some(child.id), cursorPosition: 2)
        store.undoManager.clear()

        actions.moveDraggedItemToSidebar(parent.id, .longTerm)

        let longTermTitles = store.longTermItems(isUrgent: false).map(\.title)
        XCTAssertEqual(longTermTitles, ["parent", "child"])
        XCTAssertEqual(parent.containerKind, .longTermImportant)
        XCTAssertEqual(child.containerKind, .longTermImportant)
        XCTAssertEqual(parent.indentLevel, 0)
        XCTAssertEqual(child.indentLevel, 1)
        XCTAssertEqual(selectionManager.focusedItemId, child.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [parent.id, child.id])
        XCTAssertEqual(selectionManager.cursorPosition, 2)
        XCTAssertTrue(store.items(for: day).isEmpty)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(selectionManager.focusedItemId, child.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [parent.id, child.id])
        XCTAssertEqual(selectionManager.cursorPosition, 2)

        XCTAssertTrue(store.redo())
        XCTAssertEqual(selectionManager.focusedItemId, child.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [parent.id, child.id])
        XCTAssertEqual(selectionManager.cursorPosition, 2)
    }

    func testMoveDraggedItemAcrossLongTermBucketsKeepsParentChildBlock() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let parent = store.createItem(
            title: "parent",
            dayDate: day,
            indentLevel: 1,
            containerKind: .longTermUrgent
        )
        let child = store.createItem(
            title: "child",
            dayDate: day,
            afterItem: parent,
            indentLevel: 2,
            containerKind: .longTermUrgent
        )
        let target = store.createItem(
            title: "target",
            dayDate: day,
            containerKind: .longTermImportant
        )
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(target.id), selectedItemIds: [parent.id, target.id], lastSelectedId: .some(target.id), cursorPosition: 4)
        store.undoManager.clear()

        actions.moveDraggedItem(parent.id, .longTerm(isUrgent: false), 1, 1)

        XCTAssertEqual(store.longTermItems(isUrgent: true).map(\.id), [])
        XCTAssertEqual(store.longTermItems(isUrgent: false).map(\.id), [target.id, parent.id, child.id])
        XCTAssertEqual(parent.containerKind, .longTermImportant)
        XCTAssertEqual(child.containerKind, .longTermImportant)
        XCTAssertEqual(parent.indentLevel, 1)
        XCTAssertEqual(child.indentLevel, 2)
        XCTAssertEqual(selectionManager.focusedItemId, parent.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [parent.id])
        XCTAssertEqual(selectionManager.cursorPosition, 4)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(selectionManager.focusedItemId, target.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [parent.id, target.id])
        XCTAssertEqual(selectionManager.cursorPosition, 4)

        XCTAssertTrue(store.redo())
        XCTAssertEqual(selectionManager.focusedItemId, parent.id)
        XCTAssertEqual(selectionManager.selectedItemIds, [parent.id])
        XCTAssertEqual(selectionManager.cursorPosition, 4)
    }

    func testMoveDraggedItemToMonthSidebarUsesLatestDateAndKeepsParentChildBlock() {
        let store = TodoStore.shared
        let sourceDay = date(year: 2026, month: 4, day: 1)
        let targetOldDay = date(year: 2026, month: 6, day: 3)
        let targetLatestDay = date(year: 2026, month: 6, day: 20)
        _ = store.createItem(title: "old", dayDate: targetOldDay)
        _ = store.createItem(title: "latest", dayDate: targetLatestDay)
        let parent = store.createItem(
            title: "parent",
            dayDate: sourceDay,
            indentLevel: 1,
            containerKind: .longTermImportant
        )
        let child = store.createItem(
            title: "child",
            dayDate: sourceDay,
            afterItem: parent,
            indentLevel: 2,
            containerKind: .longTermImportant
        )
        let actions = makeModule(store: store).editorEntry

        actions.moveDraggedItemToSidebar(parent.id, .month(year: 2026, month: 6))

        XCTAssertTrue(parent.containerKind == TodoContainerKind.scheduled)
        XCTAssertTrue(child.containerKind == TodoContainerKind.scheduled)
        XCTAssertTrue(Calendar.current.isDate(parent.dayDate, inSameDayAs: targetLatestDay))
        XCTAssertTrue(Calendar.current.isDate(child.dayDate, inSameDayAs: targetLatestDay))
        XCTAssertEqual(store.items(for: targetLatestDay).map(\.title), ["parent", "child", "latest"])
        XCTAssertEqual(parent.indentLevel, 0)
        XCTAssertEqual(child.indentLevel, 1)
        XCTAssertEqual(selectionManager.focusedItemId, parent.id)
    }

    func testFilteredArrowKeysSkipHiddenRowsAndStopAtTheSectionBoundary() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        let a = store.createItem(title: "甲", dayDate: day)
        let hidden = store.createItem(title: "乙", dayDate: day, afterItem: a)
        let c = store.createItem(title: "丙", dayDate: day, afterItem: hidden)
        let tail = store.createItem(title: "丁", dayDate: day, afterItem: c)
        hidden.isCompleted = true
        tail.isCompleted = true
        selectionManager.hidesCompletedItems = true
        let actions = makeModule(store: store).editorEntry
        selectionManager.configureSelection(focusedItemId: .some(a.id), selectedItemIds: [a.id])
        store.undoManager.clear()
        actions.moveFocus(itemId: a.id, direction: .down, cursorPosition: 1, horizontalOffset: 18)
        XCTAssertEqual(selectionManager.focusedItemId, c.id)
        XCTAssertEqual(selectionManager.preferredHorizontalOffset, 18)
        actions.moveFocus(itemId: c.id, direction: .down, cursorPosition: 1, horizontalOffset: 18)
        XCTAssertEqual(selectionManager.focusedItemId, c.id)
        actions.moveFocus(itemId: c.id, direction: .up, cursorPosition: 0, horizontalOffset: 0)
        XCTAssertEqual(selectionManager.focusedItemId, a.id)
        XCTAssertEqual(selectionManager.cursorPosition, 0)
        XCTAssertFalse(store.canUndo)
        selectionManager.hidesCompletedItems = false
        actions.moveFocus(itemId: a.id, direction: .down, cursorPosition: 0, horizontalOffset: nil)
        XCTAssertEqual(selectionManager.focusedItemId, hidden.id)
    }

    func testFilteredMoveAtLastVisibleChildHasNoTargetForEditorShortcutOrMenu() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, false), (0, true)], focus: 1, title: "B")
        let module = makeModule(store: store)
        selectionManager.hidesCompletedItems = true
        let actions = module.editorEntry
        let before = TodoSelectionState(selectionManager: selectionManager)
        XCTAssertEqual(module.keyboardMoveAvailability(itemId: rows[1].id, direction: .down), .unavailable(nil))
        XCTAssertEqual(module.commandAvailability(.moveDown), .unavailable(nil))
        actions.moveItemByKeyboard(itemId: rows[1].id, direction: .down)
        XCTAssertEqual(module.perform(.moveDown, invocation: .keyboardShortcut), .noChange)
        XCTAssertEqual(module.perform(.moveDown), .noChange)
        XCTAssertEqual(store.items(in: section.destination).map(\.id), rows.map(\.id))
        XCTAssertEqual(TodoSelectionState(selectionManager: selectionManager), before)
        XCTAssertFalse(store.canUndo)

        // 恢复显示后沿用旧规则，子项可以下移到下一组。
        selectionManager.hidesCompletedItems = false
        XCTAssertEqual(module.commandAvailability(.moveDown), .available)
        XCTAssertEqual(module.perform(.moveDown), .performed)
        XCTAssertEqual(store.items(in: section.destination).map(\.id), [0, 2, 1].map { rows[$0].id })
    }

    func testFilteredMenuDoesNotPartiallyMoveAMultiSelectionAtVisibleBoundary() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (0, false), (0, false), (0, true)], focus: 0)
        selectionManager.hidesCompletedItems = true
        selectionManager.configureSelection(focusedItemId: .some(rows[0].id), selectedItemIds: [rows[0].id, rows[2].id])
        let module = makeModule(store: store)
        XCTAssertEqual(module.commandAvailability(.moveDown), .unavailable(nil))
        XCTAssertEqual(module.perform(.moveDown), .noChange)
        XCTAssertEqual(store.items(in: section.destination).map(\.id), rows.map(\.id))
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(module.keyboardMoveAvailability(itemId: rows[0].id, direction: .down), .available)
    }

    func testFilteredMoveSkipsHiddenBranchesInBothDirectionsAndCarriesHiddenChildren() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, true), (0, false), (1, true), (0, true), (1, true), (0, false), (1, true)
        ], focus: 1, kind: .longTermImportant)
        let module = makeModule(store: store)
        selectionManager.hidesCompletedItems = true
        let actions = module.editorEntry
        func ids() -> [UUID] { store.items(in: section.destination).map(\.id) }

        XCTAssertEqual(module.commandAvailability(.moveUp), .unavailable(nil))
        XCTAssertEqual(module.keyboardMoveAvailability(itemId: rows[1].id, direction: .down), .available)
        actions.moveItemByKeyboard(itemId: rows[1].id, direction: .down)
        XCTAssertEqual(ids(), [0, 3, 4, 5, 6, 1, 2].map { rows[$0].id })
        XCTAssertTrue(store.undo())
        XCTAssertEqual(ids(), rows.map(\.id))
        XCTAssertFalse(store.canUndo)

        selectionManager.restore(TodoSelectionState(focusing: rows[5].id))
        XCTAssertEqual(module.perform(.moveUp), .performed)
        XCTAssertEqual(ids(), [0, 5, 6, 1, 2, 3, 4].map { rows[$0].id })
        XCTAssertEqual(module.commandAvailability(.moveUp), .unavailable(nil))
        XCTAssertTrue(store.undo())
        XCTAssertEqual(ids(), rows.map(\.id))
    }

    func testFilteredMoveUpCannotGiveAnOpenChildToAPrecedingHiddenParent() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (0, true), (0, false), (1, false)], focus: 3)
        let module = makeModule(store: store)
        selectionManager.hidesCompletedItems = true
        let actions = module.editorEntry
        actions.moveItemByKeyboard(itemId: rows[3].id, direction: .up)
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [0, 3, 1, 2].map { rows[$0].id })
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 0, in: moved)?.itemIds, [rows[0].id, rows[3].id])
    }

    func testFilteredMovePastHiddenSiblingKeepsChildrenIndependentUnderShallowerParent() {
        let store = TodoStore.shared
        // A > B > C > (D, E)，C 的同级 H 隐藏，下一组是顶层 F。
        let (rows, section) = outline([
            (0, false), (1, false), (2, false), (3, false), (3, false), (2, true), (0, false)
        ], focus: 2, title: "C")
        let ids = rows.map(\.id)
        let original = rows.map(TodoItemSnapshot.init)
        let module = makeModule(store: store)
        selectionManager.hidesCompletedItems = true
        func items() -> [TodoItem] { store.items(in: section.destination) }
        func assertMovedGroup() {
            let moved = items()
            XCTAssertEqual(moved.map(\.id), [0, 1, 5, 6, 2, 3, 4].map { ids[$0] })
            XCTAssertEqual(moved.map(\.indentLevel), [0, 1, 2, 0, 1, 2, 2])
            XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: moved), [0, 1, 2, 0, 1, 2, 2])
            XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 4, in: moved)?.itemIds, Array(ids[2...4]))
            XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 5, in: moved)?.itemIds, [ids[3]])
            XCTAssertTrue(original[5].matchesUserState(of: rows[5]))
        }

        XCTAssertEqual(module.keyboardMoveAvailability(itemId: ids[2], direction: .down), .available)
        XCTAssertEqual(module.perform(.moveDown, invocation: .keyboardShortcut), .performed)
        assertMovedGroup()
        XCTAssertTrue(store.undo())
        XCTAssertEqual(items().map(\.id), ids)
        XCTAssertTrue(zip(original, items()).allSatisfy { $0.matchesUserState(of: $1) })
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(selectionManager.focusedItemId, ids[2])
        XCTAssertEqual(module.commandAvailability(.moveDown), .available)
        XCTAssertEqual(module.perform(.moveDown), .performed)
        assertMovedGroup()

        selectionManager.restore(TodoSelectionState(focusing: ids[3]))
        module.editorEntry.toggleCompleted(ids[3])
        XCTAssertTrue(rows[3].isCompleted)
        XCTAssertFalse(rows[4].isCompleted)
        XCTAssertTrue(store.undo())

        XCTAssertTrue(selectionManager.deleteItems([ids[3]], store: store))
        XCTAssertEqual(items().map(\.id), [0, 1, 5, 6, 2, 4].map { ids[$0] })
        XCTAssertTrue(store.undo())

        XCTAssertEqual(module.perform(.moveDown), .performed)
        XCTAssertEqual(items().map(\.id), [0, 1, 5, 6, 2, 4, 3].map { ids[$0] })
        XCTAssertTrue(store.undo())
        assertMovedGroup()
        XCTAssertTrue(store.undo())
        XCTAssertEqual(items().map(\.id), ids)
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.redo())
        assertMovedGroup()
    }

    func testFilteredMoveToFirstRowKeepsTwoVisibleChildrenAtTheSameDepth() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (1, false), (2, false), (2, false)
        ], focus: 1, kind: .longTermImportant)
        selectionManager.hidesCompletedItems = true
        makeModule(store: store).editorEntry.moveItemByKeyboard(itemId: rows[1].id, direction: .up)
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [1, 2, 3, 0].map { rows[$0].id })
        XCTAssertEqual(moved.map(\.indentLevel), [0, 1, 1, 0])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 1, in: moved)?.itemIds, [rows[2].id])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 1, 2, 2])
    }

    func testMoveWhileShowingAllPreservesSiblingsWhenTheLandingIsShallower() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (1, false), (2, false), (3, false), (3, false), (0, false)
        ], focus: 2)
        let ids = rows.map(\.id)
        let module = makeModule(store: store)
        XCTAssertFalse(selectionManager.hidesCompletedItems)
        XCTAssertEqual(module.perform(.moveDown), .performed)
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [0, 1, 5, 2, 3, 4].map { ids[$0] })
        XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: moved), [0, 1, 0, 1, 2, 2])
        XCTAssertTrue(selectionManager.deleteItems([ids[3]], store: store))
        XCTAssertEqual(store.items(in: section.destination).map(\.id), [0, 1, 5, 2, 4].map { ids[$0] })
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.undo())
        let original = store.items(in: section.destination)
        XCTAssertEqual(original.map(\.id), ids)
        XCTAssertEqual(original.map(\.indentLevel), [0, 1, 2, 3, 3, 0])
        XCTAssertFalse(store.canUndo)
    }

    func testMoveWhileShowingAllRetainsDisplayIndentForAnUnbranchedGroup() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (1, false), (2, false), (3, false), (0, false)
        ], focus: 2)
        let module = makeModule(store: store)
        XCTAssertEqual(module.perform(.moveDown), .performed)
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [0, 1, 4, 2, 3].map { rows[$0].id })
        XCTAssertEqual(moved.map(\.indentLevel), [0, 1, 0, 2, 3])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 3, in: moved)?.itemIds, [rows[2].id, rows[3].id])
    }

    func testFilteredMoveToFirstRowKeepsHiddenAndOpenSiblingsAtSameDepth() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, false), (2, true), (2, false)], focus: 1)
        selectionManager.hidesCompletedItems = true
        let module = makeModule(store: store)
        XCTAssertEqual(module.perform(.moveUp), .performed)
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [1, 2, 3, 0].map { rows[$0].id })
        XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: moved), [0, 1, 1, 0])
        XCTAssertEqual(selectionManager.visibleItems(in: moved).map(\.id), [1, 3, 0].map { rows[$0].id })
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 1, 2, 2])
    }

    func testOutdentKeepsHiddenSiblingBeyondAVisibleBranchWithItsParent() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (1, false), (1, false), (2, false), (1, true), (2, true), (0, false)
        ], focus: 1)
        let ids = rows.map(\.id)
        selectionManager.hidesCompletedItems = true
        makeModule(store: store).editorEntry.outdent(ids[1])
        let after = store.items(in: section.destination)
        XCTAssertEqual(after.map(\.id), [0, 2, 3, 4, 5, 1, 6].map { ids[$0] })
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 0, in: after)?.itemIds, [0, 2, 3, 4, 5].map { ids[$0] })
        XCTAssertTrue(selectionManager.deleteItems([ids[1]], store: store))
        XCTAssertEqual(store.items(in: section.destination).map(\.id), [0, 2, 3, 4, 5, 6].map { ids[$0] })
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), ids)
    }

    func testOutdentAcrossHiddenBranchKeepsSkippedChildrenAndLaterRootIndependent() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (2, false), (2, false), (2, false), (1, true), (2, true), (0, false)
        ], focus: 1)
        let ids = rows.map(\.id)
        let original = rows.map(TodoItemSnapshot.init)
        selectionManager.hidesCompletedItems = true
        let entry = makeModule(store: store).editorEntry
        entry.outdent(ids[1])
        XCTAssertEqual(rows.map(\.indentLevel), [0, 1, 2, 2, 1, 2, 0])
        entry.outdent(ids[1])
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [0, 4, 5, 1, 2, 3, 6].map { ids[$0] })
        XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: moved), [0, 1, 2, 0, 1, 1, 0])
        XCTAssertTrue(selectionManager.deleteItems([ids[2]], store: store))
        XCTAssertEqual(store.items(in: section.destination).map(\.id), [0, 4, 5, 1, 3, 6].map { ids[$0] })
        for _ in 0..<3 { XCTAssertTrue(store.undo()) }
        XCTAssertTrue(zip(original, store.items(in: section.destination)).allSatisfy { $0.matchesUserState(of: $1) })
    }

    func testUndoDeletionOfOutdentedGroupRestoresStoredLevelsByIdentity() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (1, false), (3, false), (1, false), (1, true), (2, true), (0, false)
        ], focus: 1)
        let ids = rows.map(\.id)
        let before = rows.map(TodoItemSnapshot.init)
        selectionManager.hidesCompletedItems = true
        makeModule(store: store).editorEntry.outdent(ids[1])
        let moved = store.items(in: section.destination).map(TodoItemSnapshot.init)
        XCTAssertEqual(moved.map(\.id), [0, 3, 4, 5, 1, 2, 6].map { ids[$0] })
        XCTAssertTrue(selectionManager.deleteItems([ids[1]], store: store))
        XCTAssertEqual(store.items(in: section.destination).map(\.id), [0, 3, 4, 5, 6].map { ids[$0] })

        // 撤销删除会重建模型。原引用无法反映恢复后的实际层级。
        func assertCurrent(_ expected: [TodoItemSnapshot]) {
            let current = store.items(in: section.destination)
            XCTAssertEqual(current.map(\.id), expected.map(\.id))
            XCTAssertTrue(zip(expected, current).allSatisfy { $0.matchesUserState(of: $1) })
        }
        XCTAssertTrue(store.undo())
        assertCurrent(moved)
        XCTAssertTrue(store.undo())
        assertCurrent(before)
        XCTAssertTrue(store.redo())
        assertCurrent(moved)
    }

    func testFilteredMoveDownKeepsValidTargetsWhenAFormerParentDisappears() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (0, false), (2, false), (1, true), (3, false), (0, false), (3, false)
        ], focus: 0)
        let ids = rows.map(\.id)
        let original = rows.map(TodoItemSnapshot.init)
        selectionManager.hidesCompletedItems = true
        selectionManager.configureSelection(focusedItemId: .some(ids[0]), selectedItemIds: [ids[0], ids[2], ids[4]])
        let module = makeModule(store: store)
        XCTAssertEqual(module.commandAvailability(.moveDown), .available)
        XCTAssertEqual(module.perform(.moveDown), .performed)
        XCTAssertEqual(store.items(in: section.destination).map(\.id), [1, 3, 0, 5, 2, 4, 6].map { ids[$0] })
        XCTAssertTrue(store.undo())
        XCTAssertTrue(zip(original, store.items(in: section.destination)).allSatisfy { $0.matchesUserState(of: $1) })
    }

    func testMultiMoveCannotCrossAnotherSelectedRootAtADifferentDepth() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, false), (1, false), (0, false)], focus: 2)
        let ids = rows.map(\.id)
        let module = makeModule(store: store)
        selectionManager.configureSelection(focusedItemId: .some(ids[2]), selectedItemIds: [ids[2], ids[3]])
        for hidden in [false, true] {
            selectionManager.hidesCompletedItems = hidden
            XCTAssertEqual(module.commandAvailability(.moveUp), .unavailable(nil))
            XCTAssertEqual(module.perform(.moveUp), .noChange)
            XCTAssertEqual(store.items(in: section.destination).map(\.id), ids)
            XCTAssertFalse(store.canUndo)
        }
    }

    func testFilteredOutdentRoundTripPreservesHiddenSiblingWhenDeleting() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, false), (1, true), (0, false)], focus: 3)
        let ids = rows.map(\.id)
        let original = rows.map(TodoItemSnapshot.init)
        let entry = makeModule(store: store).editorEntry
        func items() -> [TodoItem] { store.items(in: section.destination) }
        for hidden in [true, false] {
            selectionManager.hidesCompletedItems = hidden
            for _ in 0..<2 { entry.indent(ids[3]) }
            XCTAssertEqual(items().map(\.indentLevel), hidden ? [0, 1, 2, 1] : [0, 1, 1, 2])
            for _ in 0..<2 { entry.outdent(ids[3]) }
            XCTAssertEqual(items().map(\.id), ids)
            XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 0, in: items())?.itemIds, Array(ids.prefix(3)))
            XCTAssertTrue(selectionManager.deleteItems([ids[3]], store: store))
            XCTAssertEqual(items().map(\.id), Array(ids.prefix(3)))
            for _ in 0..<5 { XCTAssertTrue(store.undo()) }
            XCTAssertFalse(store.canUndo)
            XCTAssertTrue(zip(original, items()).allSatisfy { $0.matchesUserState(of: $1) })
        }
    }

    func testMoveUpPreservesSelectionOrderWhenParentBecomesHidden() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, true), (1, false), (0, false)], focus: 1)
        let ids = rows.map(\.id)
        let original = rows.map(TodoItemSnapshot.init)
        let module = makeModule(store: store)
        selectionManager.configureSelection(focusedItemId: .some(ids[1]), selectedItemIds: [ids[1], ids[2]])
        for hidden in [true, false] {
            selectionManager.hidesCompletedItems = hidden
            XCTAssertEqual(module.commandAvailability(.moveUp), .available)
            XCTAssertEqual(module.perform(.moveUp), .performed)
            let moved = store.items(in: section.destination)
            XCTAssertEqual(moved.map(\.id), [ids[1], ids[2], ids[0]])
            XCTAssertEqual(selectionManager.visibleItems(in: moved).map(\.id), hidden ? [ids[1], ids[2]] : [ids[1], ids[2], ids[0]])
            XCTAssertTrue(store.undo())
            XCTAssertTrue(zip(original, store.items(in: section.destination)).allSatisfy { $0.matchesUserState(of: $1) })
            XCTAssertEqual(selectionManager.selectedItemIds, [ids[1], ids[2]])
            XCTAssertFalse(store.canUndo)
        }
    }

    func testMovingUpPastHiddenSiblingDoesNotAdoptSkippedLevelNeighbor() {
        let store = TodoStore.shared
        // A、B、H、C。B 连按两次 Tab，实际仍是 A 的直接子项。
        let (rows, section) = outline([(0, false), (2, false), (1, true), (1, false)], focus: 3)
        let ids = rows.map(\.id)
        let original = rows.map(TodoItemSnapshot.init)
        let module = makeModule(store: store)
        selectionManager.hidesCompletedItems = true
        func items() -> [TodoItem] { store.items(in: section.destination) }
        func assertIndependent() {
            let after = items()
            XCTAssertEqual(after.map(\.id), [0, 3, 1, 2].map { ids[$0] })
            XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: after), [0, 1, 1, 1])
            XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 1, in: after)?.itemIds, [ids[3]])
            XCTAssertEqual(selectionManager.visibleItems(in: after).map(\.id), [ids[0], ids[3], ids[1]])
            XCTAssertTrue(original[2].matchesUserState(of: rows[2]))
        }

        XCTAssertEqual(module.perform(.moveUp, invocation: .keyboardShortcut), .performed)
        assertIndependent()
        module.editorEntry.toggleCompleted(ids[3])
        XCTAssertFalse(rows[1].isCompleted)
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.undo())
        XCTAssertTrue(zip(original, items()).allSatisfy { $0.matchesUserState(of: $1) })
        XCTAssertFalse(store.canUndo)

        XCTAssertEqual(module.commandAvailability(.moveUp), .available)
        XCTAssertEqual(module.perform(.moveUp), .performed)
        assertIndependent()
        XCTAssertTrue(selectionManager.deleteItems([ids[3]], store: store))
        XCTAssertEqual(items().map(\.id), Array(ids.prefix(3)))
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.undo())
        XCTAssertEqual(items().map(\.indentLevel), [0, 2, 1, 1])
        XCTAssertTrue(store.redo())
        assertIndependent()
    }

    func testMovingDownBeforeSkippedFirstChildKeepsItsExistingParent() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, false), (0, false), (3, false), (4, false)], focus: 1)
        let module = makeModule(store: store)
        XCTAssertEqual(module.perform(.moveDown), .performed)
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [0, 2, 1, 3, 4].map { rows[$0].id })
        XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: moved), [0, 0, 1, 1, 2])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 2, in: moved)?.itemIds, [rows[1].id])
        XCTAssertEqual(rows[4].indentLevel, 4)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 1, 0, 3, 4])
        XCTAssertFalse(store.canUndo)
    }

    func testTabCannotTurnTwoSiblingsIntoParentAndChildAtTheFirstRow() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, false), (1, false)], focus: 0)
        let module = makeModule(store: store)
        for hidden in [false, true] {
            selectionManager.hidesCompletedItems = hidden
            module.editorEntry.indent(rows[0].id)
            let after = store.items(in: section.destination)
            XCTAssertEqual(after.map(\.indentLevel), [0, 1, 1])
            XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 1, in: after)?.itemIds, [rows[1].id])
            XCTAssertFalse(store.canUndo)
        }
    }

    func testDroppingSelectedSiblingsAtEndFindsParentAfterRemovingWholeSelection() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (0, true), (0, false), (0, false)], focus: 2)
        let ids = rows.map(\.id)
        let original = rows.map(TodoItemSnapshot.init)
        selectionManager.configureSelection(focusedItemId: .some(ids[3]), selectedItemIds: [ids[2], ids[3]])
        selectionManager.hidesCompletedItems = true
        let filtered = section.hidingCompleted()
        let module = makeModule(store: store)
        let index = filtered.sourceIndex(forVisibleIndex: filtered.items.count)
        XCTAssertEqual(index, 4)
        module.editorEntry.moveDraggedItem(ids[2], section.destination, index, 1)

        let after = store.items(in: section.destination)
        XCTAssertEqual(after.map(\.id), [0, 2, 3, 1].map { ids[$0] })
        XCTAssertEqual(after.map(\.indentLevel), [0, 1, 1, 0])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 0, in: after)?.itemIds, [ids[0], ids[2], ids[3]])
        XCTAssertEqual(selectionManager.visibleItems(in: after).map(\.id), [ids[0], ids[2], ids[3]])
        XCTAssertEqual(selectionManager.selectedItemIds, [ids[2], ids[3]])
        XCTAssertTrue(original[1].matchesUserState(of: rows[1]))
        XCTAssertTrue(store.undo())
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(zip(original, store.items(in: section.destination)).allSatisfy { $0.matchesUserState(of: $1) })
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), after.map(\.id))
    }

    func testSingleDropBeforeSkippedFirstChildKeepsItsParentAndRestoresRawLevelsOnUndo() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (2, false), (3, false), (0, false)], focus: 3)
        let ids = rows.map(\.id)
        let action = makeModule(store: store).editorEntry
        action.moveDraggedItem(ids[3], section.destination, 1, 1)
        let after = store.items(in: section.destination)
        XCTAssertEqual(after.map(\.id), [ids[0], ids[3], ids[1], ids[2]])
        XCTAssertEqual(after.map(\.indentLevel), [0, 1, 1, 3])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 1, in: after)?.itemIds, [ids[3]])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 2, in: after)?.itemIds, [ids[1], ids[2]])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 2, 3, 0])
        XCTAssertFalse(store.canUndo)
    }

    func testDropCannotSplitAnExistingBranchByTakingItsChildren() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, false), (0, false)], focus: 2)
        let move = TodoParentChildGroupMoveModule(store: store, selectionManager: selectionManager)
        let intent = TodoParentChildGroupMoveIntent.place(
            draggedItemId: rows[2].id, destination: section.destination, insertionIndex: 1, indentLevel: 0
        )
        XCTAssertEqual(move.availability(for: intent), .unavailable(nil))
        XCTAssertEqual(move.execute(intent), .noChange)
        XCTAssertEqual(store.items(in: section.destination).map(\.id), rows.map(\.id))
        XCTAssertFalse(store.canUndo)
    }

    func testDeepDropReservesRoomForAllDescendantsAndKeepsHiddenChildren() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (1, false), (2, false), (3, false), (0, false), (1, false), (1, true)
        ], focus: 4)
        selectionManager.hidesCompletedItems = true
        makeModule(store: store).editorEntry.moveDraggedItem(rows[4].id, section.destination, 4, 4)
        let after = store.items(in: section.destination)
        XCTAssertEqual(after.map(\.indentLevel), [0, 1, 2, 3, 3, 4, 4])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 4, in: after)?.itemIds, rows[4...].map(\.id))
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 1, 2, 3, 0, 1, 1])
        XCTAssertFalse(store.canUndo)
    }

    func testDroppingSelectedChildByItsHandleKeepsWholeParentGroupTogether() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, false), (1, true), (0, false)], focus: 1)
        let ids = rows.map(\.id)
        selectionManager.configureSelection(focusedItemId: .some(ids[1]), selectedItemIds: [ids[0], ids[1]])
        selectionManager.hidesCompletedItems = true
        makeModule(store: store).editorEntry.moveDraggedItem(ids[1], section.destination, 4, 0)
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [ids[3], ids[0], ids[1], ids[2]])
        XCTAssertEqual(moved.map(\.indentLevel), [0, 0, 1, 1])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 1, in: moved)?.itemIds, Array(ids[0...2]))
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 1, 1, 0])
    }

    func testFilteredMultiDropDoesNotMakeSeparateSelectedBlocksParentAndChild() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (0, true), (0, false), (1, true), (0, false), (1, false), (2, false)
        ], focus: 2, kind: .longTermImportant)
        let ids = rows.map(\.id)
        selectionManager.configureSelection(focusedItemId: .some(ids[2]), selectedItemIds: [ids[2], ids[5]])
        selectionManager.hidesCompletedItems = true
        makeModule(store: store).editorEntry.moveDraggedItem(ids[2], section.destination, 4, 1)
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [0, 2, 3, 5, 6, 1, 4].map { ids[$0] })
        XCTAssertEqual(moved.map(\.indentLevel), [0, 1, 2, 1, 2, 0, 0])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 1, in: moved)?.itemIds, [ids[2], ids[3]])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 3, in: moved)?.itemIds, [ids[5], ids[6]])
        XCTAssertEqual(selectionManager.visibleItems(in: moved).map(\.id), [0, 2, 5, 6, 4].map { ids[$0] })
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), ids)
        XCTAssertFalse(store.canUndo)
    }

    func testMultiDropAtMaximumDepthLeavesSelectedSiblingsUnderOneParent() throws {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (1, false), (2, false), (3, false), (0, false), (0, false), (1, true)
        ], focus: 4)
        let ids = rows.map(\.id)
        selectionManager.configureSelection(focusedItemId: .some(ids[4]), selectedItemIds: [ids[4], ids[5]])
        selectionManager.hidesCompletedItems = true
        let entry = makeModule(store: store).editorEntry
        let preview = try XCTUnwrap(entry.dropLayout(ids[4], destination: section.destination))
        let position = try XCTUnwrap(preview.position(before: 7, indentLevel: 4))
        XCTAssertEqual(position.indentLevels, [3, 3, 4])
        XCTAssertFalse(store.canUndo)
        entry.moveDraggedItem(ids[4], section.destination, 7, 4)
        let after = store.items(in: section.destination)
        XCTAssertEqual(after.map(\.indentLevel), [0, 1, 2, 3, 3, 3, 4])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 3, in: after)?.itemIds, [ids[3]])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 5, in: after)?.itemIds, [ids[5], ids[6]])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 1, 2, 3, 0, 0, 1])
        XCTAssertFalse(store.canUndo)
    }

    func testMovingSelectedSiblingsAboveParentCannotMakeOneOwnTheOther() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, false), (1, false)], focus: 1)
        let ids = rows.map(\.id)
        selectionManager.configureSelection(focusedItemId: .some(ids[1]), selectedItemIds: [ids[1], ids[2]])
        let module = makeModule(store: store)
        XCTAssertEqual(module.commandAvailability(.moveUp), .available)
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(module.perform(.moveUp), .performed)
        let after = store.items(in: section.destination)
        XCTAssertEqual(after.map(\.id), [ids[1], ids[2], ids[0]])
        XCTAssertEqual(after.map(\.indentLevel), [0, 0, 0])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 0, in: after)?.itemIds, [ids[1]])
        XCTAssertTrue(selectionManager.deleteItems([ids[1]], store: store))
        XCTAssertEqual(store.items(in: section.destination).map(\.id), [ids[2], ids[0]])
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.undo())
        let restored = store.items(in: section.destination)
        XCTAssertEqual(restored.map(\.id), ids)
        XCTAssertEqual(restored.map(\.indentLevel), [0, 1, 1])
        XCTAssertEqual(selectionManager.selectedItemIds, [ids[1], ids[2]])
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(in: section.destination).map(\.indentLevel), [0, 0, 0])
    }

    func testMenuMovesSelectedBranchesUpPastHiddenSiblingWithoutAdoptingEachOther() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, false), (2, false), (2, true), (1, true), (1, false), (2, false), (2, false)
        ], focus: 1)
        let ids = rows.map(\.id)
        selectionManager.hidesCompletedItems = true
        selectionManager.configureSelection(focusedItemId: .some(ids[4]), selectedItemIds: [ids[1], ids[4]])
        let module = makeModule(store: store)
        XCTAssertEqual(module.perform(.moveUp), .performed)
        let after = store.items(in: section.destination)
        XCTAssertEqual(after.map(\.id), [1, 2, 4, 5, 6, 0, 3].map { ids[$0] })
        XCTAssertEqual(after.map(\.indentLevel), [0, 1, 0, 1, 1, 0, 1])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 0, in: after)?.itemIds, [ids[1], ids[2]])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 2, in: after)?.itemIds, Array(ids[4...6]))
        XCTAssertEqual(selectionManager.visibleItems(in: after).map(\.id), [1, 4, 5, 6, 0].map { ids[$0] })
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), ids)
        XCTAssertEqual(rows.map(\.indentLevel), [0, 2, 2, 1, 1, 2, 2])
        XCTAssertFalse(store.canUndo)
    }

    func testCrossDayDropReservesDepthByGroupWhenSelectionStartsAtDifferentLevels() {
        let store = TodoStore.shared
        let (source, section) = outline([
            (0, false), (1, false), (0, false), (1, false), (2, false), (3, false), (4, false)
        ], focus: 1)
        let targetDay = date(year: 2026, month: 6, day: 1)
        let x = store.createItem(title: "X", dayDate: targetDay)
        let ids = source.map(\.id)
        store.undoManager.clear()
        selectionManager.configureSelection(focusedItemId: .some(ids[1]), selectedItemIds: [ids[1], ids[2]])
        let entry = makeModule(store: store).editorEntry
        entry.moveDraggedItem(ids[1], .scheduled(date: targetDay), 1, 1)
        let after = store.items(for: targetDay)
        XCTAssertEqual(after.map(\.id), [x.id] + ids.dropFirst())
        XCTAssertEqual(after.map(\.indentLevel), [0, 1, 0, 1, 2, 3, 4])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 0, in: after)?.itemIds, [x.id, ids[1]])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 2, in: after)?.itemIds, Array(ids[2...]))
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), ids)
        XCTAssertEqual(store.items(for: targetDay).map(\.id), [x.id])
        XCTAssertFalse(store.canUndo)
    }

    func testSelectedChildHandleCanDropTheWholeGroupUnderASkippedLevelNeighbor() {
        let store = TodoStore.shared
        let (source, section) = outline([(0, false), (1, false)], focus: 1)
        let day = date(year: 2026, month: 6, day: 1)
        let x = store.createItem(title: "X", dayDate: day)
        let y = store.createItem(title: "Y", dayDate: day, afterItem: x, indentLevel: 2)
        let ids = source.map(\.id)
        store.undoManager.clear()
        selectionManager.configureSelection(focusedItemId: .some(ids[1]), selectedItemIds: Set(ids))
        makeModule(store: store).editorEntry.moveDraggedItem(ids[1], .scheduled(date: day), 2, 3)
        let after = store.items(for: day)
        XCTAssertEqual(after.map(\.id), [x.id, y.id] + ids)
        XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: after), [0, 1, 2, 3])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 1, in: after)?.itemIds, [y.id] + ids)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), ids)
        XCTAssertEqual(store.items(for: day).map(\.indentLevel), [0, 2])
        XCTAssertFalse(store.canUndo)
    }

    func testCrossDayPointerBeyondTheHandleLimitDoesNotAdoptAnotherSelectedRoot() throws {
        let store = TodoStore.shared
        let (source, section) = outline([(0, false), (1, false), (0, false)], focus: 1)
        let day = date(year: 2026, month: 6, day: 1)
        let x = store.createItem(title: "X", dayDate: day)
        let ids = source.map(\.id)
        store.undoManager.clear()
        selectionManager.configureSelection(focusedItemId: .some(ids[1]), selectedItemIds: [ids[1], ids[2]])
        let entry = makeModule(store: store).editorEntry
        let target = TodoDropDestination.scheduled(date: day)
        let layout = try XCTUnwrap(entry.dropLayout(ids[1], destination: target))
        for requested in 1...5 {
            XCTAssertEqual(layout.position(before: 1, indentLevel: requested)?.indentLevels, [1, 0])
        }
        entry.moveDraggedItem(ids[1], target, 1, 2)
        let after = store.items(for: day)
        XCTAssertEqual(after.map(\.id), [x.id, ids[1], ids[2]])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 0, in: after)?.itemIds, [x.id, ids[1]])
        XCTAssertTrue(selectionManager.deleteItems([x.id], store: store))
        XCTAssertEqual(store.items(for: day).map(\.id), [ids[2]])
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), ids)
        XCTAssertFalse(store.canUndo)
    }

    func testHiddenChildFeedbackRespectsListAccessAndLeavesSelectionAndHistoryAlone() {
        let store = TodoStore.shared
        _ = outline([(0, false), (1, false)], focus: 1)
        let module = makeModule(store: store)
        let selection = TodoSelectionState(selectionManager: selectionManager)
        let entry = module.editorEntry.withBeforeExplicitAction { XCTFail("提示不应触发编辑收尾") }
        let stale = entry.validating(actions: { false }, input: { true })
        stale.reportDropRejection(.hiddenChildBlocksDrop)
        XCTAssertNil(module.feedbackPresenter.feedback)
        entry.reportDropRejection(.hiddenChildBlocksDrop)
        XCTAssertEqual(module.feedbackPresenter.feedback?.message, "此处有隐藏的子项，试试向左拖动")
        XCTAssertEqual(TodoSelectionState(selectionManager: selectionManager), selection)
        XCTAssertFalse(store.canUndo)
    }

    func testOvershootingASingleDropKeepsHiddenSiblingOrderAndRawIndentAcrossDays() throws {
        let store = TodoStore.shared
        let (source, section) = outline([(0, false)], focus: 0)
        let day = date(year: 2026, month: 6, day: 1)
        let a = store.createItem(title: "A", dayDate: day)
        let h = store.createItem(title: "H", isCompleted: true, dayDate: day, afterItem: a, indentLevel: 2)
        let original = TodoItemSnapshot(from: h)
        let target = TodoDropDestination.scheduled(date: day)
        let b = source[0]
        store.undoManager.clear()
        selectionManager.hidesCompletedItems = true
        let entry = makeModule(store: store).editorEntry
        let layout = try XCTUnwrap(entry.dropLayout(b.id, destination: target))
        for requested in 1...4 {
            let position = try XCTUnwrap(layout.position(before: 2, indentLevel: requested))
            XCTAssertEqual(position.index, 2)
            XCTAssertEqual(position.indentLevels, [1])
        }

        entry.moveDraggedItem(b.id, target, 2, 2)
        let after = store.items(for: day)
        XCTAssertEqual(after.map(\.id), [a.id, h.id, b.id])
        XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: after), [0, 1, 1])
        XCTAssertTrue(original.matchesUserState(of: h))
        XCTAssertEqual(selectionManager.visibleItems(in: after).map(\.id), [a.id, b.id])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), [b.id])
        XCTAssertEqual(store.items(for: day).map(\.indentLevel), [0, 2])
        XCTAssertFalse(store.canUndo)
    }

    func testMixedSelectionCrossDayDropFindsLegalPositionAfterHiddenChild() throws {
        let store = TodoStore.shared
        let (source, section) = outline([(0, false), (1, false), (2, false), (0, false)], focus: 2)
        let day = date(year: 2026, month: 6, day: 1)
        let x = store.createItem(title: "X", dayDate: day)
        let h = store.createItem(title: "H", isCompleted: true, dayDate: day, afterItem: x, indentLevel: 1)
        let ids = source.map(\.id)
        store.undoManager.clear()
        selectionManager.hidesCompletedItems = true
        selectionManager.configureSelection(focusedItemId: .some(ids[2]), selectedItemIds: [ids[2], ids[3]])
        let entry = makeModule(store: store).editorEntry
        let target = TodoDropDestination.scheduled(date: day)
        let preview = try XCTUnwrap(entry.dropLayout(ids[2], destination: target))
        for requested in 1...4 {
            let position = try XCTUnwrap(preview.position(before: 2, indentLevel: requested))
            XCTAssertEqual(position.index, 2)
            XCTAssertEqual(position.indentLevels, [1, 0])
        }
        entry.moveDraggedItem(ids[2], target, 2, 2)
        let after = store.items(for: day)
        XCTAssertEqual(after.map(\.id), [x.id, h.id, ids[2], ids[3]])
        XCTAssertEqual(after.map(\.indentLevel), [0, 1, 1, 0])
        XCTAssertEqual(selectionManager.visibleItems(in: after).map(\.id), [x.id, ids[2], ids[3]])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), ids)
        XCTAssertEqual(store.items(for: day).map(\.id), [x.id, h.id])
        XCTAssertFalse(store.canUndo)
    }

    func testFilteredMovePastSkippedLevelCannotAdoptThatRowUnderHiddenChild() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (3, false), (1, false), (2, true)], focus: 2)
        selectionManager.hidesCompletedItems = true
        let module = makeModule(store: store)
        XCTAssertEqual(module.perform(.moveUp, invocation: .keyboardShortcut), .performed)
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [0, 2, 3, 1].map { rows[$0].id })
        XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: moved), [0, 1, 2, 1])
        XCTAssertEqual(selectionManager.visibleItems(in: moved).map(\.id), [0, 2, 1].map { rows[$0].id })
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 3, 1, 2])
        XCTAssertFalse(store.canUndo)
    }

    func testFilteredBackspaceReturnsToVisiblePreviousRowAndDeletesFullGroup() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, true), (0, false), (1, true), (0, false)], focus: 2)
        let ids = rows.map(\.id)
        selectionManager.hidesCompletedItems = true
        let actions = makeModule(store: store).editorEntry
        XCTAssertTrue(actions.deletePressed(ids[2]))
        XCTAssertEqual(store.items(in: section.destination).map(\.id), [ids[0], ids[1], ids[4]])
        XCTAssertEqual(selectionManager.focusedItemId, ids[0])
        XCTAssertTrue(selectionManager.focusesText)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), ids)
        XCTAssertEqual(selectionManager.focusedItemId, ids[2])
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(selectionManager.focusedItemId, ids[0])
        XCTAssertEqual(selectionManager.selectedItemIds, [ids[0]])
    }

    func testFilteredBackspaceAtEndSkipsHiddenChildAndRestoresTextFocus() {
        let (rows, _) = outline([(0, false), (1, true), (0, false)], focus: 2)
        selectionManager.hidesCompletedItems = true
        XCTAssertTrue(makeModule(store: .shared).editorEntry.deletePressed(rows[2].id))
        XCTAssertEqual(selectionManager.focusedItemId, rows[0].id)
        XCTAssertEqual(selectionManager.lastSelectedId, rows[0].id)
        XCTAssertTrue(selectionManager.focusesText)
    }

    func testFilteredBackspaceSkipsParentThatOnlyBecomesHiddenAfterDeletion() {
        let (rows, _) = outline([(0, true), (1, false), (0, true), (0, false)], focus: 1, kind: .longTermUrgent)
        selectionManager.hidesCompletedItems = true
        XCTAssertTrue(makeModule(store: .shared).editorEntry.deletePressed(rows[1].id))
        XCTAssertEqual(selectionManager.focusedItemId, rows[3].id)
        XCTAssertTrue(selectionManager.focusesText)
    }

    func testFilteredMultiDeleteWithNoVisibleSurvivorClearsFocus() {
        let (rows, _) = outline([(0, true), (0, false), (0, false)], focus: 1)
        selectionManager.hidesCompletedItems = true
        selectionManager.configureSelection(focusedItemId: .some(rows[1].id), selectedItemIds: [rows[1].id, rows[2].id])
        XCTAssertTrue(makeModule(store: .shared).editorEntry.deletePressed(rows[1].id))
        XCTAssertNil(selectionManager.focusedItemId)
        XCTAssertTrue(selectionManager.selectedItemIds.isEmpty)
        XCTAssertTrue(TodoStore.shared.undo())
        XCTAssertEqual(selectionManager.selectedItemIds, [rows[1].id, rows[2].id])
    }

    func testFilteredTabIndentsUnderVisibleSiblingAndUndoesAsOneEdit() {
        let store = TodoStore.shared
        let (items, section) = outline([(0, false), (1, false), (1, true), (1, false), (0, false)], focus: 3)
        selectionManager.hidesCompletedItems = true
        let actions = makeModule(store: store).editorEntry
        let original = items.map(\.id)
        let selection = TodoSelectionState(selectionManager: selectionManager)
        let hidden = TodoItemSnapshot(from: items[2])

        actions.indent(items[3].id)

        let order = [0, 1, 3, 2, 4].map { original[$0] }
        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), order)
        XCTAssertEqual(moved.map(\.indentLevel), [0, 1, 2, 1, 0])
        XCTAssertTrue(hidden.matchesUserState(of: items[2]))
        XCTAssertEqual(TodoSelectionState(selectionManager: selectionManager), selection)
        let filtered = TodoEditorSectionSnapshot(
            section: DaySection(date: items[0].dayDate), items: moved, selectionManager: selectionManager
        ).hidingCompleted()
        XCTAssertEqual(filtered.items.map(\.id), [0, 1, 3, 4].map { original[$0] })

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), original)
        XCTAssertEqual(items.map(\.indentLevel), [0, 1, 1, 1, 0])
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), order)
        XCTAssertEqual(TodoSelectionState(selectionManager: selectionManager), selection)
    }

    func testFilteredTabPreservesSelectedTextAcrossUndoAndRedo() {
        let store = TodoStore.shared
        let (items, section) = outline([(0, false), (0, true), (0, false)], focus: 2, title: "布置设计海报")
        selectionManager.configureSelection(cursorPosition: 1, textSelectionLength: 2)
        let expected = TodoSelectionState(selectionManager: selectionManager)
        selectionManager.hidesCompletedItems = true
        let actions = makeModule(store: store).editorEntry

        actions.indent(items[2].id)

        XCTAssertEqual(store.items(in: section.destination).map(\.id), [items[0].id, items[2].id, items[1].id])
        XCTAssertEqual(TodoSelectionState(selectionManager: selectionManager), expected)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(TodoSelectionState(selectionManager: selectionManager), expected)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(TodoSelectionState(selectionManager: selectionManager), expected)
    }

    func testConsecutiveFilteredTabsUseCurrentLevelsBeforeTheNextRender() {
        let store = TodoStore.shared
        let (items, section) = outline([(0, false), (1, true), (0, false)], focus: 2)
        selectionManager.hidesCompletedItems = true
        let actions = makeModule(store: store).editorEntry

        actions.indent(items[2].id)
        actions.indent(items[2].id)

        XCTAssertEqual(items.map(\.indentLevel), [0, 1, 1])
        XCTAssertEqual(store.items(in: section.destination).map(\.id), items.map(\.id))
        XCTAssertTrue(store.undo())
        XCTAssertEqual(items.map(\.indentLevel), [0, 1, 0])
        XCTAssertFalse(store.canUndo)
    }

    func testFilteredTabCannotMakeAHiddenSkippedLevelTheParent() throws {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (0, false), (0, false)], focus: 2, title: "C")
        let entry = makeModule(store: store).editorEntry
        entry.indent(rows[1].id)
        entry.indent(rows[1].id)
        entry.toggleCompleted(rows[1].id)
        XCTAssertEqual(rows.map(\.indentLevel), [0, 2, 0])
        let filtered = TodoEditorSectionSnapshot(
            section: DaySection(date: rows[0].dayDate), items: rows, selectionManager: selectionManager
        ).hidingCompleted()
        XCTAssertEqual(filtered.items.map(\.id), [rows[0].id, rows[2].id])
        store.undoManager.clear()
        selectionManager.hidesCompletedItems = true

        entry.indent(rows[2].id)
        entry.indent(rows[2].id)

        let result = store.items(in: section.destination)
        XCTAssertEqual(result.map(\.id), rows.map(\.id))
        XCTAssertEqual(result.map(\.indentLevel), [0, 2, 1])
        XCTAssertEqual(TodoHierarchyBlockEngine.normalizedIndentLevels(in: result), [0, 1, 1])
        let hiddenBlock = try XCTUnwrap(TodoHierarchyBlockEngine.block(startingAt: 1, in: result))
        XCTAssertEqual(hiddenBlock.itemIds, [rows[1].id])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 2, 0])
        XCTAssertFalse(store.canUndo)
    }

    func testFilteredTabOnParentCannotNestAnOpenSiblingUnderItsHiddenChild() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, false), (1, true), (1, false)], focus: 0)
        selectionManager.hidesCompletedItems = true
        makeModule(store: store).editorEntry.indent(rows[0].id)
        let result = store.items(in: section.destination)
        XCTAssertEqual(result.map(\.indentLevel), [0, 1, 1])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 1, in: result)?.itemIds, [rows[1].id])
        XCTAssertEqual(selectionManager.visibleItems(in: result).map(\.id), [rows[0].id, rows[2].id])
        XCTAssertFalse(store.canUndo)
    }

    func testFilteredTabStillMovesAnIntactGroupWithATrailingHiddenChild() {
        let store = TodoStore.shared
        let (rows, _) = outline([(0, false), (1, true)], focus: 0)
        selectionManager.hidesCompletedItems = true
        makeModule(store: store).editorEntry.indent(rows[0].id)
        XCTAssertEqual(rows.map(\.indentLevel), [1, 2])
        XCTAssertEqual(selectionManager.visibleItems(in: rows).map(\.id), [rows[0].id])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(rows.map(\.indentLevel), [0, 1])
    }

    func testConsecutiveFilteredTabsCanReachAVisibleParentPastAHiddenBranch() {
        let store = TodoStore.shared
        let (items, section) = outline([(0, false), (1, false), (1, true), (0, false)], focus: 3)
        selectionManager.hidesCompletedItems = true
        let actions = makeModule(store: store).editorEntry

        actions.indent(items[3].id)
        actions.indent(items[3].id)

        XCTAssertEqual(store.items(in: section.destination).map(\.id), [0, 1, 3, 2].map { items[$0].id })
        XCTAssertEqual(items.map(\.indentLevel), [0, 1, 1, 2])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), items.map(\.id))
        XCTAssertEqual(items.map(\.indentLevel), [0, 1, 1, 1])
        XCTAssertTrue(store.undo())
        XCTAssertFalse(store.canUndo)
    }

    func testFilteredTabCanUseACompletedParentKeptVisibleByAnOpenChild() {
        let store = TodoStore.shared
        let (rows, section) = outline([(0, true), (1, false), (0, false)], focus: 2, title: "C")
        let entry = makeModule(store: store).editorEntry
        selectionManager.hidesCompletedItems = true
        let ids = rows.map(\.id)
        func items() -> [TodoItem] { store.items(in: section.destination) }

        // A 已勾选，未完成的 B 让它保留在列表里。C 应当接在 B 后面。
        entry.indent(ids[2])
        XCTAssertEqual(items().map(\.indentLevel), [0, 1, 1])
        XCTAssertTrue(store.undo())

        let hidden = store.createItem(title: "H", isCompleted: true, dayDate: rows[0].dayDate, afterItem: rows[1])
        store.undoManager.clear()
        let before = items().map(\.id)
        XCTAssertEqual(before, [ids[0], ids[1], hidden.id, ids[2]])
        XCTAssertEqual(selectionManager.visibleItems(in: items()).map(\.id), ids)
        entry.indent(ids[2])

        let moved = items()
        XCTAssertEqual(moved.map(\.id), ids + [hidden.id])
        XCTAssertEqual(moved.map(\.indentLevel), [0, 1, 1, 0])
        XCTAssertEqual(TodoHierarchyBlockEngine.block(startingAt: 0, in: moved)?.itemIds, ids)
        XCTAssertEqual(moved.filter(\.isCompleted).map(\.id), [ids[0], hidden.id])
        XCTAssertEqual(selectionManager.visibleItems(in: moved).map(\.id), ids)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(items().map(\.id), before)
        XCTAssertEqual(rows[2].indentLevel, 0)
        XCTAssertFalse(store.canUndo)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(items().map(\.id), ids + [hidden.id])
    }

    func testFilteredTabRejectsACompletedParentWhenItsWholeBranchIsHidden() {
        let store = TodoStore.shared
        let (rows, section) = outline([
            (0, true), (1, true), (0, true), (0, false)
        ], focus: 3, kind: .longTermUrgent, title: "C")
        selectionManager.hidesCompletedItems = true
        XCTAssertEqual(selectionManager.visibleItems(in: rows).map(\.id), [rows[3].id])
        makeModule(store: store).editorEntry.indent(rows[3].id)
        let result = store.items(in: section.destination)
        XCTAssertEqual(result.map(\.id), rows.map(\.id))
        XCTAssertEqual(result.map(\.indentLevel), [0, 1, 0, 0])
        XCTAssertEqual(selectionManager.visibleItems(in: result).map(\.id), [rows[3].id])
        XCTAssertFalse(store.canUndo)
    }

    func testFilteredTabWithoutVisibleSiblingDoesNotRevealAHiddenParent() {
        let store = TodoStore.shared
        let (items, section) = outline([(0, true), (0, false), (1, true), (1, false)], focus: 3)
        selectionManager.hidesCompletedItems = true
        let actions = makeModule(store: store).editorEntry
        actions.indent(items[3].id)
        selectionManager.restore(TodoSelectionState(focusing: items[1].id))
        actions.indent(items[1].id)
        XCTAssertEqual(store.items(in: section.destination).map(\.id), items.map(\.id))
        XCTAssertEqual(items.map(\.indentLevel), [0, 0, 1, 1])
        XCTAssertFalse(store.canUndo)
    }

    func testFilteredTabMovesLongTermSubtreePastHiddenSiblingsButAfterExistingChildren() {
        let store = TodoStore.shared
        let (items, section) = outline([
            (0, false), (1, true), (0, true), (1, true), (0, true), (0, false), (1, false), (2, true), (0, false)
        ], focus: 5, kind: .longTermImportant)
        selectionManager.hidesCompletedItems = true
        let actions = makeModule(store: store).editorEntry
        actions.indent(items[5].id)

        let moved = store.items(in: section.destination)
        XCTAssertEqual(moved.map(\.id), [0, 1, 5, 6, 7, 2, 3, 4, 8].map { items[$0].id })
        XCTAssertEqual(moved.map(\.indentLevel), [0, 1, 1, 2, 3, 0, 1, 0, 0])
        XCTAssertEqual(moved.filter(\.isCompleted).map(\.id), [1, 7, 2, 3, 4].map { items[$0].id })
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(in: section.destination).map(\.id), items.map(\.id))
        XCTAssertFalse(store.canUndo)
    }

    func testFilteredTabRespectsMaxDepthOfEntireSubtree() {
        let store = TodoStore.shared
        let (items, section) = outline([
            (0, false), (0, true), (0, false), (1, false), (2, false), (3, false), (4, true)
        ], focus: 2)
        selectionManager.hidesCompletedItems = true
        let actions = makeModule(store: store).editorEntry
        actions.indent(items[2].id)
        XCTAssertEqual(store.items(in: section.destination).map(\.id), items.map(\.id))
        XCTAssertEqual(items.map(\.indentLevel), [0, 0, 0, 1, 2, 3, 4])
        XCTAssertFalse(store.canUndo)
    }

    func testTabKeepsOriginalOrderWhenThePrecedingCompletedItemIsShown() {
        let store = TodoStore.shared
        let (items, section) = outline([(0, false), (0, true), (0, false)], focus: 2)
        let actions = makeModule(store: store).editorEntry
        actions.indent(items[2].id)
        XCTAssertEqual(store.items(in: section.destination).map(\.id), items.map(\.id))
        XCTAssertEqual(items.map(\.indentLevel), [0, 0, 1])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(items.map(\.indentLevel), [0, 0, 0])
    }

    private func outline(
        _ rows: [(level: Int, done: Bool)], focus: Int, kind: TodoContainerKind = .scheduled, title: String = ""
    ) -> ([TodoItem], TodoEditorSectionSnapshot) {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 31)
        var items: [TodoItem] = []
        for (index, row) in rows.enumerated() {
            items.append(store.createItem(
                title: index == focus ? title : "待办 \(index)", isCompleted: row.done, dayDate: day,
                afterItem: items.last, indentLevel: row.level, containerKind: kind
            ))
        }
        selectionManager.restore(TodoSelectionState(focusing: items[focus].id))
        store.undoManager.clear()
        return (items, TodoEditorSectionSnapshot(
            id: UUID(), title: "样例", destination: store.destination(for: items[focus]),
            items: items.map { TodoEditorItemSnapshot(item: $0, selectionManager: selectionManager) }
        ))
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.calendar = Calendar.current
        components.year = year
        components.month = month
        components.day = day
        return Calendar.current.date(from: components) ?? .now
    }

    private func makeModule(store: TodoStore) -> TodoListActionModule {
        TodoListActionModule(store: store, selectionManager: selectionManager)
    }
}
