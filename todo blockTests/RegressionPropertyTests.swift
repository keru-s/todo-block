import AppKit
import SwiftData
import XCTest
@testable import todo_block

@MainActor
final class RegressionPropertyTests: XCTestCase {
    private let store = TodoStore.shared
    private let day = Calendar.current.startOfDay(for: .now)
    private var container: ModelContainer!

    override func setUp() async throws {
        container = try TestStore.memory()
        store.reset()
        store.initialize(with: container.mainContext)
    }

    override func tearDown() async throws {
        store.reset()
        container = nil
    }

    func testStructuralShortcutsLeaveEveryMarkedRevisionAndHistoryIntact() {
        let rows = ["first", "focused", "last"].map { store.createItem(title: $0, dayDate: day) }
        store.undoManager.clear()
        let manager = SelectionManager()
        manager.handleSelect(item: rows[1], cursorPosition: 1)
        let before = TodoSelectionState(selectionManager: manager)
        let text = TodoEditorTextView()
        let module = TodoListActionModule(store: store, selectionManager: manager, activeTextViewProvider: { text })
        for input in ["中", "zhong", "候选词", "🌊e\u{301}"] {
            let range = text.hasMarkedText() ? text.markedRange() : NSRange(location: NSNotFound, length: 0)
            text.setMarkedText(input, selectedRange: NSRange(location: input.utf16.count, length: 0),
                               replacementRange: range)
            let marked = text.markedRange()
            for command in [TodoListCommand.moveUp, .moveDown, .toggleCompletion] {
                XCTAssertEqual(module.commandAvailability(command), .unavailable(nil))
                XCTAssertEqual(module.perform(command, invocation: .keyboardShortcut), .noChange)
                XCTAssertEqual(text.markedRange(), marked)
                XCTAssertTrue(text.hasMarkedText())
                XCTAssertEqual(text.string, input)
                XCTAssertEqual(store.items(for: day).map(\.id), rows.map(\.id))
                XCTAssertTrue(rows.allSatisfy { !$0.isCompleted })
                XCTAssertEqual(TodoSelectionState(selectionManager: manager), before)
                XCTAssertFalse(store.canUndo)
            }
        }
    }

    func testRangesFollowCurrentOrderVisibilityAndRestoredIdentities() {
        let selection = SelectionManager()
        let editor = TodoListActionModule(store: store, selectionManager: selection).editorEntry
        let first = store.createItem(title: "first", dayDate: day)
        let middle = store.createItem(title: "middle", dayDate: day, afterItem: first)
        let last = store.createItem(title: "last", dayDate: day, afterItem: middle)
        let ids = [first.id, middle.id, last.id]
        func check() {
            for filtered in [false, true] {
                selection.hidesCompletedItems = filtered
                let visible = store.items(for: day).filter { !filtered || !$0.isCompleted }.map(\.id)
                for origin in visible.indices {
                    for target in visible.indices {
                        let from = visible[origin], to = visible[target]
                        let expected = Set(visible[min(origin, target)...max(origin, target)])
                        editor.selectItem(from, shiftPressed: false, cursorPosition: 0)
                        editor.selectItem(to, shiftPressed: true, cursorPosition: 0)
                        XCTAssertEqual(selection.selectedItemIds, expected)
                        XCTAssertTrue(editor.beginDragSelection(from, nil))
                        editor.updateDragSelection(to)
                        XCTAssertEqual(selection.selectedItemIds, expected)
                        editor.endDragSelection()
                    }
                }
            }
        }
        check()
        store.toggleComplete(middle)
        check()
        store.deleteItem(middle)
        check()
        XCTAssertTrue(store.undo())
        check()
        XCTAssertTrue(store.undo())
        XCTAssertEqual(store.items(for: day).map(\.id), ids)
        check()
        XCTAssertTrue(store.redo())
        check()
    }

    func testSplitAndUndoPreserveTextIdentityAndIndentation() {
        let selection = SelectionManager()
        let editor = TodoListActionModule(store: store, selectionManager: selection).editorEntry
        for depth in 0...TodoItem.maxIndentLevel {
            for title in ["中文输入", "a🌊bc", "e\u{301}完成"] {
                let item = store.createItem(title: title, dayDate: day, indentLevel: depth)
                let id = item.id
                for offset in 1..<title.count {
                    let lhs = String(title.prefix(offset)), rhs = String(title.dropFirst(offset))
                    selection.handleSelect(item: item, cursorPosition: lhs.utf16.count)
                    store.undoManager.clear()
                    XCTAssertTrue(editor.enterPressed(id, .splitIntoChild(newCurrentTitle: lhs, childTitle: rhs)))
                    let rows = store.items(for: day)
                    guard rows.count == 2 else { return XCTFail("split \(title) at \(offset)") }
                    XCTAssertEqual(rows.map(\.title), [lhs, rhs])
                    XCTAssertEqual(rows[1].indentLevel, min(depth + 1, TodoItem.maxIndentLevel))
                    let child = rows[1].id
                    XCTAssertTrue(store.undo())
                    XCTAssertEqual(store.items(for: day).map(\.id), [id])
                    XCTAssertEqual(item.title, title)
                    XCTAssertEqual(item.indentLevel, depth)
                    XCTAssertFalse(store.canUndo)
                    XCTAssertTrue(store.redo())
                    XCTAssertEqual(store.items(for: day).map(\.id), [id, child])
                    XCTAssertTrue(store.undo())
                }
                store.deleteItem(item)
            }
        }
    }

    func testDictationRevisionsRemainOneStepPerSession() {
        let selection = SelectionManager()
        let editor = TodoListActionModule(store: store, selectionManager: selection).editorEntry
        for length in 1...8 {
            let item = store.createItem(title: "", dayDate: day)
            selection.handleSelect(item: item, cursorPosition: 0)
            store.undoManager.clear()
            let session = TodoTextInputSession.dictation(UUID())
            for n in 1...length {
                let text = String(repeating: n.isMultiple(of: 2) ? "候选" : "🌊", count: n)
                editor.titleChanged(item.id, TodoTextEditEvent(
                    beforeText: item.title, afterText: text,
                    beforeSelection: .init(location: item.title.utf16.count, length: 0),
                    afterSelection: .init(location: text.utf16.count, length: 0),
                    kind: n == 1 ? .insertion : .replacement, inputSession: session
                ))
                XCTAssertEqual(item.title, text)
            }
            editor.inputSessionEnded()
            let final = item.title
            XCTAssertTrue(store.undo())
            XCTAssertEqual(item.title, "")
            XCTAssertFalse(store.canUndo)
            XCTAssertTrue(store.redo())
            XCTAssertEqual(item.title, final)
            XCTAssertEqual(selection.cursorPosition, final.utf16.count)
        }
    }

    func testEndOfMonthBoundsAndTimeZoneRoundTrip() throws {
        let calendar = Calendar.current
        let source = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 1, day: 31)))
        for year in 2023...2028 {
            for month in 1...12 {
                let date = store.fallbackDateForEmptyMonth(year: year, month: month, today: source)
                let days = try XCTUnwrap(calendar.range(of: .day, in: .month, for: date))
                XCTAssertEqual(calendar.component(.day, from: date), days.count)
                XCTAssertEqual(calendar.component(.month, from: date), month)
                XCTAssertEqual(calendar.component(.year, from: date), year)
                let stamp = TodoBackupCalendarDate(date: date)
                for zone in [-11, 0, 8, 14] {
                    var other = calendar
                    other.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: zone * 3600))
                    let local = try XCTUnwrap(stamp.date(in: other))
                    XCTAssertEqual(TodoBackupCalendarDate(date: local, calendar: other), stamp)
                }
            }
        }
    }

    func testBackupConflictResolutionAcrossTimestampOffsets() throws {
        for delta in -2...2 {
            let id = UUID()
            func item(_ id: UUID, _ title: String, _ offset: Int) -> TodoBackupItem {
                TodoBackupItem(id: id, title: title, isCompleted: false, indentLevel: 0, sortOrder: 1,
                               containerKind: .longTermImportant, dayDate: .init(date: day), createdAt: day,
                               updatedAt: day.addingTimeInterval(Double(offset)))
            }
            let local = item(UUID(), "same", 0)
            let incoming = item(UUID(), "same", 0)
            let snapshot = TodoBackupLocalSnapshot(items: [item(id, "old", 0), local], daySections: [])
            let document = TodoBackupDocument(exportedAt: day, items: [incoming, item(id, "new", delta)], daySections: [])
            let plan = try TodoBackupImportPlanner.makePlan(document: document, localSnapshot: snapshot)
            XCTAssertEqual(plan.localOnlyItemIDs, [local.id])
            XCTAssertEqual(plan.additions, [incoming])
            XCTAssertEqual(plan.updates.count, delta > 0 ? 1 : 0)
            XCTAssertEqual(plan.keptLocal.count, delta > 0 ? 0 : 1)
        }
    }

    func testKeyboardStepExchangesWholeSiblingBranchesAcrossTightGaps() throws {
        let manager = SelectionManager()
        let moves = TodoParentChildGroupMoveModule(store: store, selectionManager: manager)
        var sample = 0
        for depth in 0...3 {
            for children in [1, 2, 5] {
                for gap in [Double(5500).ulp, 0.001, 1000] {
                    sample += 1
                    let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: sample, to: day))
                    let levels = Array(0..<depth) + [depth, depth + 1, depth]
                        + Array(repeating: depth + 1, count: children) + [depth]
                    let rows = levels.enumerated().map { index, level in
                        let row = store.createItem(title: "row \(index)", dayDate: date, indentLevel: level)
                        row.sortOrder = 5500 + Double(index) * gap
                        return row
                    }
                    let original = rows.map(\.id)
                    let keys = rows.map(\.sortOrder)
                    let exchanged = Array(rows.prefix(depth)) + Array(rows[(depth + 2)..<(rows.count - 1)])
                        + Array(rows[depth..<(depth + 2)]) + [rows.last!]
                    let expectedIDs = exchanged.map(\.id)
                    let expectedLevels = exchanged.map(\.indentLevel)
                    for direction in [TodoParentChildGroupMoveDirection.up, .down] {
                        let root = rows[direction == .up ? depth + 2 : depth]
                        manager.handleSelect(item: root, cursorPosition: 2)
                        let before = TodoSelectionState(selectionManager: manager)
                        store.undoManager.clear()
                        XCTAssertEqual(moves.execute(.step(itemId: root.id, direction: direction)), .performed)
                        let result = store.items(for: date)
                        XCTAssertEqual(result.map(\.id), expectedIDs)
                        XCTAssertEqual(result.map(\.indentLevel), expectedLevels)
                        let sorted = result.map(\.sortOrder)
                        XCTAssertTrue(zip(sorted, sorted.dropFirst()).allSatisfy(<))
                        XCTAssertEqual(manager.cursorPosition, 2)
                        XCTAssertTrue(store.undo())
                        XCTAssertEqual(store.items(for: date).map(\.id), original)
                        XCTAssertEqual(rows.map(\.sortOrder), keys)
                        XCTAssertEqual(TodoSelectionState(selectionManager: manager), before)
                        XCTAssertFalse(store.canUndo)
                    }
                }
            }
        }
    }

    func testInsertionBetweenAdjacentDoublesRemainsStrictAndUndoable() throws {
        for exponent in [-5, 0, 10, 50] {
            let lower = pow(2.0, Double(exponent))
            let date = day.addingTimeInterval(Double(exponent) * 86400)
            let a = store.createItem(title: "a", dayDate: date)
            let b = store.createItem(title: "b", dayDate: date)
            let c = store.createItem(title: "c", dayDate: date)
            a.sortOrder = lower
            b.sortOrder = lower.nextUp
            c.sortOrder = lower * 2
            let before = [a,b,c].map(TodoItemSnapshot.init)
            let moves = TodoParentChildGroupMoveModule(store: store, selectionManager: SelectionManager())
            for action in 0...4 {
                store.undoManager.clear()
                let expected: [String]
                switch action {
                case 0:
                    _ = store.createItem(title: "x", dayDate: date, afterItem: a)
                    expected = ["a","x","b","c"]
                case 1:
                    _ = store.splitItem(a, newCurrentTitle: "x", childTitle: "y")
                    expected = ["x","y","b","c"]
                case 2:
                    _ = store.importMarkdown("- [ ] x\n- [ ] y", scope: .day(date),
                        selection: TodoClipboardSelectionSnapshot(focusedItemId: a.id, selectedItemIds: [a.id]))
                    expected = ["a","x","y","b","c"]
                case 3:
                    XCTAssertEqual(moves.execute(.step(itemId: c.id, direction: .up)), .performed)
                    expected = ["a","c","b"]
                default:
                    XCTAssertEqual(moves.execute(.place(draggedItemId: c.id, destination: .scheduled(date: date),
                                                        insertionIndex: 1, indentLevel: 0)), .performed)
                    expected = ["a","c","b"]
                }
                let rows = store.items(for: date)
                let keys = rows.map(\.sortOrder)
                guard rows.map(\.title) == expected, keys.allSatisfy(\.isFinite),
                      zip(keys, keys.dropFirst()).allSatisfy(<) else {
                    return XCTFail("action=\(action) lower=\(lower) keys=\(keys)")
                }
                let ids = rows.map(\.id)
                XCTAssertTrue(store.undo())
                XCTAssertTrue(zip(before, store.items(for: date)).allSatisfy { $0.matchesUserState(of: $1) })
                XCTAssertFalse(store.canUndo)
                XCTAssertTrue(store.redo())
                XCTAssertEqual(store.items(for: date).map(\.id), ids)
                XCTAssertTrue(store.undo())
            }
        }
    }

    func testInsertAboveInLongTermListIgnoresCreationDay() {
        for kind in [TodoContainerKind.longTermImportant, .longTermUrgent] {
            let a = store.createItem(title: "a", dayDate: day, containerKind: kind)
            let b = store.createItem(title: "b", dayDate: day.addingTimeInterval(-86400), containerKind: kind)
            let inserted = store.createItemBefore(b)
            XCTAssertEqual(store.longTermItems(isUrgent: kind == .longTermUrgent).map(\.id), [a.id, inserted.id, b.id])
            XCTAssertTrue(store.undo())
            XCTAssertEqual(store.longTermItems(isUrgent: kind == .longTermUrgent).map(\.id), [a.id, b.id])
        }
    }

    func testMenuDragReordersEveryPairOnlyWhilePopoverIsParticipating() throws {
        let selection = SelectionManager(historyContext: .menuBar)
        let menu = TodoListParticipationModule(actionModule: TodoListActionModule(
            store: store, selectionManager: selection, commandScope: .today, allowsSidebarMoves: false,
            todayProvider: { self.day }, activeTextViewProvider: { nil }
        ), participationIdentity: .menuBar, retainsHistoryRevealsWhileInactive: false)
        let ids = (0..<5).map { store.createItem(title: String($0), dayDate: day).id }
        let target = TodoDropDestination.scheduled(date: day)
        for index in ids.indices {
            for slot in 0...ids.count where slot != index && slot != index + 1 {
                store.undoManager.clear()
                menu.beginTemporaryParticipation()
                let entry = menu.editorEntry
                let id = ids[index]
                XCTAssertTrue(entry.prepareItemDrag(id))
                entry.moveDraggedItemToSidebar(id, .longTerm)
                XCTAssertFalse(store.canUndo)
                var expected = ids
                expected.remove(at: index)
                expected.insert(id, at: index < slot ? slot - 1 : slot)
                entry.moveDraggedItem(id, target, slot, 0)
                XCTAssertEqual(store.items(for: day).map(\.id), expected)
                XCTAssertTrue(store.undo())
                XCTAssertEqual(store.items(for: day).map(\.id), ids)
                menu.endTemporaryParticipation()
                entry.moveDraggedItem(id, target, slot, 0)
                XCTAssertFalse(store.canUndo)
                XCTAssertEqual(store.items(for: day).map(\.id), ids)
            }
        }
    }

    func testDaySwitchRejectsStaleMenuEntriesEvenAfterReturning() throws {
        var now = day
        let selection = SelectionManager(historyContext: .menuBar)
        let menu = TodoListParticipationModule(actionModule: TodoListActionModule(
            store: store, selectionManager: selection, commandScope: .today,
            todayProvider: { now }, activeTextViewProvider: { nil }
        ), participationIdentity: .menuBar)
        var stale = [(TodoEditorEntry, UUID)]()
        for offset in [0, 1, -1, 30, 365, 0, 1] {
            now = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: offset, to: day))
            if !stale.isEmpty {
                XCTAssertFalse(menu.validateDisplayedDate())
                XCTAssertEqual(menu.editorEntry.access, .readOnly)
                XCTAssertEqual(ActiveListCommandCoordinator.shared.perform(.selectAll), .noChange)
                menu.endTemporaryParticipation()
            }
            let row = store.createItem(title: String(offset), dayDate: now)
            menu.beginTemporaryParticipation()
            XCTAssertTrue(selection.selectedItemIds.isEmpty)
            XCTAssertEqual(menu.displayedDate, now)
            for (entry, id) in stale {
                entry.toggleCompleted(id)
                XCTAssertFalse(entry.enterPressed(id, .insertSiblingBelow))
                XCTAssertEqual(store.todoItemsCache[id]?.isCompleted, false)
            }
            XCTAssertEqual(ActiveListCommandCoordinator.shared.perform(.selectAll), .performed)
            XCTAssertEqual(selection.selectedItemIds, Set(store.items(for: now).map(\.id)))
            stale.append((menu.editorEntry, row.id))
        }
        menu.endTemporaryParticipation()
    }

    func testCompositionEmitsOnlyCommittedText() {
        for prefix in ["", "中", "🌊", "e\u{301}"] {
            for count in 1...5 {
                let text = TodoEditorTextView()
                text.string = prefix
                text.synchronizeReportedText(prefix)
                text.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
                var events = [TodoTextEditEvent]()
                text.onTextDidChange = { events.append($0) }
                for i in 1...count {
                    let replacement = i == 1 ? NSRange(location: NSNotFound, length: 0) : text.markedRange()
                    text.setMarkedText(String(repeating: "候", count: i),
                                       selectedRange: NSRange(location: i, length: 0), replacementRange: replacement)
                    XCTAssertTrue(text.hasMarkedText())
                    XCTAssertTrue(events.isEmpty)
                }
                text.unmarkText()
                XCTAssertEqual(events.map(\.beforeText), [prefix])
                XCTAssertEqual(events.map(\.afterText), [prefix + String(repeating: "候", count: count)])
            }
        }
    }

    func testExpiredDragEventsAndReplacedSidebarFrames() throws {
        let session = TodoEditorDragSession.shared
        session.clearSidebarTargets()
        defer { session.end(); session.clearSidebarTargets() }
        let interaction = TodoEditorContinuousInteraction()
        var stale = [TodoEditorContinuousInteractionToken]()
        for i in -6...6 {
            let id = UUID()
            let point = CGPoint(x: i * 170, y: i * 98)
            let frame = CGRect(origin: point, size: .init(width: 120, height: 22))
            let token = try XCTUnwrap(i.isMultiple(of: 2)
                ? interaction.beginItemDrag(itemId: id)
                : interaction.beginCrossItemSelection(itemId: id, sectionId: UUID()))
            XCTAssertNil(interaction.beginItemDrag(itemId: id))
            for old in stale {
                XCTAssertFalse(interaction.update(token: old, location: point, targetItemId: id))
                XCTAssertFalse(interaction.end(token: old))
                XCTAssertTrue(interaction.accepts(token: token, itemId: id))
            }
            session.registerSidebarTarget(.longTerm, frame: frame)
            session.begin(itemId: id, screenLocation: point)
            XCTAssertEqual(session.hoveredSidebarDestination, .longTerm)
            session.registerSidebarTarget(.longTerm, frame: frame.offsetBy(dx: 120, dy: 0))
            session.update(screenLocation: point)
            XCTAssertNil(session.hoveredSidebarDestination)
            session.update(screenLocation: CGPoint(x: frame.maxX, y: point.y))
            XCTAssertEqual(session.hoveredSidebarDestination, .longTerm)
            session.unregisterSidebarTarget(.longTerm)
            XCTAssertNil(session.hoveredSidebarDestination)
            session.end()
            XCTAssertFalse(session.isDragging)
            XCTAssertTrue(i.isMultiple(of: 3) ? interaction.cancel(token: token) : interaction.end(token: token))
            XCTAssertNil(interaction.activeState)
            stale.append(token)
        }
    }

    func testFailedSavesKeepLatestStateAndUndoAcrossRetries() throws {
        for count in 1...5 {
            let item = store.createItem(title: String(count), dayDate: day)
            let id = item.id
            XCTAssertTrue(store.flushPendingChangesSync())
            store.saveAction = { _ in throw CocoaError(.fileWriteUnknown) }
            store.deleteItem(item)
            for _ in 1...count {
                XCTAssertFalse(store.prepareForTermination())
                XCTAssertTrue(store.hasUnsavedChanges)
                XCTAssertNil(store.todoItemsCache[id])
            }
            XCTAssertTrue(store.undo())
            XCTAssertEqual(store.todoItemsCache[id]?.title, String(count))
            store.saveAction = nil
            XCTAssertTrue(store.prepareForTermination())
            store.initialize(with: container.mainContext)
            XCTAssertFalse(store.hasUnsavedChanges)
            XCTAssertEqual(store.items(for: day).filter { $0.id == id }.count, 1)
            XCTAssertTrue(store.redo())
            XCTAssertTrue(store.flushPendingChangesSync())
            XCTAssertTrue(store.items(for: day).isEmpty)
        }
    }

    func testCarryOverKeepsExactAncestryAndUndoAcrossCompletionMasks() throws {
        let previous = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: day))
        for mask in 0..<16 {
            store.reset()
            container = try TestStore.memory()
            store.initialize(with: container.mainContext)
            let levels = [0, 1, 2, 1]
            let paths = [[0], [0, 1], [0, 1, 2], [0, 3]]
            let rows = levels.indices.map { i in
                store.createItem(title: String(i), isCompleted: mask & (1 << i) != 0,
                                 dayDate: previous, indentLevel: levels[i])
            }
            let ids = rows.map(\.id)
            store.undoManager.clear()
            let completed = Set(rows.indices.filter { rows[$0].isCompleted })
            let left = Set(completed.flatMap { paths[$0] })
            let moved = Set(Set(rows.indices).subtracting(completed).flatMap { paths[$0] })
            store.carryOverIncompleteItems()
            for (date, expected) in [(previous, left), (day, moved)] {
                let result = store.items(for: date)
                XCTAssertEqual(result.map(\.title), expected.sorted().map(String.init))
                XCTAssertEqual(result.map(\.indentLevel), expected.sorted().map { levels[$0] })
                for (index, item) in zip(expected.sorted(), result) {
                    XCTAssertEqual(item.id == ids[index], date == previous || !left.contains(index))
                }
            }
            XCTAssertEqual(store.undo(), !moved.isEmpty)
            XCTAssertTrue(store.items(for: day).isEmpty)
            XCTAssertEqual(store.items(for: previous).map(\.id), ids)
        }
    }

    func testStartupKeepsOnlySectionsReferencedByScheduledRows() throws {
        let days = try (-1...1).map { try XCTUnwrap(Calendar.current.date(byAdding: .day, value: $0, to: day)) }
        for mask in 0..<8 {
            store.reset()
            container = try TestStore.memory()
            let context = container.mainContext
            var expected = Set<Date>()
            for (i, date) in days.enumerated() {
                context.insert(DaySection(date: date))
                context.insert(TodoItem(title: "long", containerKindRaw: TodoContainerKind.longTermUrgent.rawValue, dayDate: date))
                if mask & (1 << i) != 0 {
                    context.insert(TodoItem(title: "scheduled", isCompleted: i == 1, dayDate: date))
                    expected.insert(date)
                }
            }
            try context.save()
            store.initialize(with: context)
            for _ in 0..<2 {
                XCTAssertTrue(store.flushPendingChangesSync())
                XCTAssertEqual(Set(try context.fetch(FetchDescriptor<DaySection>()).map(\.date)), expected)
                XCTAssertEqual(store.validTodoItems.count, expected.count + days.count)
                store.cleanupAllOrphanSections()
            }
        }
    }

    func testCreatingInLegacyListWithoutSectionDoesNotInvalidateUndo() throws {
        for n in 1...4 {
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: n, to: day))
            let rows = (0..<n).map { TodoItem(title: String($0), sortOrder: Double($0), dayDate: date) }
            rows.forEach { container.mainContext.insert($0) }
            try container.mainContext.save()
            store.initialize(with: container.mainContext)
            XCTAssertNil(store.daySection(on: date))
            let item = store.createItem(title: "new", dayDate: date)
            let id = item.id
            guard store.undo() else { return XCTFail("count=\(n)") }
            XCTAssertEqual(store.items(for: date).map(\.id), rows.map(\.id))
            XCTAssertNotNil(store.daySection(on: date))
            XCTAssertTrue(store.redo())
            XCTAssertEqual(store.items(for: date).map(\.id), rows.map(\.id) + [id])
        }
    }

    func testDestinationIndexMatchesFullScanAcrossTransfersAndHistory() throws {
        let dates = try (-1...1).map { try XCTUnwrap(Calendar.current.date(byAdding: .day, value: $0, to: day)) }
        let destinations: [TodoDropDestination] = dates.map { .scheduled(date: $0) }
            + [.longTerm(isUrgent: false), .longTerm(isUrgent: true)]
        let actions = TodoParentChildGroupMoveModule(store: store, selectionManager: SelectionManager())
        func check() {
            let all = store.validTodoItems
            for destination in destinations {
                let expected = all.filter { row in
                    switch destination {
                    case .scheduled(let date):
                        row.containerKind == .scheduled && Calendar.current.isDate(row.dayDate, inSameDayAs: date)
                    case .longTerm(let urgent): row.containerKind == (urgent ? .longTermUrgent : .longTermImportant)
                    }
                }.sorted { $0.sortOrder < $1.sortOrder }
                XCTAssertEqual(store.items(in: destination).map(\.id), expected.map(\.id))
            }
        }
        let id = store.createItem(title: "traveler", dayDate: day).id
        for (index, destination) in destinations.enumerated() {
            _ = store.createItem(title: String(index), dayDate: dates[index % dates.count],
                                 containerKind: destination.containerKind)
            check()
        }
        for destination in destinations + destinations.reversed() {
            if let row = store.todoItemsCache[id], store.destination(for: row) == destination { continue }
            let action = TodoParentChildGroupMoveIntent.place(
                draggedItemId: id, destination: destination, insertionIndex: 0, indentLevel: 0
            )
            XCTAssertEqual(actions.execute(action), .performed)
            check()
            XCTAssertTrue(store.undo())
            check()
            XCTAssertTrue(store.redo())
            check()
            XCTAssertTrue(store.flushPendingChangesSync())
            store.initialize(with: container.mainContext)
            check()
        }
    }

    func testMultiSelectionCopyCutMoveAndStaleCommandsAcrossAllMasks() {
        let rows = (0...3).map { store.createItem(title: "row \($0)", dayDate: day) }
        let ids = rows.map(\.id)
        let manager = SelectionManager()
        let module = TodoListActionModule(store: store, selectionManager: manager, commandScope: .today,
                                          activeTextViewProvider: { nil })
        let moves = TodoParentChildGroupMoveModule(store: store, selectionManager: manager)
        for mask in 1...15 {
            let selected = rows.indices.filter { mask & (1 << $0) != 0 }
            let picked = selected.map { ids[$0] }
            let remaining = ids.filter { !picked.contains($0) }
            for focus in [picked.first, nil] {
                manager.configureSelection(focusedItemId: .some(focus), selectedItemIds: Set(picked),
                                           lastSelectedId: .some(picked.last), cursorPosition: 2, focusesText: false)
                let state = TodoSelectionState(selectionManager: manager)
                for direction in [TodoParentChildGroupMoveDirection.up, .down] {
                    let intent = TodoParentChildGroupMoveIntent.moveSelectedGroups(direction: direction)
                    let available = moves.availability(for: intent)
                    let result = moves.execute(intent)
                    XCTAssertEqual(available == .available, result == .performed)
                    let after = store.items(for: day).map(\.id)
                    XCTAssertEqual(after.filter { picked.contains($0) }, picked)
                    XCTAssertEqual(after.filter { !picked.contains($0) }, remaining)
                    XCTAssertEqual(TodoSelectionState(selectionManager: manager), state)
                    if result == .performed {
                        XCTAssertTrue(store.undo())
                        XCTAssertEqual(store.items(for: day).map(\.id), ids)
                        XCTAssertEqual(TodoSelectionState(selectionManager: manager), state)
                    }
                }
            }
            manager.configureSelection(focusedItemId: .some(picked.first), selectedItemIds: Set(picked),
                                       lastSelectedId: .some(picked.last), focusesText: false)
            store.undoManager.clear()
            XCTAssertEqual(module.perform(.copy), .performed)
            XCTAssertEqual(TodoListActionModule.pasteboard.string(forType: .string),
                           selected.map { "- [ ] row \($0)" }.joined(separator: "\n"))
            XCTAssertEqual(module.perform(.cut), .performed)
            XCTAssertEqual(store.items(for: day).map(\.id), remaining)
            XCTAssertTrue(store.undo())
            XCTAssertFalse(store.canUndo)
            XCTAssertEqual(store.items(for: day).map(\.id), ids)
            manager.configureSelection(selectedItemIds: Set(picked + [UUID()]))
            XCTAssertEqual(moves.execute(.moveSelectedGroups(direction: .up)), .rejected(.itemNoLongerAvailable))
            XCTAssertTrue(store.canRedo)
        }
    }

    func testHistoryObserversAddedDuringDeliveryStartOnTheNextRequest() {
        let coordinator = TodoHistoryPresentationCoordinator.shared
        let item = store.createItem(title: "sample", dayDate: day)
        var observations = [TodoHistoryPresentationObservation]()
        var counts = Array(repeating: 0, count: 9)
        let first = coordinator.observeRevealRequests {
            let next = observations.count
            observations.append(coordinator.observeRevealRequests { counts[next] += 1 })
        }
        defer { _ = first; observations.removeAll() }
        for iteration in counts.indices {
            coordinator.present(TodoHistoryApplicationResult(destination: .scheduled(date: day), itemId: item.id,
                                                              sourceHistoryContext: nil, sourceSelectionState: nil))
            XCTAssertEqual(counts, counts.indices.map { max(0, iteration - $0) })
        }
    }

    func testDeferredHistoryOnlyReachesItsOriginalWindowOnce() {
        for context in [TodoSelectionHistoryContext.mainWindow, .longTerm, .menuBar] {
            for n in 1...5 {
                let ids = (0..<n).map { _ in UUID() }
                let state = TodoSelectionState(focusedItemId: ids.first, selectedItemIds: Set(ids),
                    lastSelectedId: ids.last, cursorPosition: n, textSelectionLength: n - 1, focusesText: n == 1)
                SelectionManager.applyHistoryState(state, for: context)
                let other = SelectionManager(historyContext: .ephemeral(UUID()))
                other.activateHistoryContext()
                XCTAssertTrue(other.selectedItemIds.isEmpty)
                let owner = SelectionManager(historyContext: context)
                owner.activateHistoryContext()
                XCTAssertEqual(TodoSelectionState(selectionManager: owner), state)
                owner.clearAllSelection()
                owner.activateHistoryContext()
                XCTAssertTrue(owner.selectedItemIds.isEmpty)
            }
        }
    }

    func testChangingMonthKeepsOnlyCurrentCommandsAndTemporaryClaimsReturn() throws {
        let calendar = Calendar.current
        let selection = SelectionManager(historyContext: .mainWindow)
        let action = TodoListActionModule(store: store, selectionManager: selection,
            commandScope: .scheduledMonth(year: 2024, month: 12), activeTextViewProvider: { nil })
        let main = TodoListParticipationModule(actionModule: action, participationIdentity: .mainWindow)
        let menu = TodoListParticipationModule(actionModule: TodoListActionModule(
            store: store, selectionManager: SelectionManager(historyContext: .menuBar),
            commandScope: .today, activeTextViewProvider: { nil }), participationIdentity: .menuBar)
        main.appear(isActive: true)
        defer { main.update(isActive: false) }
        for month in 1...12 {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: month, day: 1)))
            let item = store.createItem(title: String(month), dayDate: date)
            menu.beginTemporaryParticipation()
            main.updateScope(.scheduledMonth(year: 2025, month: month))
            XCTAssertTrue(menu.isCurrentList)
            XCTAssertTrue(selection.selectedItemIds.isEmpty)
            menu.endTemporaryParticipation()
            XCTAssertTrue(main.isCurrentList)
            XCTAssertEqual(ActiveListCommandCoordinator.shared.perform(.toggleCompletion), .noChange)
            XCTAssertEqual(ActiveListCommandCoordinator.shared.perform(.selectAll), .performed)
            XCTAssertEqual(selection.selectedItemIds, [item.id])
        }
        XCTAssertTrue(store.validTodoItems.allSatisfy { !$0.isCompleted })
    }

    func testDateChangesSurviveEmptySectionsAndReload() throws {
        for offset in [-366, -28, 1, 29, 365] {
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: offset, to: day))
            for placeholder in [false, true] {
                store.reset()
                container = try TestStore.memory()
                store.initialize(with: container.mainContext)
                let row = store.createItem(title: "test", dayDate: day)
                let section = try XCTUnwrap(store.daySection(on: day))
                let original = section.id
                if placeholder { _ = store.getOrCreateSection(for: date) }
                store.undoManager.clear()
                XCTAssertEqual(store.updateSectionDate(section, to: date), .changed)
                let target = try XCTUnwrap(store.daySection(on: date)?.id)
                _ = store.getOrCreateSection(for: day)
                XCTAssertTrue(store.undo())
                XCTAssertEqual(store.items(for: day).map(\.id), [row.id])
                XCTAssertEqual(store.daySection(on: day)?.id, original)
                XCTAssertTrue(store.flushPendingChangesSync())
                store.initialize(with: container.mainContext)
                XCTAssertTrue(store.redo())
                XCTAssertEqual(store.daySection(on: date)?.id, target)
                XCTAssertEqual(store.items(for: date).map(\.id), [row.id])
                XCTAssertNil(store.daySection(on: day))
            }
        }
    }

    func testOnlyRejectionsAnnounceAndReplaceFeedback() {
        let reasons: [TodoListActionRejection] = [.finishCurrentInput, .openMainWindowForHistory,
            .itemNoLongerAvailable, .sectionDateOccupied, .hiddenChildBlocksDrop]
        for first in reasons {
            for next in reasons {
                var messages = [String]()
                let presenter = TodoListFeedbackPresenter(announce: { messages.append($0) })
                presenter.consume(.rejected(first))
                let id = presenter.feedback?.id
                presenter.consume(.performed)
                presenter.consume(.noChange)
                XCTAssertEqual(messages.count, 1)
                presenter.consume(.rejected(next))
                XCTAssertEqual(messages.count, 2)
                XCTAssertNotEqual(presenter.feedback?.id, id)
                XCTAssertEqual(presenter.feedback?.message, messages.last)
                presenter.clear()
                XCTAssertNil(presenter.feedback)
            }
        }
    }

    func testPreviewBootstrapAlwaysSharesAnIsolatedContainer() {
        let first = TodoPreviewSupport.bootstrap()
        for _ in 0..<12 {
            let next = TodoPreviewSupport.bootstrap()
            XCTAssertTrue(first === next)
            XCTAssertTrue(store.modelContext === first.mainContext)
            XCTAssertTrue(next.configurations.allSatisfy(\.isStoredInMemoryOnly))
        }
    }

    func testInsertingFreshIDsCoalescesSavesAndBatchDeletesPublishOnce() throws {
        for count in [2, 5, 20] {
            var saves = 0
            store.saveAction = { context in
                saves += 1
                try context.save()
            }
            let rows = (0..<count).map { store.createItem(title: String($0), dayDate: day) }
            let ids = rows.map(\.id)
            XCTAssertEqual(saves, 0)
            XCTAssertTrue(store.flushPendingChangesSync())
            XCTAssertEqual(saves, 1)
            let version = store.refreshTrigger
            XCTAssertTrue(store.deleteItemsAsBatch(rows))
            XCTAssertEqual(store.refreshTrigger, version + 1)
            XCTAssertTrue(store.undo())
            XCTAssertTrue(store.flushPendingChangesSync())
            store.initialize(with: container.mainContext)
            XCTAssertEqual(store.items(for: day).map(\.id), ids)
            XCTAssertTrue(store.redo())
            XCTAssertTrue(store.flushPendingChangesSync())
            XCTAssertTrue(store.items(for: day).isEmpty)
            XCTAssertNil(store.daySection(on: day))
            store.saveAction = nil
        }
    }

    func testPasteFollowsFocusedCandidateOrLastSelectedRowInEachScope() throws {
        let calendar = Calendar.current
        let month = TodoClipboardScope.scheduledMonth(year: calendar.component(.year, from: day),
                                                       month: calendar.component(.month, from: day))
        for kind in [TodoContainerKind.scheduled, .longTermUrgent, .longTermImportant] {
            let rows = (0..<3).map { store.createItem(title: String($0), dayDate: day, containerKind: kind) }
            let ids = rows.map(\.id)
            let scopes: [TodoClipboardScope] = kind == .scheduled ? [.day(day), month] : [.longTerm]
            for scope in scopes {
                for mask in 1..<8 {
                    let selected = ids.indices.filter { mask & (1 << $0) != 0 }
                    for focus in [nil, UUID()] + ids.map(Optional.some) {
                        let anchor = selected.first { ids[$0] == focus } ?? selected.last!
                        let selection = TodoClipboardSelectionSnapshot(
                            focusedItemId: focus, selectedItemIds: Set(selected.map { ids[$0] })
                        )
                        let markdown = selected.map { "- [ ] \($0)" }.joined(separator: "\n")
                        let payload = try XCTUnwrap(store.exportMarkdown(scope: scope, selection: selection))
                        XCTAssertEqual(payload.markdown, markdown)
                        XCTAssertEqual(payload.ids, selection.selectedItemIds)
                        let inserted = try XCTUnwrap(store.importMarkdown("- [ ] x", scope: scope, selection: selection), "kind=\(kind), mask=\(mask)")
                        var expected = ids
                        expected.insert(inserted.focusedItemId, at: anchor + 1)
                        let destination = store.destination(for: rows[0])
                        XCTAssertEqual(store.items(in: destination).map(\.id), expected)
                        XCTAssertTrue(store.undo())
                        XCTAssertEqual(store.items(in: destination).map(\.id), ids)
                    }
                }
            }
        }
    }

    func testPendingDeletionsTrackReloadSaveFailureAndIdentityReuse() throws {
        struct Refused: Error {}
        for count in [1, 4, 32] {
            for reload in [false, true] {
                let rows = (0..<count).map { store.createItem(title: String($0), dayDate: day) }
                let ids = rows.map(\.id)
                XCTAssertTrue(store.flushPendingChangesSync())
                XCTAssertTrue(store.deleteItemsAsBatch(rows))
                store.saveAction = { _ in throw Refused() }
                XCTAssertFalse(store.flushPendingChangesSync())
                if reload { store.initialize(with: container.mainContext) }
                XCTAssertEqual(store.pendingDeletionIDs, Set(ids))
                var saves = 0
                store.saveAction = { context in saves += 1; try context.save() }
                let unrelated = store.createItem(title: "other", dayDate: day)
                let extraID = unrelated.id
                XCTAssertEqual(saves, 0)
                XCTAssertTrue(store.undo())
                XCTAssertTrue(store.undo())
                XCTAssertEqual(saves, 1)
                XCTAssertTrue(store.pendingDeletionIDs.isEmpty)
                XCTAssertTrue(store.flushPendingChangesSync())
                store.initialize(with: container.mainContext)
                XCTAssertEqual(store.items(for: day).map(\.id), ids)
                XCTAssertNil(store.todoItemsCache[extraID])
                store.saveAction = nil
                XCTAssertTrue(store.redo())
                XCTAssertTrue(store.flushPendingChangesSync())
                XCTAssertTrue(store.pendingDeletionIDs.isEmpty)
                XCTAssertTrue(store.items(for: day).isEmpty)
            }
        }
    }

    func testRangeAfterLosingAnchorDoesNotRetainInvisibleSelection() {
        let manager = SelectionManager()
        let editor = TodoListActionModule(store: store, selectionManager: manager).editorEntry
        let a = store.createItem(title: "A", dayDate: day)
        let b = store.createItem(title: "B", dayDate: day)
        for removed in [false, true] {
            manager.hidesCompletedItems = false
            editor.selectItem(a.id, shiftPressed: false, cursorPosition: 0)
            if removed { store.deleteItem(a) } else { store.toggleComplete(a) }
            manager.hidesCompletedItems = true
            editor.selectItem(b.id, shiftPressed: true, cursorPosition: 0)
            XCTAssertEqual(manager.selectedItemIds, [b.id])
            XCTAssertEqual(manager.lastSelectedId, b.id)
            XCTAssertTrue(store.undo())
        }
    }

    func testRestartAfterRapidCreateDeleteAndUndoKeepsUniqueIDs() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { store.reset(); container = nil; try? FileManager.default.removeItem(at: directory) }
        func reopen() throws {
            store.reset()
            container = try TestStore.reopen(in: directory)
            store.initialize(with: container.mainContext)
        }
        try reopen()
        for n in [1, 3, 10] {
            let rows = (0..<n).map { store.createItem(title: String($0), dayDate: day) }
            let ids = rows.map(\.id)
            XCTAssertTrue(store.prepareForTermination())
            XCTAssertTrue(store.deleteItemsAsBatch(rows))
            let extra = store.createItem(title: "extra", dayDate: day)
            XCTAssertEqual(store.items(for: day).map(\.id), [extra.id])
            XCTAssertTrue(store.undo())
            XCTAssertTrue(store.undo())
            XCTAssertTrue(store.prepareForTermination())
            try reopen()
            XCTAssertEqual(store.items(for: day).map(\.id), ids)
            XCTAssertEqual(store.validDaySections.count, 1)
            XCTAssertFalse(store.canUndo)
            XCTAssertTrue(store.deleteItemsAsBatch(store.items(for: day)))
            XCTAssertTrue(store.prepareForTermination())
            try reopen()
            XCTAssertTrue(store.validDaySections.isEmpty)
            XCTAssertTrue(store.validTodoItems.isEmpty)
        }
    }

    func testEnterThenTabAndUndoFollowCurrentRowAndSelection() {
        let manager = SelectionManager()
        let editor = TodoListActionModule(store: store, selectionManager: manager).editorEntry
        for depth in 0...TodoItem.maxIndentLevel {
            let parent = store.createItem(title: "ab", dayDate: day, indentLevel: depth)
            for nested in [false, true] {
                let next = store.createItem(title: "next", dayDate: day, afterItem: parent,
                                            indentLevel: nested ? 1 : 0)
                manager.handleSelect(item: parent, cursorPosition: 1)
                store.undoManager.clear()
                XCTAssertTrue(editor.enterPressed(parent.id, .insertSiblingBelow))
                let rows = store.items(for: day)
                guard rows.count == 3 else { return XCTFail("unexpected count") }
                let expected = min(4, depth + (nested ? 1 : 0))
                XCTAssertEqual(rows[1].indentLevel, expected)
                XCTAssertEqual(manager.focusedItemId, rows[1].id)
                editor.indent(rows[1].id)
                XCTAssertEqual(rows[1].indentLevel, min(4, expected + 1))
                XCTAssertEqual(parent.indentLevel, depth)
                if expected < 4 { XCTAssertTrue(store.undo()) }
                XCTAssertTrue(store.undo())
                XCTAssertEqual(store.items(for: day).map(\.id), [parent.id, next.id])
                XCTAssertEqual(manager.focusedItemId, parent.id)
                store.deleteItem(next)
            }
            store.deleteItem(parent)
        }
    }

    func testFilteredTabMovesAcrossHiddenGroupsAndPreservesEveryTextRange() throws {
        let selection = SelectionManager()
        selection.hidesCompletedItems = true
        let entry = TodoListActionModule(store: store, selectionManager: selection).editorEntry
        for count in 1...4 {
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: count, to: day))
            let anchor = store.createItem(title: "anchor", dayDate: date).id
            let hidden = (0..<count).map { index in
                store.createItem(title: "hidden", isCompleted: true, dayDate: date, indentLevel: index).id
            }
            let root = store.createItem(title: "abc", dayDate: date).id
            let child = store.createItem(title: "child", dayDate: date, indentLevel: 1).id
            let before = store.items(for: date).map(TodoItemSnapshot.init)
            for cursor in 0...3 {
                for length in 0...(3 - cursor) {
                    store.undoManager.clear()
                    selection.configureSelection(focusedItemId: .some(root), selectedItemIds: [root],
                                                 cursorPosition: cursor, textSelectionLength: length)
                    let original = TodoSelectionState(selectionManager: selection)
                    entry.indent(root)
                    XCTAssertEqual(store.items(for: date).map(\.id), [anchor, root, child] + hidden)
                    XCTAssertEqual(store.items(for: date).map(\.indentLevel), [0, 1, 2] + Array(0..<count))
                    XCTAssertEqual(TodoSelectionState(selectionManager: selection), original)
                    XCTAssertTrue(store.undo())
                    XCTAssertFalse(store.canUndo)
                    XCTAssertEqual(TodoSelectionState(selectionManager: selection), original)
                    XCTAssertTrue(before.allSatisfy { row in
                        store.todoItemsCache[row.id].map { row.matchesUserState(of: $0) } == true
                    })
                }
            }
        }
    }

    func testSingleDropAcrossMonthsKeepsHiddenSiblingOrderAndStoredDepth() throws {
        let manager = SelectionManager()
        manager.hidesCompletedItems = true
        let entry = TodoListActionModule(store: store, selectionManager: manager).editorEntry
        let id = store.createItem(title: "drag", dayDate: day).id
        manager.configureSelection(focusedItemId: .some(id), selectedItemIds: [id])
        for level in 1...4 {
            let date = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: level, to: day))
            let target = TodoDropDestination.scheduled(date: date)
            let anchor = store.createItem(title: "anchor", dayDate: date).id
            let sibling = store.createItem(title: "hidden", isCompleted: true, dayDate: date, indentLevel: level)
            let original = TodoItemSnapshot(from: sibling)
            let layout = try XCTUnwrap(entry.dropLayout(id, destination: target))
            for request in 1...6 {
                store.undoManager.clear()
                let predicted = try XCTUnwrap(layout.position(before: 2, indentLevel: request))
                XCTAssertEqual(predicted.index, 2)
                XCTAssertEqual(predicted.indentLevels, [1])
                entry.moveDraggedItem(id, target, 2, request)
                let actual = store.items(for: date)
                XCTAssertEqual(actual.map(\.id), [anchor, original.id, id])
                XCTAssertEqual(actual.map(\.indentLevel), [0, level, 1])
                XCTAssertTrue(original.matchesUserState(of: sibling))
                XCTAssertEqual(manager.visibleItems(in: actual).map(\.id), [anchor, id])
                XCTAssertTrue(store.undo())
                XCTAssertFalse(store.canUndo)
                XCTAssertEqual(store.items(for: day).map(\.id), [id])
                XCTAssertTrue(original.matchesUserState(of: sibling))
            }
        }
    }

    func testDropPreviewAndCommitAgreeAcrossHiddenBranchesAndHandles() throws {
        let other = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: 1, to: day))
        let manager = SelectionManager()
        manager.hidesCompletedItems = true
        let moves = TodoParentChildGroupMoveModule(store: store, selectionManager: manager)
        func make(_ date: Date) -> [UUID] {
            [0, 1, 1, 0, 1, 2, 0].enumerated().map { i, depth in
                store.createItem(title: "row \(i)", isCompleted: i == 2, dayDate: date, indentLevel: depth).id
            }
        }
        let source = make(day), target = make(other)
        let all = source + target
        let baseline = try all.map { TodoItemSnapshot(from: try XCTUnwrap(store.todoItemsCache[$0])) }
        var blocked = 0
        for indices in [[5, 6], [0, 1, 3], [1, 4], [0, 4, 6]] {
            let selected = Set(indices.map { source[$0] })
            for handle in selected.sorted(by: { $0.uuidString < $1.uuidString }) {
                manager.configureSelection(focusedItemId: .some(handle), selectedItemIds: selected,
                                           lastSelectedId: .some(handle), cursorPosition: 2, focusesText: false)
                let state = TodoSelectionState(selectionManager: manager)
                for date in [day, other] {
                    let dest = TodoDropDestination.scheduled(date: date)
                    let original = date == day ? source : target
                    let layout = try XCTUnwrap(moves.dropLayout(draggedItemId: handle, destination: dest))
                    let moving = layout.sourceIndices.map { source[$0] }
                    let kept = original.filter { !moving.contains($0) }
                    XCTAssertEqual(layout.remainingIndices.map { original[$0] }, kept)
                    for index in 0...original.count {
                        for depth in 0...5 {
                            let intent = TodoParentChildGroupMoveIntent.place(
                                draggedItemId: handle, destination: dest, insertionIndex: index, indentLevel: depth
                            )
                            store.undoManager.clear()
                            let decision = layout.decision(before: index, indentLevel: depth)
                            let result = moves.execute(intent)
                            switch decision {
                            case .place(let position):
                                var expected = kept
                                expected.insert(contentsOf: moving, at: position.index)
                                let actual = store.items(for: date)
                                XCTAssertEqual(actual.map(\.id), expected)
                                XCTAssertEqual(actual.dropFirst(position.index).prefix(moving.count).map(\.indentLevel),
                                               position.indentLevels)
                                if date == other {
                                    XCTAssertEqual(store.items(for: day).map(\.id), source.filter { !moving.contains($0) })
                                    XCTAssertEqual(result, .performed)
                                }
                                if result == .performed {
                                    XCTAssertTrue(store.undo())
                                    XCTAssertFalse(store.canUndo)
                                }
                            case .blockedByHiddenChild, .unavailable:
                                if case .blockedByHiddenChild = decision { blocked += 1 }
                                XCTAssertEqual(result, .noChange)
                                XCTAssertFalse(store.canUndo)
                            }
                            XCTAssertEqual(TodoSelectionState(selectionManager: manager), state)
                            XCTAssertTrue(baseline.allSatisfy { snapshot in
                                store.todoItemsCache[snapshot.id].map { snapshot.matchesUserState(of: $0) } == true
                            })
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(blocked, 0)
    }

    func testMultipleDeleteUsesRowFocusAndRestoresAllMasks() throws {
        let manager = SelectionManager()
        let editor = TodoListActionModule(store: store, selectionManager: manager).editorEntry
        let ids = (0..<5).map { store.createItem(title: "row \($0)", dayDate: day).id }
        for mask in 1..<32 where mask.nonzeroBitCount > 1 {
            let selected = ids.indices.filter { mask & (1 << $0) != 0 }.map { ids[$0] }
            for focus in selected {
                store.undoManager.clear()
                manager.configureSelection(focusedItemId: .some(focus), selectedItemIds: Set(selected),
                                           lastSelectedId: .some(focus), cursorPosition: 1, focusesText: false)
                let original = TodoSelectionState(selectionManager: manager)
                XCTAssertFalse(editor.deletePressed(focus, textSelection: .init(location: 0, length: 1)))
                XCTAssertFalse(store.canUndo)
                XCTAssertTrue(editor.deletePressed(focus, textSelection: .init(location: 1, length: 0)))
                let kept = ids.filter { !selected.contains($0) }
                XCTAssertEqual(store.items(for: day).map(\.id), kept)
                if !kept.isEmpty {
                    XCTAssertTrue(kept.contains(try XCTUnwrap(manager.focusedItemId)))
                    XCTAssertFalse(manager.focusesText)
                }
                XCTAssertTrue(store.undo())
                XCTAssertFalse(store.canUndo)
                XCTAssertEqual(TodoSelectionState(selectionManager: manager), original)
                XCTAssertEqual(store.items(for: day).map(\.id), ids)
            }
        }
    }

    func testFilteredDeleteAndStepKeepGroupsAndNearestVisibleFocus() {
        for depth in 1...4 {
            for mask in 0..<8 {
                let date = Calendar.current.date(byAdding: .day, value: depth * 8 + mask, to: day)!
                let manager = SelectionManager()
                manager.hidesCompletedItems = true
                func row(_ title: String, _ bit: Int, _ level: Int = 0) -> TodoItem {
                    store.createItem(title: title, isCompleted: mask & bit != 0, dayDate: date, indentLevel: level)
                }
                let rows = [row("prev", 1), row("root", 0), row("a", 2, depth), row("b", 0, 1), row("next", 4)]
                let ids = rows.map(\.id)
                let managerMoves = TodoParentChildGroupMoveModule(store: store, selectionManager: manager)
                manager.handleSelect(item: rows[1], cursorPosition: 2)
                let before = TodoSelectionState(selectionManager: manager)
                store.undoManager.clear()
                for direction in [TodoParentChildGroupMoveDirection.up, .down] {
                    let intent = TodoParentChildGroupMoveIntent.step(itemId: ids[1], direction: direction)
                    let available = mask & (direction == .up ? 1 : 4) == 0
                    XCTAssertEqual(managerMoves.availability(for: intent) == .available, available)
                    XCTAssertEqual(managerMoves.execute(intent), available ? .performed : .noChange)
                    if available {
                        let expected = direction == .up ? [1,2,3,0,4] : [0,4,1,2,3]
                        let moved = store.items(for: date)
                        XCTAssertEqual(moved.map(\.id), expected.map { ids[$0] })
                        XCTAssertEqual(manager.cursorPosition, 2)
                        XCTAssertTrue(store.undo())
                        XCTAssertEqual(TodoSelectionState(selectionManager: manager), before)
                    }
                }
                XCTAssertTrue(manager.deleteItems([ids[1]], store: store))
                XCTAssertEqual(store.items(for: date).map(\.id), [ids[0],ids[4]])
                XCTAssertEqual(manager.focusedItemId, mask & 1 == 0 ? ids[0] : (mask & 4 == 0 ? ids[4] : nil))
                XCTAssertTrue(manager.focusesText)
                XCTAssertTrue(store.undo())
                XCTAssertEqual(store.items(for: date).map(\.id), ids)
                XCTAssertEqual(TodoSelectionState(selectionManager: manager), before)
            }
        }
    }

    func testHistoryDiscardsStaleRunsInOnlyTheRequestedDirection() throws {
        for count in 1...6 {
            store.undoManager.clear()
            let a = store.createItem(title: "a", dayDate: day)
            let id = a.id
            let later = (0..<count).map { store.createItem(title: String($0), dayDate: day) }
            store.deleteItemsForOperationApplication(later)
            XCTAssertTrue(store.undo())
            XCTAssertFalse(store.canUndo)
            XCTAssertTrue(store.items(for: day).isEmpty)
            XCTAssertTrue(store.redo())
            XCTAssertEqual(store.items(for: day).map(\.id), [id])
            let restored = try XCTUnwrap(store.todoItemsCache[id])
            store.deleteItem(restored)
            XCTAssertTrue(store.undo())
            store.deleteItemsForOperationApplication([try XCTUnwrap(store.todoItemsCache[id])])
            XCTAssertFalse(store.redo())
            XCTAssertFalse(store.canRedo)
            XCTAssertTrue(store.items(for: day).isEmpty)
        }
    }

    func testIndependentEditSegmentsAcrossRowChanges() {
        let manager = SelectionManager()
        let editor = TodoListActionModule(store: store, selectionManager: manager).editorEntry
        for count in 2...6 {
            let rows = (0..<count).map { _ in store.createItem(title: "", dayDate: day) }
            store.undoManager.clear()
            for (i, item) in rows.enumerated() {
                editor.selectItem(item.id, shiftPressed: false, cursorPosition: 0)
                let title = String(repeating: "🌊", count: i + 1)
                editor.titleChanged(item.id, .init(beforeText: "", afterText: title,
                    beforeSelection: .init(location: 0, length: 0),
                    afterSelection: .init(location: title.utf16.count, length: 0), kind: .insertion))
            }
            for i in rows.indices.reversed() {
                XCTAssertTrue(store.undo())
                XCTAssertEqual(rows.map { $0.title.count }, rows.indices.map { $0 < i ? $0 + 1 : 0 })
            }
            XCTAssertFalse(store.canUndo)
        }
    }

    func testTightSortKeysAllowFilteredOutdentAndCarryOver() throws {
        for exponent in [0, 40, 100] {
            store.reset()
            container = try TestStore.memory()
            store.initialize(with: container.mainContext)
            let previous = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: day))
            let lower = pow(2.0, Double(exponent))
            let parent = store.createItem(title: "p", dayDate: previous)
            let child = store.createItem(title: "a", dayDate: previous, indentLevel: 1)
            let hidden = store.createItem(title: "b", isCompleted: true, dayDate: previous, indentLevel: 1)
            let tail = store.createItem(title: "z", dayDate: previous)
            parent.sortOrder = -2
            child.sortOrder = -1
            hidden.sortOrder = lower
            tail.sortOrder = lower.nextUp
            let selection = SelectionManager()
            selection.hidesCompletedItems = true
            store.undoManager.clear()
            store.outdentItem(child, selectionManager: selection)
            XCTAssertEqual(store.items(for: previous).map(\.title), ["p", "b", "a", "z"])
            XCTAssertTrue(store.undo())
            XCTAssertEqual(store.items(for: previous).map(\.sortOrder), [-2, -1, lower, lower.nextUp])
            let first = store.createItem(title: "first", dayDate: day)
            first.sortOrder = lower
            store.carryOverIncompleteItems()
            let carried = store.items(for: day)
            XCTAssertEqual(carried.map(\.title), ["first", "p", "a", "z"])
            XCTAssertTrue(zip(carried, carried.dropFirst()).allSatisfy { $0.sortOrder < $1.sortOrder })
            XCTAssertTrue(store.undo())
            XCTAssertEqual(store.items(for: day).map(\.sortOrder), [lower])
        }
    }
}
