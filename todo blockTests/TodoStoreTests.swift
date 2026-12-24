//
//  TodoStoreTests.swift
//  todo blockTests
//
//  Created by Claude on 2026/1/17.
//

import AppKit
import SwiftData
import XCTest
@testable import todo_block

/// 注意：本套件和 UndoManagerTests / TodoParentChildGroupMoveModuleTests 都依赖
/// `TodoStore.shared` 这一全局单例，靠 setUp 里 reset+initialize 隔离用例。
/// 此前提是 xcodebuild test 在 macOS 平台默认**串行**执行 test class — 不要在
/// scheme 里启用 parallel-testable（`-parallel-testing-enabled YES`），否则
/// 跨 class 并行会互相 reset 单例状态、产生 flake。
@MainActor
final class TodoStoreTests: XCTestCase {

    var descriptor: ModelContainer!

    private enum SimulatedSaveFailure: Error {
        case unavailable
    }

    @MainActor
    private final class SimulatedSaveGate {
        var shouldFail = true
    }

    override func setUp() async throws {
        // Use in-memory container for testing
        descriptor = try TestStore.memory()

        TodoStore.shared.reset()
        TodoStore.shared.initialize(with: descriptor.mainContext)

        // Clear shared store cache between tests (important because it's a singleton)
        // Since we re-initialize with a fresh context, it should reload from empty
    }
    
    func testWindowSeedingRequiresBothTheUITestFlagAndAnInMemoryStore() throws {
        let store = TodoStore.shared
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            store.reset()
            try? FileManager.default.removeItem(at: directory)
        }
        let disk = try TestStore.reopen(in: directory)
        let memory = try TestStore.memory()
        for (container, args) in [(disk, ["-UITestInMemoryStore", "-UITestSeedContent"]),
                                  (memory, ["-UITestSeedContent"])] {
            store.loadMainWindow(in: container.mainContext, arguments: args)
            XCTAssertTrue(store.validTodoItems.isEmpty)
            XCTAssertTrue(store.validDaySections.isEmpty)
            XCTAssertFalse(container.mainContext.hasChanges)
        }
    }

    func testReopeningAnEmptiedTestWindowDoesNotReseedItsContent() throws {
        let store = TodoStore.shared
        let container = try TestStore.memory()
        let args = ["-UITestInMemoryStore", "-UITestSeedCopyMarkdown"]
        store.loadMainWindow(in: container.mainContext, arguments: args)
        let seeded = store.todayItems()
        XCTAssertEqual(seeded.map(\.title), ["Alpha", "Beta", "Gamma"])
        XCTAssertTrue(store.deleteItemsAsBatch(seeded))
        XCTAssertTrue(store.flushPendingChangesSync())
        store.loadMainWindow(in: container.mainContext, arguments: args)
        XCTAssertTrue(store.validTodoItems.isEmpty)
        XCTAssertTrue(store.validDaySections.isEmpty)
    }

    func testLongTermCopyAndSelectAllUseTheirOwnOrderAndTheSameIDs() throws {
        let store = TodoStore.shared
        let urgent = store.createItem(title: "急", dayDate: .now, containerKind: .longTermUrgent)
        let important = store.createItem(title: "重", dayDate: .now, containerKind: .longTermImportant)
        let child = store.createItem(title: "子", dayDate: .now, indentLevel: 1, containerKind: .longTermImportant)
        let selected = TodoClipboardSelectionSnapshot(focusedItemId: urgent.id, selectedItemIds: [urgent.id, important.id])
        let exported = try XCTUnwrap(store.exportMarkdown(scope: .longTerm, selection: selected))
        let displayIDs = store.commandItems(in: .longTerm).map(\.id)
        XCTAssertEqual(displayIDs, [urgent.id, important.id, child.id])
        XCTAssertEqual(exported.ids, Set(displayIDs))
        XCTAssertEqual(MarkdownTodoCodec.decode(exported.markdown).map(\.title), ["重", "子", "急"])
    }

    func testOrderedRowsMatchLiveModelsAfterInterleavedEdits() throws {
        let store = TodoStore.shared
        let days = [Date(), Date().addingTimeInterval(172800)]
        let groups = days.map { day in (0..<13).map { store.createItem(title: String($0), dayDate: day) } }
        try descriptor.mainContext.save()
        for i in 0..<96 {
            let item = groups[i % 2][i * 7 % 13]
            item.sortOrder = Double(i % 5)
            item.indentLevel = i % 4
            item.title = "新内容 🌊 \(i)"
            item.isCompleted.toggle()
            for (day, items) in zip(days, groups) {
                let rows = store.orderedRows(in: .scheduled(date: day))
                let expected = items.sorted {
                    ($0.sortOrder, $0.id.uuidString) < ($1.sortOrder, $1.id.uuidString)
                }
                XCTAssertEqual(rows.map(\.row.id), expected.map(\.id))
                for (entry, model) in zip(rows, expected) {
                    XCTAssertTrue(entry.item === model)
                    XCTAssertTrue(entry.row.matchesUserState(of: model))
                    XCTAssertEqual(entry.row.updatedAt, model.updatedAt)
                }
            }
        }
    }

    func testFirstQueryDuringUncommittedDeletionDoesNotLoseRestoredItem() throws {
        let context = descriptor.mainContext
        let store = TodoStore.shared
        let day = Date()
        let item = store.createItem(title: "恢复", dayDate: day)
        try context.save()
        context.delete(item)
        XCTAssertTrue(store.items(for: day).isEmpty)
        context.rollback()
        XCTAssertEqual(store.items(for: day).map(\.id), [item.id])
    }

    func testCreateItem() {
        let store = TodoStore.shared
        let date = Date()
        
        let item = store.createItem(title: "Test Item", dayDate: date)
        
        XCTAssertEqual(item.title, "Test Item")
        XCTAssertEqual(store.items(for: date).count, 1)
        XCTAssertEqual(store.items(for: date).first?.id, item.id)
        XCTAssertTrue(store.todoItemsCache.keys.contains(item.id))
    }
    
    func testDeleteItem() {
        let store = TodoStore.shared
        let date = Date()
        let item = store.createItem(title: "To Delete", dayDate: date)
        
        XCTAssertEqual(store.items(for: date).count, 1)
        
        store.deleteItem(item)
        
        XCTAssertEqual(store.items(for: date).count, 0)
        XCTAssertFalse(store.todoItemsCache.keys.contains(item.id))
    }
    
    func testItemSorting() {
        let store = TodoStore.shared
        let date = Date()
        
        let item1 = store.createItem(title: "First", dayDate: date)
        // createItem automatically adds with sortOrder increment
        let item2 = store.createItem(title: "Second", dayDate: date)
        
        let items = store.items(for: date)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].id, item1.id)
        XCTAssertEqual(items[1].id, item2.id)
        XCTAssertLessThan(items[0].sortOrder, items[1].sortOrder)
    }
    
    func testIndent() {
        let store = TodoStore.shared
        let item = store.createItem(dayDate: Date())
        
        XCTAssertEqual(item.indentLevel, 0)
        
        item.indent()
        XCTAssertEqual(item.indentLevel, 1)
        
        item.indent()
        item.indent()
        item.indent()
        item.indent() // max 4
        XCTAssertEqual(item.indentLevel, TodoItem.maxIndentLevel)
        
        item.outdent()
        XCTAssertEqual(item.indentLevel, TodoItem.maxIndentLevel - 1)
    }

    func testCreateItemIndentLevelIsClampedToMaxLevel() {
        let store = TodoStore.shared
        let item = store.createItem(dayDate: Date(), indentLevel: 100)
        XCTAssertEqual(item.indentLevel, TodoItem.maxIndentLevel)
    }
    
    func testCompleteToggle() {
        let store = TodoStore.shared
        let item = store.createItem(dayDate: Date())
        
        XCTAssertFalse(item.isCompleted)
        
        store.toggleComplete(item)
        XCTAssertTrue(item.isCompleted)
        
        store.toggleComplete(item)
        XCTAssertFalse(item.isCompleted)
    }
    
    func testChildCompletionPropagation() {
        let store = TodoStore.shared
        let date = Date()
        
        /*
         Parent
           Child 1 (indent 1)
           Child 2 (indent 1)
         Sibling (indent 0)
         */
        
        let parent = store.createItem(title: "Parent", dayDate: date, indentLevel: 0)
        let child1 = store.createItem(title: "Child 1", dayDate: date, indentLevel: 1)
        let child2 = store.createItem(title: "Child 2", dayDate: date, indentLevel: 1)
        let sibling = store.createItem(title: "Sibling", dayDate: date, indentLevel: 0)
        
        // Completing parent should complete children
        store.toggleComplete(parent)
        
        XCTAssertTrue(parent.isCompleted)
        XCTAssertTrue(child1.isCompleted)
        XCTAssertTrue(child2.isCompleted)
        XCTAssertFalse(sibling.isCompleted) // Sibling unaffected
        
        // Uncompleting parent
        store.toggleComplete(parent)
        XCTAssertFalse(parent.isCompleted)
        XCTAssertFalse(child1.isCompleted)
        XCTAssertFalse(child2.isCompleted)
    }

    func testCarryOverMovesIncompleteTopLevelBlockWithNestedStructure() throws {
        let store = TodoStore.shared
        let previousDate = try XCTUnwrap(
            Calendar.current.date(byAdding: .day, value: -1, to: .now))
        let parent = store.createItem(title: "parent", dayDate: previousDate, indentLevel: 2)
        let child = store.createItem(
            title: "child", dayDate: previousDate, afterItem: parent, indentLevel: 4)
        let grandchild = store.createItem(
            title: "grandchild", dayDate: previousDate, afterItem: child, indentLevel: 2)
        store.undoManager.clear()

        let todaySection = try XCTUnwrap(store.carryOverIncompleteItems())
        let carriedItems = store.items(for: todaySection.date)

        XCTAssertEqual(carriedItems.map(\.title), ["parent", "child", "grandchild"])
        XCTAssertEqual(carriedItems.map(\.indentLevel), [0, 1, 2])

        XCTAssertTrue(store.undo())
        XCTAssertEqual(
            store.items(for: previousDate).map(\.indentLevel),
            [2, 4, 2]
        )
        XCTAssertEqual(grandchild.dayDate, Calendar.current.startOfDay(for: previousDate))
        XCTAssertFalse(store.canUndo)

        XCTAssertTrue(store.redo())
        XCTAssertEqual(
            store.items(for: todaySection.date).map(\.id),
            [parent.id, child.id, grandchild.id]
        )
    }

    func testCarryOverMovesReopenedChildAndKeepsCompletedParentAsContext() throws {
        let store = TodoStore.shared
        let previousDate = try XCTUnwrap(
            Calendar.current.date(byAdding: .day, value: -1, to: .now))
        let parent = store.createItem(title: "parent", dayDate: previousDate, indentLevel: 0)
        let child = store.createItem(
            title: "child", dayDate: previousDate, afterItem: parent, indentLevel: 1)
        parent.isCompleted = true
        child.isCompleted = false

        let todaySection = try XCTUnwrap(store.carryOverIncompleteItems())
        let todayItems = store.items(for: todaySection.date)
        XCTAssertEqual(todayItems.map(\.title), ["parent", "child"])
        XCTAssertEqual(todayItems.map(\.isCompleted), [true, false])
        XCTAssertEqual(todayItems.map(\.indentLevel), [0, 1])
        XCTAssertEqual(todayItems.last?.id, child.id)
        XCTAssertEqual(store.items(for: previousDate).map(\.id), [parent.id])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(for: previousDate).map(\.id), [parent.id, child.id])
    }

    func testCarryOverCopiesParentAndKeepsIncompleteDescendantStructure() throws {
        let store = TodoStore.shared
        let previousDate = try XCTUnwrap(
            Calendar.current.date(byAdding: .day, value: -1, to: .now))
        let parent = store.createItem(title: "parent", dayDate: previousDate, indentLevel: 0)
        let sibling = store.createItem(title: "sibling", dayDate: previousDate, afterItem: parent, indentLevel: 1)
        let completedChild = store.createItem(
            title: "completed", dayDate: previousDate, afterItem: sibling, indentLevel: 1)
        let incompleteGrandchild = store.createItem(
            title: "incomplete", dayDate: previousDate, afterItem: completedChild, indentLevel: 2)
        completedChild.isCompleted = true
        store.undoManager.clear()

        let todaySection = try XCTUnwrap(store.carryOverIncompleteItems())
        let carriedItems = store.items(for: todaySection.date)

        XCTAssertEqual(carriedItems.map(\.title), ["parent", "sibling", "completed", "incomplete"])
        XCTAssertEqual(carriedItems.map(\.indentLevel), [0, 1, 1, 2])
        XCTAssertEqual(store.items(for: previousDate).map(\.title), ["parent", "completed"])
        XCTAssertEqual(incompleteGrandchild.indentLevel, 2)

        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.items(for: todaySection.date).isEmpty)
        XCTAssertEqual(
            store.items(for: previousDate).map(\.title),
            ["parent", "sibling", "completed", "incomplete"]
        )

        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(for: todaySection.date).map(\.title), ["parent", "sibling", "completed", "incomplete"])
    }

    func testCarryOverWithNoEligibleContentKeepsRedoAndDoesNotCreateToday() throws {
        let store = TodoStore.shared
        let previousDate = try XCTUnwrap(
            Calendar.current.date(byAdding: .day, value: -1, to: .now)
        )
        _ = store.createItem(
            title: "completed",
            isCompleted: true,
            dayDate: previousDate
        )
        let futureDate = try XCTUnwrap(
            Calendar.current.date(byAdding: .day, value: 2, to: .now)
        )
        let temporary = store.createItem(title: "temporary", dayDate: futureDate)
        store.undoManager.clear()
        store.deleteItem(temporary)
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.canRedo)

        XCTAssertNil(store.carryOverIncompleteItems())

        XCTAssertTrue(store.canRedo)
        XCTAssertNotNil(store.todoItemsCache[temporary.id])
        XCTAssertTrue(store.todayItems().isEmpty)
        XCTAssertTrue(store.redo())
        XCTAssertNil(store.todoItemsCache[temporary.id])
    }

    func testAutomaticCarryOverWaitsForRedoButUserInitiatedCarryOverStartsNewDirection() throws {
        let store = TodoStore.shared
        let previousDate = try XCTUnwrap(
            Calendar.current.date(byAdding: .day, value: -1, to: .now)
        )
        let pending = store.createItem(title: "pending", dayDate: previousDate)
        let temporary = store.createItem(title: "temporary", dayDate: .now)
        store.undoManager.clear()
        store.deleteItem(temporary)
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.canRedo)

        XCTAssertNil(store.carryOverIncompleteItems(trigger: .automatic))
        XCTAssertTrue(Calendar.current.isDate(pending.dayDate, inSameDayAs: previousDate))
        XCTAssertTrue(store.canRedo)

        let todaySection = try XCTUnwrap(
            store.carryOverIncompleteItems(trigger: .userInitiated)
        )
        XCTAssertEqual(store.items(for: todaySection.date).map(\.id), [temporary.id, pending.id])
        XCTAssertFalse(store.canRedo)
        XCTAssertTrue(store.canUndo)
    }

    func testCarryOverRedoUsesRecordedItemsWithoutReevaluatingNewContent() throws {
        let store = TodoStore.shared
        let previousDate = try XCTUnwrap(
            Calendar.current.date(byAdding: .day, value: -1, to: .now)
        )
        let original = store.createItem(title: "original", dayDate: previousDate)
        let later = store.createItem(
            title: "later",
            isCompleted: true,
            dayDate: previousDate,
            afterItem: original
        )
        store.undoManager.clear()

        let todaySection = try XCTUnwrap(store.carryOverIncompleteItems())
        XCTAssertTrue(store.undo())
        later.isCompleted = false

        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(for: todaySection.date).map(\.id), [original.id])
        XCTAssertEqual(store.items(for: previousDate).map(\.id), [later.id])
    }

    func testMoveItemToEmptyMonthUsesClampedTodayDay() {
        let store = TodoStore.shared
        let today = date(year: 2026, month: 1, day: 31)

        let fallback = store.fallbackDateForEmptyMonth(
            year: 2026,
            month: 2,
            today: today
        )

        XCTAssertEqual(Calendar.current.component(.year, from: fallback), 2026)
        XCTAssertEqual(Calendar.current.component(.month, from: fallback), 2)
        XCTAssertEqual(Calendar.current.component(.day, from: fallback), 28)
    }

    func testInitializeReloadReplacesStaleCachesAfterExternalDeletion() throws {
        let store = TodoStore.shared
        let date = self.date(year: 2026, month: 2, day: 16)
        let created = store.createItem(title: "to-delete-externally", dayDate: date)
        XCTAssertEqual(store.items(for: date).map(\.id), [created.id])

        descriptor.mainContext.delete(created)
        try descriptor.mainContext.save()

        store.initialize(with: descriptor.mainContext)

        XCTAssertTrue(store.items(for: date).isEmpty)
        XCTAssertNil(store.todoItemsCache[created.id])
    }

    func testRestartKeepsSavedResultAndStartsWithEmptyHistory() throws {
        let store = TodoStore.shared
        let targetDate = date(year: 2026, month: 2, day: 20)
        let item = store.createItem(title: "restart", dayDate: targetDate)
        store.toggleComplete(item)
        XCTAssertTrue(store.flushPendingChangesSync())
        XCTAssertTrue(store.canUndo)

        store.reset()
        store.initialize(with: descriptor.mainContext)

        let restored = try XCTUnwrap(store.todoItemsCache[item.id])
        XCTAssertEqual(restored.title, "restart")
        XCTAssertTrue(restored.isCompleted)
        XCTAssertFalse(store.canUndo)
        XCTAssertFalse(store.canRedo)
    }

    func testItemsQuerySurvivesExternalDeletionWithoutReinitialize() throws {
        let store = TodoStore.shared
        let date = self.date(year: 2026, month: 2, day: 17)
        let created = store.createItem(title: "externally-deleted", dayDate: date)
        XCTAssertEqual(store.items(for: date).map(\.id), [created.id])

        descriptor.mainContext.delete(created)
        try descriptor.mainContext.save()

        XCTAssertTrue(store.items(for: date).isEmpty)
    }

    func testCreateItemInsertAtBeginningPlacesNewItemAtHead() {
        let store = TodoStore.shared
        let targetDate = date(year: 2026, month: 2, day: 16)
        let first = store.createItem(title: "first", dayDate: targetDate)
        _ = store.createItem(title: "second", dayDate: targetDate, afterItem: first)

        _ = store.createItem(
            title: "head",
            dayDate: targetDate,
            insertAtBeginning: true
        )

        XCTAssertEqual(store.items(for: targetDate).map(\.title), ["head", "first", "second"])
    }

    func testCanCopyAndExportInScheduledMonthScope() {
        let store = TodoStore.shared
        let targetDate = date(year: 2026, month: 2, day: 16)
        let inScope = store.createItem(title: "in-scope", dayDate: targetDate)
        _ = store.createItem(title: "out-scope", dayDate: date(year: 2026, month: 1, day: 1))

        let scope = TodoClipboardScope.scheduledMonth(year: 2026, month: 2)
        let snapshot = TodoClipboardSelectionSnapshot(
            focusedItemId: nil,
            selectedItemIds: [inScope.id]
        )

        XCTAssertTrue(store.canCopy(scope: scope, selection: snapshot))
        let markdown = store.exportMarkdown(scope: scope, selection: snapshot)?.markdown
        XCTAssertEqual(markdown, "- [ ] in-scope")
    }

    func testExportParentAndSelectedChildIncludesHierarchyOnce() {
        let store = TodoStore.shared
        let targetDate = date(year: 2026, month: 2, day: 16)
        let parent = store.createItem(title: "parent", dayDate: targetDate, indentLevel: 0)
        let child = store.createItem(
            title: "child",
            dayDate: targetDate,
            afterItem: parent,
            indentLevel: 1
        )
        _ = store.createItem(
            title: "grandchild",
            dayDate: targetDate,
            afterItem: child,
            indentLevel: 2
        )

        let payload = store.exportMarkdown(
            scope: .scheduledMonth(year: 2026, month: 2),
            selection: TodoClipboardSelectionSnapshot(
                focusedItemId: parent.id,
                selectedItemIds: [parent.id, child.id]
            )
        )

        XCTAssertEqual(
            payload?.markdown,
            """
            - [ ] parent
              - [ ] child
                - [ ] grandchild
            """
        )
    }

    func testImportMarkdownTightensJumpedIndentWithoutChangingOrder() {
        let store = TodoStore.shared
        let targetDate = date(year: 2026, month: 2, day: 16)
        let anchor = store.createItem(title: "anchor", dayDate: targetDate)

        let result = store.importMarkdown(
            """
                - [ ] parent
                        - [ ] child
                          - [ ] grandchild
            """,
            scope: .scheduledMonth(year: 2026, month: 2),
            selection: TodoClipboardSelectionSnapshot(
                focusedItemId: anchor.id,
                selectedItemIds: [anchor.id]
            )
        )

        let created = result?.createdItemIds.compactMap { store.todoItemsCache[$0] } ?? []
        XCTAssertEqual(created.map(\.title), ["parent", "child", "grandchild"])
        XCTAssertEqual(created.map(\.indentLevel), [0, 1, 2])
    }

    func testImportCompletedItemUndoRedoPreservesRecordedResult() {
        let store = TodoStore.shared
        store.undoManager.clear()

        let result = store.importMarkdown(
            "- [x] completed",
            scope: .scheduledMonth(year: 2026, month: 2),
            selection: TodoClipboardSelectionSnapshot(
                focusedItemId: nil,
                selectedItemIds: []
            )
        )
        guard let createdId = result?.createdItemIds.first else {
            return XCTFail("应创建已完成待办")
        }
        XCTAssertEqual(store.todoItemsCache[createdId]?.isCompleted, true)

        XCTAssertTrue(store.undo())
        XCTAssertNil(store.todoItemsCache[createdId])

        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.todoItemsCache[createdId]?.isCompleted, true)
    }

    func testImportMarkdownBatchAndSelectionUndoRedoAsOneStep() {
        let store = TodoStore.shared
        let targetDate = date(year: 2026, month: 2, day: 16)
        let anchor = store.createItem(title: "anchor", dayDate: targetDate)
        _ = store.createItem(title: "next", dayDate: targetDate, afterItem: anchor)
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(anchor.id), selectedItemIds: [anchor.id], lastSelectedId: .some(anchor.id), cursorPosition: 3)
        store.undoManager.clear()

        let result = store.importMarkdown(
            """
            - [ ] parent
                - [x] child
            """,
            scope: .scheduledMonth(year: 2026, month: 2),
            selection: TodoClipboardSelectionSnapshot(
                focusedItemId: anchor.id,
                selectedItemIds: [anchor.id]
            ),
            selectionManager: selectionManager
        )

        guard let result else { return XCTFail("应整批粘贴") }
        XCTAssertEqual(
            store.items(for: targetDate).map(\.title),
            ["anchor", "parent", "child", "next"]
        )
        XCTAssertEqual(selectionManager.selectedItemIds, Set(result.createdItemIds))
        XCTAssertEqual(selectionManager.focusedItemId, result.focusedItemId)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(for: targetDate).map(\.title), ["anchor", "next"])
        XCTAssertEqual(selectionManager.selectedItemIds, [anchor.id])
        XCTAssertEqual(selectionManager.focusedItemId, anchor.id)
        XCTAssertEqual(selectionManager.cursorPosition, 3)

        XCTAssertTrue(store.redo())
        XCTAssertEqual(
            store.items(for: targetDate).map(\.title),
            ["anchor", "parent", "child", "next"]
        )
        XCTAssertEqual(selectionManager.selectedItemIds, Set(result.createdItemIds))
        XCTAssertEqual(selectionManager.focusedItemId, result.focusedItemId)
    }

    func testInvalidImportLeavesNoSectionAndKeepsRedoPath() {
        let store = TodoStore.shared
        let original = store.createItem(title: "original", dayDate: date(year: 2026, month: 1, day: 1))
        store.undoManager.clear()
        store.deleteItem(original)
        XCTAssertTrue(store.undo())
        let sectionCountBefore = store.daySectionsCache.count
        XCTAssertTrue(store.canRedo)

        let result = store.importMarkdown(
            "not a todo",
            scope: .scheduledMonth(year: 2026, month: 9),
            selection: TodoClipboardSelectionSnapshot(focusedItemId: nil, selectedItemIds: [])
        )

        XCTAssertNil(result)
        XCTAssertEqual(store.daySectionsCache.count, sectionCountBefore)
        XCTAssertTrue(store.canRedo)
        XCTAssertTrue(store.redo())
        XCTAssertNil(store.todoItemsCache[original.id])
    }

    func testEmptyMonthPasteCreatesAndUndoRemovesDateSection() {
        let store = TodoStore.shared
        store.undoManager.clear()

        let result = store.importMarkdown(
            "- [ ] september",
            scope: .scheduledMonth(year: 2026, month: 9),
            selection: TodoClipboardSelectionSnapshot(focusedItemId: nil, selectedItemIds: [])
        )

        guard let createdId = result?.createdItemIds.first,
              let created = store.todoItemsCache[createdId]
        else { return XCTFail("应创建待办和日期") }
        let pastedDate = created.dayDate
        XCTAssertTrue(
            store.daySectionsCache.values.contains {
                Calendar.current.isDate($0.date, inSameDayAs: pastedDate)
            }
        )

        XCTAssertTrue(store.undo())
        XCTAssertNil(store.todoItemsCache[createdId])
        XCTAssertFalse(
            store.daySectionsCache.values.contains {
                Calendar.current.isDate($0.date, inSameDayAs: pastedDate)
            }
        )

        XCTAssertTrue(store.redo())
        XCTAssertNotNil(store.todoItemsCache[createdId])
        XCTAssertTrue(
            store.daySectionsCache.values.contains {
                Calendar.current.isDate($0.date, inSameDayAs: pastedDate)
            }
        )
    }

    func testFailedSplitLeavesItemUntouchedAndKeepsRedoPath() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 2, day: 16)
        let staleItem = store.createItem(title: "abcde", dayDate: day)
        store.undoManager.clear()
        store.deleteItem(staleItem)
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.canRedo)

        XCTAssertNil(
            store.splitItem(
                staleItem,
                newCurrentTitle: "ab",
                childTitle: "cde"
            )
        )

        XCTAssertEqual(store.items(for: day).map(\.title), ["abcde"])
        XCTAssertTrue(store.canRedo)
        XCTAssertTrue(store.redo())
        XCTAssertTrue(store.items(for: day).isEmpty)
    }

    func testCopyExportDoesNotClearRedoPath() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 2, day: 16)
        let item = store.createItem(title: "copy me", dayDate: day)
        store.undoManager.clear()
        store.deleteItem(item)
        XCTAssertTrue(store.undo())
        XCTAssertTrue(store.canRedo)

        XCTAssertNotNil(
            store.exportMarkdown(
                scope: .scheduledMonth(year: 2026, month: 2),
                selection: TodoClipboardSelectionSnapshot(
                    focusedItemId: item.id,
                    selectedItemIds: [item.id]
                )
            )
        )

        XCTAssertTrue(store.canRedo)
        XCTAssertTrue(store.redo())
        XCTAssertNil(store.todoItemsCache[item.id])
    }

    func testImportMarkdownScheduledMonthPrefersFocusedItem() {
        let store = TodoStore.shared
        let targetDate = date(year: 2026, month: 2, day: 16)
        let focused = store.createItem(title: "focus", dayDate: targetDate)
        _ = store.createItem(title: "tail", dayDate: targetDate, afterItem: focused)

        let result = store.importMarkdown(
            "- [ ] pasted",
            scope: .scheduledMonth(year: 2026, month: 2),
            selection: TodoClipboardSelectionSnapshot(
                focusedItemId: focused.id,
                selectedItemIds: []
            )
        )

        guard
            let result,
            let created = store.todoItemsCache[result.focusedItemId]
        else {
            XCTFail("Expected pasted item")
            return
        }

        XCTAssertEqual(result.createdItemIds, [created.id])
        XCTAssertTrue(Calendar.current.isDate(created.dayDate, inSameDayAs: targetDate))
        let orderedItems = store.items(for: targetDate)
        guard
            let focusedIndex = orderedItems.firstIndex(where: { $0.id == focused.id }),
            focusedIndex + 1 < orderedItems.count
        else {
            XCTFail("Expected focused item followed by pasted item")
            return
        }
        XCTAssertEqual(orderedItems[focusedIndex + 1].id, created.id)
    }

    func testImportMarkdownLongTermFallbacksToImportantContainer() {
        let store = TodoStore.shared
        let existing = store.createItem(
            title: "existing",
            dayDate: Date(),
            containerKind: .longTermImportant
        )

        let result = store.importMarkdown(
            "- [ ] pasted",
            scope: .longTerm,
            selection: TodoClipboardSelectionSnapshot(
                focusedItemId: nil,
                selectedItemIds: []
            )
        )

        guard
            let result,
            let created = store.todoItemsCache[result.focusedItemId]
        else {
            XCTFail("Expected pasted item")
            return
        }

        XCTAssertEqual(created.containerKind, .longTermImportant)
        XCTAssertEqual(store.longTermItems(isUrgent: false).map(\.id), [existing.id, created.id])
    }

    func testImportMarkdownTodayFallbacksToTodayTail() {
        let store = TodoStore.shared
        let todayExisting = store.createItem(title: "today-existing", dayDate: Date())

        let result = store.importMarkdown(
            "- [ ] pasted",
            scope: .today,
            selection: TodoClipboardSelectionSnapshot(
                focusedItemId: nil,
                selectedItemIds: []
            )
        )

        guard
            let result,
            let created = store.todoItemsCache[result.focusedItemId]
        else {
            XCTFail("Expected pasted item")
            return
        }

        XCTAssertEqual(store.todayItems().map(\.id), [todayExisting.id, created.id])
        XCTAssertTrue(Calendar.current.isDateInToday(created.dayDate))
    }

    func testUpdateSectionDateMovesIntoExistingEmptySection() throws {
        let store = TodoStore.shared
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            store.reset()
            try? FileManager.default.removeItem(at: directory)
        }
        let container = try TestStore.reopen(in: directory)
        store.initialize(with: container.mainContext)
        let sourceDate = date(year: 2026, month: 2, day: 15)
        let targetDate = date(year: 2026, month: 2, day: 18)

        let sourceSection = store.getOrCreateSection(for: sourceDate)
        let targetSection = store.getOrCreateSection(for: targetDate)
        sourceSection.title = "自定义标题"
        targetSection.title = "空分组"
        let originalSource = TodoDaySectionSnapshot(sourceSection)
        let originalTarget = TodoDaySectionSnapshot(targetSection)
        let moved = store.createItem(title: "to-move", dayDate: sourceDate)
        XCTAssertTrue(store.flushPendingChangesSync())
        store.undoManager.clear()

        XCTAssertTrue(store.canChangeSectionDate(from: sourceDate, to: targetDate))
        XCTAssertEqual(store.updateSectionDate(sourceSection, to: targetDate), .changed)

        XCTAssertTrue(Calendar.current.isDate(moved.dayDate, inSameDayAs: targetDate))
        XCTAssertNil(store.daySectionsCache[sourceSection.id])
        XCTAssertNotNil(store.daySectionsCache[targetSection.id])
        XCTAssertEqual(
            store.sections(year: 2026, month: 2)
                .filter { Calendar.current.isDate($0.date, inSameDayAs: targetDate) }
                .count,
            1
        )
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(for: sourceDate).map(\.id), [moved.id])
        XCTAssertTrue(store.items(for: targetDate).isEmpty)
        XCTAssertEqual(store.daySection(on: sourceDate).map(TodoDaySectionSnapshot.init), originalSource)
        XCTAssertEqual(store.daySection(on: targetDate).map(TodoDaySectionSnapshot.init), originalTarget)
        XCTAssertTrue(store.flushPendingChangesSync())
        let persisted = try ModelContext(container).fetch(FetchDescriptor<DaySection>())
        XCTAssertEqual(Set(persisted.map(\.id)), [originalSource.id, originalTarget.id])
        XCTAssertEqual(persisted.first { $0.id == originalSource.id }.map(TodoDaySectionSnapshot.init), originalSource)
        XCTAssertEqual(persisted.first { $0.id == originalTarget.id }.map(TodoDaySectionSnapshot.init), originalTarget)
        store.initialize(with: container.mainContext)
        XCTAssertEqual(store.daySection(on: targetDate).map(TodoDaySectionSnapshot.init), originalTarget)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(for: targetDate).map(\.id), [moved.id])
        XCTAssertTrue(store.flushPendingChangesSync())
    }

    func testUpdateSectionDatePreservesLegacyScheduledItemAndOriginalGroupOnUndoRedo() {
        let store = TodoStore.shared
        let sourceDate = date(year: 2026, month: 2, day: 15)
        let targetDate = date(year: 2026, month: 2, day: 18)
        let moved = store.createItem(title: "legacy", dayDate: sourceDate)
        moved.containerKindRaw = ""
        guard let source = store.daySection(on: sourceDate) else { return XCTFail("缺少源分组") }
        // 旧数据在记录日期时的时区和当前时区不同。
        let oldTimestamp = sourceDate.addingTimeInterval(3600)
        moved.dayDate = oldTimestamp
        source.date = oldTimestamp
        let before = TodoDaySectionSnapshot(source)
        store.undoManager.clear()

        XCTAssertEqual(store.updateSectionDate(source, to: targetDate), .changed)
        XCTAssertEqual(store.items(for: targetDate).map(\.id), [moved.id])
        let target = store.daySection(on: targetDate).map(TodoDaySectionSnapshot.init)
        XCTAssertNotNil(target)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.daySection(on: sourceDate).map(TodoDaySectionSnapshot.init), before)
        XCTAssertEqual(store.items(for: sourceDate).map(\.id), [moved.id])
        XCTAssertEqual(moved.dayDate, oldTimestamp)
        XCTAssertNil(store.daySection(on: targetDate))
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(for: targetDate).map(\.id), [moved.id])
        XCTAssertEqual(store.daySection(on: targetDate).map(TodoDaySectionSnapshot.init), target)
        XCTAssertEqual(moved.containerKindRaw, "")
    }

    func testUndoingLastItemDeletionKeepsPreviousDateChangeReversible() throws {
        let store = TodoStore.shared
        let sourceDate = date(year: 2026, month: 2, day: 15)
        let targetDate = date(year: 2026, month: 2, day: 18)
        let item = store.createItem(title: "to-move", dayDate: sourceDate)
        let itemId = item.id
        let source = try XCTUnwrap(store.daySection(on: sourceDate))
        source.title = "自定义标题"
        let sourceSnapshot = TodoDaySectionSnapshot(source)
        store.undoManager.clear()

        XCTAssertEqual(store.updateSectionDate(source, to: targetDate), .changed)
        let target = try XCTUnwrap(store.daySection(on: targetDate))
        let targetSnapshot = TodoDaySectionSnapshot(target)
        store.deleteItem(item)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.daySection(on: targetDate).map(TodoDaySectionSnapshot.init), targetSnapshot)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(for: sourceDate).map(\.id), [itemId])
        XCTAssertEqual(store.daySection(on: sourceDate).map(TodoDaySectionSnapshot.init), sourceSnapshot)
    }

    func testEmptyPlaceholderDoesNotBlockUndoOrRedoOfDateChange() throws {
        let store = TodoStore.shared
        let sourceDate = date(year: 2026, month: 2, day: 15)
        let targetDate = date(year: 2026, month: 2, day: 18)
        let item = store.createItem(title: "to-move", dayDate: sourceDate)
        let source = try XCTUnwrap(store.daySection(on: sourceDate))
        let sourceSnapshot = TodoDaySectionSnapshot(source)
        store.undoManager.clear()

        XCTAssertEqual(store.updateSectionDate(source, to: targetDate), .changed)
        let target = try XCTUnwrap(store.daySection(on: targetDate))
        let targetSnapshot = TodoDaySectionSnapshot(target)
        _ = store.getOrCreateSection(for: sourceDate)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(for: sourceDate).map(\.id), [item.id])
        XCTAssertEqual(store.daySection(on: sourceDate).map(TodoDaySectionSnapshot.init), sourceSnapshot)

        _ = store.getOrCreateSection(for: targetDate)
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(for: targetDate).map(\.id), [item.id])
        XCTAssertEqual(store.daySection(on: targetDate).map(TodoDaySectionSnapshot.init), targetSnapshot)
    }

    func testUpdateSectionDateRejectsOccupiedDateEvenWhenItsItemsAreCompleted() {
        let store = TodoStore.shared
        let sourceDate = date(year: 2026, month: 2, day: 15)
        let targetDate = date(year: 2026, month: 2, day: 18)
        let section = store.getOrCreateSection(for: sourceDate)
        let parent = store.createItem(title: "parent", dayDate: sourceDate)
        let child = store.createItem(title: "child", dayDate: sourceDate, indentLevel: 1)
        let existing = store.createItem(title: "completed", isCompleted: true, dayDate: targetDate)
        store.undoManager.clear()

        XCTAssertFalse(store.canChangeSectionDate(from: sourceDate, to: targetDate))
        XCTAssertEqual(store.updateSectionDate(section, to: targetDate), .targetDateOccupied)
        XCTAssertEqual(store.items(for: sourceDate).map(\.id), [parent.id, child.id])
        XCTAssertEqual(store.items(for: targetDate).map(\.id), [existing.id])
        XCTAssertFalse(store.canUndo)
    }

    func testCompletionReordersOnlyTheCurrentLongTermGroup() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 2, day: 15)
        let alreadyCompleted = store.createItem(
            title: "old completed", isCompleted: true, dayDate: day, containerKind: .longTermImportant
        )
        let nowCompleting = store.createItem(title: "A", dayDate: day, containerKind: .longTermImportant)
        let pending = store.createItem(title: "B", dayDate: day, containerKind: .longTermImportant)
        let urgent = store.createItem(title: "urgent", dayDate: day, containerKind: .longTermUrgent)
        let scheduled = store.createItem(title: "scheduled", dayDate: day)

        XCTAssertEqual(store.longTermItems(isUrgent: false).map(\.id), [alreadyCompleted.id, nowCompleting.id, pending.id])
        store.toggleComplete(nowCompleting)
        XCTAssertEqual(store.longTermItems(isUrgent: false).map(\.id), [pending.id, alreadyCompleted.id, nowCompleting.id])
        XCTAssertEqual(store.longTermItems(isUrgent: true).map(\.id), [urgent.id])
        XCTAssertEqual(store.items(for: day).map(\.id), [scheduled.id])
    }

    func testUpdateSectionDateUpdatesSectionWhenTargetMissing() {
        let store = TodoStore.shared
        let sourceDate = date(year: 2026, month: 2, day: 15)
        let targetDate = date(year: 2026, month: 2, day: 19)

        let section = store.getOrCreateSection(for: sourceDate)
        let moved = store.createItem(title: "to-update", dayDate: sourceDate)

        store.updateSectionDate(section, to: targetDate)

        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd"
        let updatedSection = store.sections(year: 2026, month: 2).first {
            Calendar.current.isDate($0.date, inSameDayAs: targetDate)
        }
        XCTAssertNotNil(updatedSection)
        XCTAssertEqual(updatedSection?.title, formatter.string(from: targetDate))
        XCTAssertTrue(Calendar.current.isDate(moved.dayDate, inSameDayAs: targetDate))

        XCTAssertTrue(store.undo())
        XCTAssertTrue(Calendar.current.isDate(moved.dayDate, inSameDayAs: sourceDate))
        XCTAssertTrue(store.redo())
        XCTAssertTrue(Calendar.current.isDate(moved.dayDate, inSameDayAs: targetDate))
    }

    func testIndentAndOutdentItemRegisterUndoAndClampAtBounds() {
        let store = TodoStore.shared
        let item = store.createItem(title: "indent", dayDate: Date())
        store.undoManager.clear()

        store.indentItem(item)
        XCTAssertEqual(item.indentLevel, 1)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(item.indentLevel, 0)

        store.indentItem(item)
        XCTAssertEqual(item.indentLevel, 1)
        store.outdentItem(item)
        XCTAssertEqual(item.indentLevel, 0)

        item.indentLevel = TodoItem.maxIndentLevel
        store.indentItem(item)
        XCTAssertEqual(item.indentLevel, TodoItem.maxIndentLevel)

        item.indentLevel = 0
        store.outdentItem(item)
        XCTAssertEqual(item.indentLevel, 0)
    }

    // MARK: - Persistence (Phase 1.A，保护 P0-2 拆分)

    /// 1. scheduleSave 在 0.3s debounce 后会自动落盘
    func testScheduleSaveEventuallyPersistsViaDebounce() async throws {
        let store = TodoStore.shared
        _ = store.createItem(title: "debounced", dayDate: Date())

        XCTAssertTrue(descriptor.mainContext.hasChanges, "前置：创建后应有 pending 变更")

        // 等待 debounce 完成。
        try await waitUntil {
            self.descriptor.mainContext.hasChanges == false && store.saveStatus == .saved
        }

        XCTAssertFalse(
            descriptor.mainContext.hasChanges,
            "debounce 后 scheduleSave 应已自动落盘"
        )
        XCTAssertNil(store.lastSaveError)
    }

    /// 2. flushPendingChangesSync 同步落盘 pending 变更并返回 true
    func testFlushPendingChangesSyncSavesAndReturnsTrue() {
        let store = TodoStore.shared
        _ = store.createItem(title: "to-flush", dayDate: Date())
        XCTAssertTrue(descriptor.mainContext.hasChanges)

        let didSave = store.flushPendingChangesSync()

        XCTAssertTrue(didSave)
        XCTAssertFalse(descriptor.mainContext.hasChanges, "flush 后不应再有 pending 变更")
        XCTAssertNil(store.lastSaveError)
    }

    func testSaveBurstSharesOneTaskAndAdvancesASlowerRetry() async throws {
        let store = TodoStore.shared
        store.saveRetryInterval = .seconds(30)
        store.saveAction = { _ in throw SimulatedSaveFailure.unavailable }
        let row = store.createItem(title: "first", dayDate: .now)
        XCTAssertFalse(store.flushPendingChangesSync())
        let retry = try XCTUnwrap(store.saveTask)
        store.saveAction = { try $0.save() }
        store.scheduleSave()
        XCTAssertTrue(retry.isCancelled)
        let burst = try XCTUnwrap(store.saveTask)
        for n in 1...100 {
            row.title = "edit-\(n)"
            store.scheduleSave()
            XCTAssertEqual(store.saveTask, burst)
        }
        try await waitUntil { store.saveStatus == .saved }
        XCTAssertNil(store.saveTask)
        XCTAssertFalse(descriptor.mainContext.hasChanges)
        XCTAssertEqual(row.title, "edit-100")
    }

    func testQueuedSavesCoalesceWithoutShowingAnUnsavedWarning() async throws {
        let store = TodoStore.shared
        let item = store.createItem(title: "initial", dayDate: .now)
        XCTAssertTrue(store.flushPendingChangesSync())

        var saveCount = 0
        store.saveAction = { context in
            saveCount += 1
            try context.save()
        }

        item.title = "first"
        store.scheduleSave()
        item.title = "second"
        store.scheduleSave()
        item.title = "third"
        store.scheduleSave()

        XCTAssertEqual(store.saveStatus, .queued)
        XCTAssertFalse(store.hasUnsavedChanges)

        try await waitUntil { saveCount == 1 && store.saveStatus == .saved }

        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(store.saveStatus, .saved)
        XCTAssertFalse(store.hasUnsavedChanges)
    }

    func testSaveFailureKeepsCompletedChangesAndHistoryUntilRetrySucceeds() async throws {
        let store = TodoStore.shared
        let item = store.createItem(title: "keep", dayDate: .now)
        XCTAssertTrue(store.flushPendingChangesSync())
        store.undoManager.clear()

        let gate = SimulatedSaveGate()
        store.saveAction = { context in
            if gate.shouldFail {
                throw SimulatedSaveFailure.unavailable
            }
            try context.save()
        }
        store.saveRetryInterval = .seconds(10)

        store.deleteItem(item)
        try await waitUntil { store.saveStatus == .unsaved }

        XCTAssertEqual(store.saveStatus, .unsaved)
        XCTAssertTrue(store.hasUnsavedChanges)
        XCTAssertNil(store.todoItemsCache[item.id])
        XCTAssertTrue(store.canUndo)

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.todoItemsCache[item.id]?.title, "keep")

        gate.shouldFail = false
        try await waitUntil { store.saveStatus == .saved }

        XCTAssertEqual(store.saveStatus, .saved)
        XCTAssertFalse(store.hasUnsavedChanges)
        XCTAssertEqual(store.todoItemsCache[item.id]?.title, "keep")
        XCTAssertFalse(descriptor.mainContext.hasChanges)
        let saved = try descriptor.mainContext.fetch(FetchDescriptor<TodoItem>())
        XCTAssertEqual(saved.filter { $0.id == item.id }.count, 1)
        XCTAssertTrue(store.canRedo)
        XCTAssertTrue(store.redo())
        XCTAssertTrue(store.canUndo)
    }

    func testSaveFailureThenUndoRebuildsTheDaySectionOnlyOnce() async throws {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 9, day: 18)
        let item = store.createItem(title: "restore section", dayDate: day)
        XCTAssertTrue(store.flushPendingChangesSync())
        store.undoManager.clear()

        let gate = SimulatedSaveGate()
        store.saveAction = { context in
            if gate.shouldFail {
                throw SimulatedSaveFailure.unavailable
            }
            try context.save()
        }
        store.saveRetryInterval = .seconds(10)

        store.deleteItem(item)
        try await waitUntil { store.saveStatus == .unsaved }

        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(for: day).map(\.id), [item.id])
        XCTAssertEqual(
            store.sections(year: 2026, month: 9)
                .filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
                .count,
            1
        )

        gate.shouldFail = false
        try await waitUntil { store.saveStatus == .saved }

        let savedSections = try descriptor.mainContext.fetch(FetchDescriptor<DaySection>())
        XCTAssertEqual(
            savedSections.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }.count,
            1
        )
        let savedItems = try descriptor.mainContext.fetch(FetchDescriptor<TodoItem>())
        XCTAssertEqual(savedItems.filter { $0.id == item.id }.count, 1)
    }

    func testSaveFailureThenUndoKeepsOtherUnpersistedItems() async throws {
        let store = TodoStore.shared
        let savedItem = store.createItem(title: "already saved", dayDate: date(year: 2026, month: 9, day: 19))
        XCTAssertTrue(store.flushPendingChangesSync())
        store.undoManager.clear()

        let gate = SimulatedSaveGate()
        store.saveAction = { context in
            if gate.shouldFail {
                throw SimulatedSaveFailure.unavailable
            }
            try context.save()
        }
        store.saveRetryInterval = .seconds(10)

        let unsavedItem = store.createItem(
            title: "still pending",
            dayDate: date(year: 2026, month: 9, day: 20)
        )
        try await waitUntil { store.saveStatus == .unsaved }

        store.deleteItem(savedItem)
        XCTAssertTrue(store.undo())

        XCTAssertEqual(store.todoItemsCache[savedItem.id]?.title, "already saved")
        XCTAssertEqual(store.todoItemsCache[unsavedItem.id]?.title, "still pending")

        gate.shouldFail = false
        try await waitUntil { store.saveStatus == .saved }

        let savedItems = try descriptor.mainContext.fetch(FetchDescriptor<TodoItem>())
        XCTAssertEqual(savedItems.filter { $0.id == savedItem.id }.count, 1)
        XCTAssertEqual(savedItems.filter { $0.id == unsavedItem.id }.count, 1)
    }

    func testSaveFailureThenUndoRestoresAnItemThatWasNeverSaved() async throws {
        let store = TodoStore.shared
        let gate = SimulatedSaveGate()
        store.saveAction = { context in
            if gate.shouldFail {
                throw SimulatedSaveFailure.unavailable
            }
            try context.save()
        }
        store.saveRetryInterval = .seconds(10)

        let item = store.createItem(
            title: "never saved",
            dayDate: date(year: 2026, month: 9, day: 21)
        )
        try await waitUntil { store.saveStatus == .unsaved }

        store.deleteItem(item)
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.todoItemsCache[item.id]?.title, "never saved")

        gate.shouldFail = false
        try await waitUntil { store.saveStatus == .saved }

        let savedItems = try descriptor.mainContext.fetch(FetchDescriptor<TodoItem>())
        XCTAssertEqual(savedItems.filter { $0.id == item.id }.count, 1)
    }

    func testFailedSaveAutomaticallyRetriesTheLatestState() async throws {
        let store = TodoStore.shared
        let gate = SimulatedSaveGate()
        var saveCount = 0
        store.saveAction = { context in
            saveCount += 1
            if gate.shouldFail {
                throw SimulatedSaveFailure.unavailable
            }
            try context.save()
        }
        store.saveRetryInterval = .milliseconds(50)

        let item = store.createItem(title: "latest", dayDate: .now)
        try await waitUntil { store.saveStatus == .unsaved && saveCount >= 2 }

        XCTAssertEqual(store.saveStatus, .unsaved)
        XCTAssertGreaterThanOrEqual(saveCount, 2)

        gate.shouldFail = false
        try await waitUntil { store.saveStatus == .saved }

        XCTAssertEqual(store.saveStatus, .saved)
        XCTAssertEqual(store.todoItemsCache[item.id]?.title, "latest")
        XCTAssertFalse(descriptor.mainContext.hasChanges)
    }

    func testTerminationIsBlockedUntilPendingChangesCanBeSaved() {
        let store = TodoStore.shared
        store.saveRetryInterval = .seconds(10)
        store.saveAction = { _ in
            throw SimulatedSaveFailure.unavailable
        }
        _ = store.createItem(title: "do not lose", dayDate: .now)

        XCTAssertFalse(store.prepareForTermination())
        XCTAssertEqual(store.saveStatus, .unsaved)
        XCTAssertTrue(store.hasUnsavedChanges)

        store.saveAction = { context in
            try context.save()
        }

        XCTAssertTrue(store.prepareForTermination())
        XCTAssertEqual(store.saveStatus, .saved)
        XCTAssertFalse(store.hasUnsavedChanges)
    }

    func testApplicationTerminationCancelsExitAndShowsNoticeWhenSaveFails() {
        let store = TodoStore.shared
        store.saveAction = { _ in
            throw SimulatedSaveFailure.unavailable
        }
        _ = store.createItem(title: "do not exit", dayDate: .now)

        var didShowNotice = false
        let delegate = TodoBlockApplicationDelegate()
        delegate.unsavedChangesAlertPresenter = {
            didShowNotice = true
        }

        let reply = delegate.applicationShouldTerminate(NSApplication.shared)

        XCTAssertEqual(reply, .terminateCancel)
        XCTAssertTrue(didShowNotice)
        XCTAssertTrue(store.hasUnsavedChanges)
    }

    private func waitUntil(
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        for _ in 0..<100 {
            if condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("等待保存状态变化超时")
    }

    // MARK: - Section maintenance (Phase 1.B，保护 P0-2 拆分)

    /// 3. getOrCreateSection 对同一日期幂等：只创建一次
    func testGetOrCreateSectionIsIdempotentForSameDate() {
        let store = TodoStore.shared
        let target = date(year: 2026, month: 5, day: 24)

        let s1 = store.getOrCreateSection(for: target)
        let s2 = store.getOrCreateSection(for: target)

        XCTAssertEqual(s1.id, s2.id, "同一日期应返回同一 section")
        let matching = store.sections(year: 2026, month: 5)
            .filter { Calendar.current.isDate($0.date, inSameDayAs: target) }
        XCTAssertEqual(matching.count, 1, "缓存内仅应留一份 section")
    }

    /// 4. initialize 时孤儿 section（无对应 scheduled item）应被清理
    func testInitializeCleansUpOrphanSections() throws {
        let context = descriptor.mainContext
        let orphanDate = date(year: 2026, month: 6, day: 1)

        // 直接通过 context 插入孤儿 section，绕过 store 的关联管理
        let orphan = DaySection(date: orphanDate, sortOrder: 1)
        context.insert(orphan)
        try context.save()

        // 重新 init store，触发 cleanupAllOrphanSections
        TodoStore.shared.reset()
        TodoStore.shared.initialize(with: context)

        let store = TodoStore.shared
        XCTAssertFalse(
            store.sections(year: 2026, month: 6)
                .contains { Calendar.current.isDate($0.date, inSameDayAs: orphanDate) },
            "孤儿 section 应在 initialize 时被清理"
        )
    }

    /// 5. cleanupSectionIfEmpty 反向：仍有 sibling item 时 section 必须保留
    func testDeleteItemKeepsSectionWhenSiblingsRemain() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 7, day: 10)

        let first = store.createItem(title: "first", dayDate: day)
        _ = store.createItem(title: "second", dayDate: day)

        store.deleteItem(first)

        XCTAssertEqual(store.items(for: day).count, 1, "应剩 1 条")
        XCTAssertTrue(
            store.sections(year: 2026, month: 7)
                .contains { Calendar.current.isDate($0.date, inSameDayAs: day) },
            "仍有 item，section 不应被清理"
        )
    }

    // MARK: - No-migration contract (Phase 1.E，保护 P0-6 删除迁移)

    /// 12. 现行 schema 数据 round-trip：raw="scheduled" 的 item 加载后能正常显示
    func testInitializeAcceptsCurrentSchemaItemsWithoutMigration() throws {
        let context = descriptor.mainContext
        let day = date(year: 2026, month: 8, day: 15)

        let item = TodoItem(
            title: "current schema",
            indentLevel: 0,
            sortOrder: 1,
            containerKindRaw: TodoContainerKind.scheduled.rawValue,
            dayDate: day
        )
        context.insert(item)
        try context.save()

        TodoStore.shared.reset()
        TodoStore.shared.initialize(with: context)

        let visible = TodoStore.shared.items(for: day)
        XCTAssertEqual(visible.map(\.id), [item.id])
        XCTAssertEqual(item.containerKind, .scheduled)
    }

    /// 13. 空 containerKindRaw 通过 getter `?? .scheduled` 兜底仍可见为 scheduled。
    /// 删除迁移后 raw 值不再被强制写回 "scheduled"，但 UI 行为不应变。
    func testInitializeFiltersLegacyEmptyContainerKindGracefully() throws {
        let context = descriptor.mainContext
        let day = date(year: 2026, month: 9, day: 1)

        let item = TodoItem(
            title: "legacy",
            indentLevel: 0,
            sortOrder: 1,
            containerKindRaw: "",  // 模拟 v1 数据
            dayDate: day
        )
        context.insert(item)
        try context.save()

        TodoStore.shared.reset()
        TodoStore.shared.initialize(with: context)

        // 通过 getter 兜底应被识别为 scheduled，能正常出现在 items(for:)
        XCTAssertEqual(item.containerKind, .scheduled)
        XCTAssertEqual(TodoStore.shared.items(for: day).map(\.id), [item.id])
    }

    func testDeleteParentDeletesDescendantsAndUndoRestoresWholeBlock() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 24)
        let parent = store.createItem(title: "parent", dayDate: day, indentLevel: 0)
        let child = store.createItem(
            title: "child",
            dayDate: day,
            afterItem: parent,
            indentLevel: 1
        )
        let grandchild = store.createItem(
            title: "grandchild",
            dayDate: day,
            afterItem: child,
            indentLevel: 2
        )
        _ = store.createItem(title: "tail", dayDate: day, afterItem: grandchild, indentLevel: 0)
        store.undoManager.clear()

        store.deleteItem(parent)

        XCTAssertEqual(store.items(for: day).map(\.title), ["tail"])
        XCTAssertTrue(store.undo())
        XCTAssertEqual(
            store.items(for: day).map(\.title),
            ["parent", "child", "grandchild", "tail"]
        )
        XCTAssertTrue(store.redo())
        XCTAssertEqual(store.items(for: day).map(\.title), ["tail"])
    }

    func testIndentAndOutdentParentMoveAllDescendantsBySameAmount() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 24)
        let parent = store.createItem(title: "parent", dayDate: day, indentLevel: 0)
        let child = store.createItem(title: "child", dayDate: day, afterItem: parent, indentLevel: 1)
        let grandchild = store.createItem(
            title: "grandchild",
            dayDate: day,
            afterItem: child,
            indentLevel: 2
        )
        store.undoManager.clear()

        store.indentItem(parent)
        XCTAssertEqual([parent.indentLevel, child.indentLevel, grandchild.indentLevel], [1, 2, 3])

        XCTAssertTrue(store.undo())
        XCTAssertEqual([parent.indentLevel, child.indentLevel, grandchild.indentLevel], [0, 1, 2])
        XCTAssertTrue(store.redo())
        XCTAssertEqual([parent.indentLevel, child.indentLevel, grandchild.indentLevel], [1, 2, 3])

        store.outdentItem(parent)
        XCTAssertEqual([parent.indentLevel, child.indentLevel, grandchild.indentLevel], [0, 1, 2])
    }

    func testToggleCompleteUsesNormalizedBlockForMalformedIndentation() {
        let store = TodoStore.shared
        let day = date(year: 2026, month: 5, day: 24)
        let parent = store.createItem(title: "parent", dayDate: day, indentLevel: 3)
        let child = store.createItem(title: "child", dayDate: day, afterItem: parent, indentLevel: 2)
        let tail = store.createItem(title: "tail", dayDate: day, indentLevel: 0)
        child.isCompleted = true
        store.undoManager.clear()

        store.toggleComplete(parent)

        XCTAssertTrue(parent.isCompleted)
        XCTAssertTrue(child.isCompleted)
        XCTAssertEqual(store.items(for: day).map(\.id), [tail.id, parent.id, child.id])
        XCTAssertEqual([parent.indentLevel, child.indentLevel], [0, 1])
        XCTAssertTrue(store.undo())
        XCTAssertFalse(parent.isCompleted)
        XCTAssertTrue(child.isCompleted)
        XCTAssertEqual(store.items(for: day).map(\.id), [parent.id, child.id, tail.id])
        XCTAssertEqual(parent.indentLevel, 3)
        XCTAssertEqual(child.indentLevel, 2)
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        let calendar = Calendar.current
        return calendar.startOfDay(for: calendar.date(from: components) ?? Date())
    }
}

extension TodoStoreTests {
    func testFailedSavePreservesSectionIdentityAndUndoOrder() throws {
        let store = TodoStore.shared
        let today = date(year: 2026, month: 10, day: 3)
        for deletePersisted in [false, true] {
            store.reset()
            let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer {
                store.reset()
                descriptor = nil
                try? FileManager.default.removeItem(at: directory)
            }
            descriptor = try TestStore.reopen(in: directory)
            descriptor.mainContext.autosaveEnabled = false
            store.initialize(with: descriptor.mainContext)
            let yesterday = date(year: 2026, month: 10, day: 2)
            let untouched = store.createItem(title: "previous", dayDate: yesterday)
            let previousID = untouched.id
            let stamp = untouched.updatedAt
            let older = store.createItem(title: "older", dayDate: yesterday)
            let olderID = older.id
            let empty = store.getOrCreateSection(for: date(year: 2026, month: 10, day: 1))
            XCTAssertTrue(store.flushPendingChangesSync())

            empty.title = "renamed"
            older.title = "edited"
            let retained = TodoDaySectionSnapshot(empty)
            let first = store.createItem(title: "first", dayDate: today)
            let firstID = first.id
            let second = store.createItem(title: "second", dayDate: today, afterItem: first)
            let secondID = second.id
            let section = try XCTUnwrap(store.daySection(on: today)).id
            store.saveAction = { _ in throw SimulatedSaveFailure.unavailable }
            store.saveRetryInterval = .seconds(100)
            store.deleteItem(deletePersisted ? older : second)
            XCTAssertTrue(store.undo())
            store.saveAction = nil
            XCTAssertTrue(store.flushPendingChangesSync())

            XCTAssertEqual(store.daySection(on: today)?.id, section)
            XCTAssertEqual(store.daySection(on: retained.date).map(TodoDaySectionSnapshot.init), retained)
            XCTAssertEqual(store.todoItemsCache[previousID]?.updatedAt, stamp)
            XCTAssertEqual(store.items(for: today).map(\.id), [firstID, secondID])
            XCTAssertTrue(store.undo())
            XCTAssertTrue(store.undo())
            XCTAssertTrue(store.flushPendingChangesSync())
            let reopened = try TestStore.reopen(in: directory)
            let saved = try reopened.mainContext.fetch(FetchDescriptor<TodoItem>())
            XCTAssertEqual(Set(saved.map(\.id)), [previousID, olderID])
            XCTAssertEqual(saved.first { $0.id == previousID }?.updatedAt, stamp)
            XCTAssertEqual(saved.first { $0.id == olderID }?.title, "edited")
            let groups = try reopened.mainContext.fetch(FetchDescriptor<DaySection>())
            XCTAssertEqual(groups.first { $0.id == retained.id }.map(TodoDaySectionSnapshot.init), retained)
            XCTAssertNil(store.daySection(on: today))

            XCTAssertTrue(store.redo())
            XCTAssertTrue(store.redo())
            XCTAssertTrue(store.redo())
            XCTAssertEqual(store.daySection(on: today)?.id, section)
            XCTAssertEqual(store.items(for: today).map(\.id), deletePersisted ? [firstID, secondID] : [firstID])
            XCTAssertEqual(store.items(for: yesterday).map(\.id), deletePersisted ? [previousID] : [previousID, olderID])
        }
    }
}

extension TodoStoreTests {
    func testRepeatedFailedDeleteUndoPreservesOneSectionPerDayOnDisk() throws {
        let store = TodoStore.shared
        let today = date(year: 2026, month: 9, day: 20)
        let previous = date(year: 2026, month: 9, day: 19)
        enum Removal: CaseIterable { case delete, changeDay, moveToLongTerm }
        for removal in Removal.allCases {
            for flushAfterUndo in [false, true] {
                for deleteBoth in [false, true] {
                    store.reset()
                    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    defer {
                        store.reset()
                        descriptor = nil
                        try? FileManager.default.removeItem(at: directory)
                    }
                    descriptor = try TestStore.reopen(in: directory)
                    descriptor.mainContext.autosaveEnabled = false
                    store.initialize(with: descriptor.mainContext)
                    let a = store.createItem(title: "A", dayDate: today)
                    let b = store.createItem(title: "B", dayDate: previous)
                    XCTAssertTrue(store.flushPendingChangesSync())
                    let original = try XCTUnwrap(store.daySection(on: previous)).persistentModelID
                    store.saveAction = { _ in throw SimulatedSaveFailure.unavailable }
                    store.deleteItem(a)
                    switch removal {
                    case .delete: store.deleteItem(b)
                    case .changeDay:
                        let section = try XCTUnwrap(store.daySection(on: previous))
                        let next = date(year: 2026, month: 9, day: 21)
                        XCTAssertEqual(store.updateSectionDate(section, to: next), .changed)
                    case .moveToLongTerm:
                        let move = TodoParentChildGroupMoveModule(store: store, selectionManager: SelectionManager())
                        XCTAssertEqual(move.execute(.placeInSidebar(draggedItemId: b.id, destination: .longTerm)), .performed)
                    }
                    XCTAssertTrue(store.undo())
                    XCTAssertTrue(store.undo())
                    store.saveAction = nil
                    if flushAfterUndo {
                        XCTAssertTrue(store.flushPendingChangesSync())
                        XCTAssertEqual(store.daySection(on: previous)?.persistentModelID, original)
                    }
                    if deleteBoth {
                        XCTAssertTrue(store.deleteItemsAsBatch(store.validTodoItems))
                    } else {
                        store.deleteItem(try XCTUnwrap(store.items(for: previous).first))
                    }
                    _ = store.createItem(title: "C", dayDate: previous)
                    XCTAssertTrue(store.flushPendingChangesSync())
                    let reopened = try TestStore.reopen(in: directory)
                    let groups = try reopened.mainContext.fetch(FetchDescriptor<DaySection>())
                    XCTAssertEqual(Set(groups.map(\.id)), Set(store.validDaySections.map(\.id)))
                    XCTAssertEqual(groups.count, deleteBoth ? 1 : 2)
                    store.reset()
                    store.initialize(with: reopened.mainContext)
                    let before = TodoBackupWorkflow.makeExportDocument(from: store)
                    try TodoBackupImportPlanner.validate(before)
                    let recovery = TodoBackupRecoveryStore(directoryURL: directory.appending(path: "recovery"))
                    let extra = TodoItem(title: "imported", containerKindRaw: TodoContainerKind.longTermUrgent.rawValue)
                    let doc = TodoBackupDocument(
                        exportedAt: .now, items: [TodoBackupWorkflow.snapshot(item: extra)], daySections: [])
                    let plan = try TodoBackupWorkflow.previewImport(data: TodoBackupCodec.encode(doc), into: store)
                    XCTAssertEqual(try TodoBackupWorkflow.applyImport(plan: plan, into: store, recoveryStore: recovery), .applied)
                    try TodoBackupWorkflow.restoreLatestImportCheckpoint(into: store, recoveryStore: recovery)
                    let restored = try TestStore.reopen(in: directory)
                    store.initialize(with: restored.mainContext)
                    XCTAssertEqual(TodoBackupWorkflow.makeExportDocument(from: store, exportedAt: before.exportedAt), before)
                    XCTAssertEqual(store.items(for: previous).map(\.title), ["C"])
                }
            }
        }
    }
}
