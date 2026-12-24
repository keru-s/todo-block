//
//  TodoEditorRowViewTests.swift
//  todo blockTests
//

import AppKit
import XCTest
@testable import todo_block

@MainActor
final class TodoEditorRowViewTests: XCTestCase {
    func testApplySnapshotPreservesInsertionPointWhileEditing() throws {
        let item = TodoItem(title: "12")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id], cursorPosition: 2)

        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: .readOnly
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        window.makeFirstResponder(textView)
        textView.string = "123"
        textView.setSelectedRange(NSRange(location: 3, length: 0))

        item.title = "123"
        rowView.apply(snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager))

        XCTAssertEqual(textView.string, "123")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 3, length: 0))
    }

    func testReadOnlyEntryDisablesEditingControls() throws {
        let item = TodoItem(title: "只读待办")
        let selectionManager = SelectionManager()
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: .readOnly
        )

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        let completionButton = try XCTUnwrap(firstSubview(of: NSButton.self, in: rowView))
        let dragHandle = try XCTUnwrap(firstSubview(of: TodoEditorDragHandleView.self, in: rowView))

        XCTAssertFalse(textView.isEditable)
        XCTAssertFalse(completionButton.isEnabled)
        XCTAssertTrue(dragHandle.isHidden)
    }

    func testCompletionButtonRoutesThroughEditorEntry() throws {
        let item = TodoItem(title: "完成入口")
        var toggledItemId: UUID?
        let entry = makeEntry(toggleCompleted: { itemId in
            toggledItemId = itemId
        })
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager()),
            editorEntry: entry
        )
        let completionButton = try XCTUnwrap(firstSubview(of: NSButton.self, in: rowView))

        completionButton.performClick(nil)

        XCTAssertEqual(toggledItemId, item.id)
    }

    func testCommandReturnWithRowFocusTogglesCompletion() throws {
        let item = TodoItem(title: "整行完成")
        var toggledItemId: UUID?
        let entry = makeEntry(toggleCompleted: { itemId in
            toggledItemId = itemId
        })
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager()),
            editorEntry: entry
        )

        rowView.keyDown(with: try keyEvent(keyCode: 36, modifierFlags: .command))

        XCTAssertEqual(toggledItemId, item.id)
    }

    func testSpaceWithRowFocusStillTogglesCompletion() throws {
        let item = TodoItem(title: "空格完成")
        var toggledItemId: UUID?
        let entry = makeEntry(toggleCompleted: { itemId in
            toggledItemId = itemId
        })
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager()),
            editorEntry: entry
        )
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ))

        rowView.keyDown(with: event)

        XCTAssertEqual(toggledItemId, item.id)
    }

    func testCommandReturnWhileEditingTogglesCompletionWithoutChangingTextFocus() throws {
        let item = TodoItem(title: "编辑中完成")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id], cursorPosition: 2, textSelectionLength: 3)
        var toggledItemId: UUID?
        var enteredItemId: UUID?
        let entry = makeEntry(
            enterPressed: { itemId, _ in
                enteredItemId = itemId
                return true
            },
            toggleCompleted: { itemId in
                toggledItemId = itemId
            }
        )
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()
        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 2, length: 3))

        textView.keyDown(with: try keyEvent(keyCode: 36, modifierFlags: .command))

        XCTAssertEqual(toggledItemId, item.id)
        XCTAssertNil(enteredItemId)
        XCTAssertTrue(window.firstResponder === textView)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 2, length: 3))
    }

    func testControllerUpdateRebindsReusedRowToLatestEditorEntry() throws {
        let item = TodoItem(title: "重新绑定")
        let section = TodoEditorSectionSnapshot(
            id: UUID(),
            title: "分组",
            destination: .longTerm(isUrgent: false),
            items: [TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager())]
        )
        var toggledByA: [UUID] = []
        var toggledByB: [UUID] = []
        let entryA = makeEntry(toggleCompleted: { toggledByA.append($0) })
        let entryB = makeEntry(toggleCompleted: { toggledByB.append($0) })
        let controller = TodoEditorViewController()
        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: entryA
        )
        let rowView = try XCTUnwrap(firstSubview(of: TodoEditorRowView.self, in: controller.view))
        let completionButton = try XCTUnwrap(firstSubview(of: NSButton.self, in: rowView))

        completionButton.performClick(nil)
        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: entryB
        )
        let reusedRowView = try XCTUnwrap(
            firstSubview(of: TodoEditorRowView.self, in: controller.view)
        )
        completionButton.performClick(nil)

        XCTAssertTrue(reusedRowView === rowView)
        XCTAssertEqual(toggledByA, [item.id])
        XCTAssertEqual(toggledByB, [item.id])
    }

    func testControllerEntryBindingDoesNotReplaySnapshotTextOrLayout() throws {
        let item = TodoItem(title: "快照文字")
        let section = TodoEditorSectionSnapshot(
            id: UUID(),
            title: "分组",
            destination: .longTerm(isUrgent: false),
            items: [TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager())]
        )
        let controller = TodoEditorViewController()
        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: makeEntry()
        )
        let rowView = try XCTUnwrap(firstSubview(of: TodoEditorRowView.self, in: controller.view))
        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        let textStorage = try XCTUnwrap(textView.textStorage)
        textStorage.replaceCharacters(
            in: NSRange(location: 0, length: textStorage.length),
            with: "尚未形成新快照的文字"
        )
        let constraintIdentities = Set(allConstraintIdentities(in: rowView))

        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: makeEntry()
        )

        XCTAssertEqual(textView.string, "尚未形成新快照的文字")
        XCTAssertEqual(Set(allConstraintIdentities(in: rowView)), constraintIdentities)
    }

    func testControllerEntryBindingKeepsActiveSelectionDragOnStartingEntry() throws {
        let item = TodoItem(title: "连续交互")
        let section = TodoEditorSectionSnapshot(
            id: UUID(),
            title: "分组",
            destination: .longTerm(isUrgent: false),
            items: [TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager())]
        )
        var beganByA = 0
        var endedByA = 0
        var endedByB = 0
        var toggledByB: [UUID] = []
        let entryA = makeEntry(
            beginDragSelection: { _, _ in
                beganByA += 1
                return true
            },
            endDragSelection: { endedByA += 1 }
        )
        let entryB = makeEntry(
            endDragSelection: { endedByB += 1 },
            toggleCompleted: { toggledByB.append($0) }
        )
        let controller = TodoEditorViewController()
        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: entryA
        )
        let rowView = try XCTUnwrap(firstSubview(of: TodoEditorRowView.self, in: controller.view))
        let completionButton = try XCTUnwrap(firstSubview(of: NSButton.self, in: rowView))
        rowView.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: NSPoint(x: 40, y: 20)))
        rowView.mouseDragged(
            with: try mouseEvent(type: .leftMouseDragged, location: NSPoint(x: 40, y: 100))
        )
        XCTAssertEqual(beganByA, 1)

        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: entryB
        )
        completionButton.performClick(nil)

        XCTAssertEqual(endedByA, 1)
        XCTAssertEqual(endedByB, 0)
        XCTAssertEqual(toggledByB, [item.id])
    }

    func testControllerEntryBindingKeepsItemDragSubmissionOnStartingEntry() throws {
        let item = TodoItem(title: "拖动提交")
        let section = TodoEditorSectionSnapshot(
            id: UUID(),
            title: "分组",
            destination: .longTerm(isUrgent: false),
            items: [TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager())]
        )
        var movedByA: [UUID] = []
        var movedByB: [UUID] = []
        let entryA = makeEntry(moveDraggedItem: { itemId, _, _, _ in
            movedByA.append(itemId)
        })
        let entryB = makeEntry(moveDraggedItem: { itemId, _, _, _ in
            movedByB.append(itemId)
        })
        let controller = TodoEditorViewController()
        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: entryA
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 160),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        window.contentView = controller.view
        controller.view.layoutSubtreeIfNeeded()
        let rowView = try XCTUnwrap(firstSubview(of: TodoEditorRowView.self, in: controller.view))
        let dragHandle = try XCTUnwrap(firstSubview(of: TodoEditorDragHandleView.self, in: rowView))
        guard dragHandle.bounds.isEmpty == false else {
            return XCTFail("Expected the drag handle to be laid out")
        }
        let location = dragHandle.convert(
            NSPoint(x: dragHandle.bounds.midX, y: dragHandle.bounds.midY),
            to: nil
        )
        dragHandle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: location))
        dragHandle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: location))

        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: entryB
        )
        dragHandle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: location))

        XCTAssertEqual(movedByA, [item.id])
        XCTAssertEqual(movedByB, [])
    }

    func testDragDistinguishesAnInvalidSlotFromLeavingTheEditorAndForwardsPointerDepth() throws {
        for width: CGFloat in [340, 480, 720] {
            for depth: CGFloat in [2, 3, 4, 5] {
                try dragDistinguishesAnInvalidSlotFromLeavingTheEditorAndForwardsPointerDepth(width: width, depth: depth)
            }
        }
    }

    private func dragDistinguishesAnInvalidSlotFromLeavingTheEditorAndForwardsPointerDepth(width: CGFloat, depth: CGFloat) throws {
        let a = TodoItem(title: "A")
        let h = TodoItem(title: "H", isCompleted: true, indentLevel: 1)
        let b = TodoItem(title: "B")
        let items = [a, h, b]
        let section = TodoEditorSectionSnapshot(
            section: DaySection(), items: items, selectionManager: SelectionManager()
        ).hidingCompleted()
        let snapshots = items.map(TodoItemSnapshot.init)
        let layout = try XCTUnwrap(TodoGroupDropLayout(
            draggedItemId: b.id, selectedItemIds: [], source: snapshots, destination: snapshots, hidingCompleted: true
        ))
        var submissions: [TodoGroupDropLayout.Position] = []
        let entry = makeEntry(
            dropLayout: { _, _ in layout },
            moveDraggedItem: { itemId, _, index, level in
                XCTAssertEqual(itemId, b.id)
                if let position = layout.position(before: index, indentLevel: level) { submissions.append(position) }
            }
        )
        let controller = TodoEditorViewController()
        controller.update(sections: [section], emptyTitle: "", editorEntry: entry)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 360), styleMask: [], backing: .buffered, defer: false
        )
        window.contentView = controller.view
        controller.view.layoutSubtreeIfNeeded()
        let group = try XCTUnwrap(firstSubview(of: TodoEditorSectionView.self, in: controller.view))
        let rows = group.orderedRows
        guard rows.count == 2 else { return XCTFail("应仅显示 A 和 B") }
        let handle = try XCTUnwrap(firstSubview(of: TodoEditorDragHandleView.self, in: rows[1]))
        let indicator = try XCTUnwrap(firstSubview(of: TodoEditorDropIndicatorView.self, in: controller.view))
        let first = rows[0].convert(rows[0].bounds, to: nil)
        let last = rows[1].convert(rows[1].bounds, to: nil)
        let grab = handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
        let aboveA = NSPoint(x: first.minX + 20, y: first.maxY - 4)
        let belowB = NSPoint(x: last.minX + 20, y: last.minY + 4)
        let outside = NSPoint(x: -50, y: aboveA.y)

        // 直接离开编辑区时仍回退到最后一个有效落点。
        handle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: grab))
        handle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: aboveA))
        XCTAssertFalse(indicator.isHidden)
        handle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: outside))
        XCTAssertEqual(submissions.map(\.index), [0])
        XCTAssertTrue(indicator.isHidden)

        // 经过组内明确拒绝的落点后，再离开编辑区不能重放旧位置。
        submissions.removeAll()
        handle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: grab))
        handle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: aboveA))
        handle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: belowB))
        XCTAssertTrue(indicator.isHidden)
        handle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: outside))
        XCTAssertTrue(submissions.isEmpty)
        XCTAssertTrue(indicator.isHidden)

        // A 后有一个隐藏子项。向右请求两级时，预览和提交都只缩进一级，不越过 H。
        submissions.removeAll()
        let deep = NSPoint(x: first.minX + 21 + depth * TodoDesignTokens.indentWidth, y: last.maxY - 4)
        handle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: grab))
        handle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: deep))
        XCTAssertFalse(indicator.isHidden)
        XCTAssertEqual(indicator.convert(indicator.bounds, to: nil).minX,
                       first.minX + 20 + TodoDesignTokens.indentWidth, accuracy: 1)
        handle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: deep))
        XCTAssertTrue(indicator.isHidden)
        XCTAssertEqual(submissions.map(\.index), [2])
        XCTAssertEqual(submissions.first?.indentLevels, [1])
    }

    func testHiddenChildFeedbackOnlyOnReleaseWithoutMovingOrReplayingTheLastDrop() throws {
        for width: CGFloat in [340, 480, 720] {
            for depth: CGFloat in [2, 3, 4, 5] {
                try hiddenChildFeedbackOnlyOnReleaseWithoutMovingOrReplayingTheLastDrop(width: width, depth: depth)
            }
        }
    }

    private func hiddenChildFeedbackOnlyOnReleaseWithoutMovingOrReplayingTheLastDrop(width: CGFloat, depth: CGFloat) throws {
        let items = [0, 1, 1, 0, 1, 2, 0].enumerated().map { index, level in
            TodoItem(title: "\(index)", isCompleted: index == 2, indentLevel: level)
        }
        let section = TodoEditorSectionSnapshot(
            section: DaySection(), items: items, selectionManager: SelectionManager()
        ).hidingCompleted()
        let snapshots = items.map(TodoItemSnapshot.init)
        let layout = try XCTUnwrap(TodoGroupDropLayout(
            draggedItemId: items[5].id, selectedItemIds: [items[5].id, items[6].id],
            source: snapshots, destination: snapshots, hidingCompleted: true
        ))
        var rejections: [TodoListActionRejection] = []
        var moves = 0
        let entry = makeEntry(
            dropLayout: { _, _ in layout },
            reportDropRejection: { rejections.append($0) },
            moveDraggedItem: { _, _, _, _ in moves += 1 }
        )
        let controller = TodoEditorViewController()
        controller.update(sections: [section], emptyTitle: "", editorEntry: entry)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 460), styleMask: [], backing: .buffered, defer: false
        )
        window.contentView = controller.view
        controller.view.layoutSubtreeIfNeeded()
        let group = try XCTUnwrap(firstSubview(of: TodoEditorSectionView.self, in: controller.view))
        let rows = group.orderedRows
        guard rows.count == 6 else { return XCTFail("已完成的第 3 行应隐藏") }
        let handle = try XCTUnwrap(firstSubview(of: TodoEditorDragHandleView.self, in: rows[4]))
        let grab = handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
        let row = rows[2].convert(rows[2].bounds, to: nil)
        let blocked = NSPoint(x: row.minX + 21 + depth * TodoDesignTokens.indentWidth, y: row.maxY - 4)
        let allowed = NSPoint(x: row.minX + 21 + TodoDesignTokens.indentWidth, y: blocked.y)

        // 经过有效位置后，隐藏分支会挡住两组待办。拖出编辑区时不应重放或提示。
        handle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: grab))
        handle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: allowed))
        handle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: blocked))
        handle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: NSPoint(x: -50, y: row.midY)))
        XCTAssertTrue(rejections.isEmpty)
        XCTAssertEqual(moves, 0)

        handle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: grab))
        handle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: blocked))
        XCTAssertTrue(rejections.isEmpty)
        handle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: blocked))
        XCTAssertEqual(rejections, [.hiddenChildBlocksDrop])
        XCTAssertEqual(moves, 0)

        handle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: grab))
        handle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: blocked))
        handle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: allowed))
        XCTAssertEqual(rejections, [.hiddenChildBlocksDrop])
        XCTAssertEqual(moves, 1)
    }

    func testControllerAccessChangeInterruptsItemDragAndIgnoresLateEnd() throws {
        let item = TodoItem(title: "权限中断")
        let section = TodoEditorSectionSnapshot(
            id: UUID(),
            title: "分组",
            destination: .longTerm(isUrgent: false),
            items: [TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager())]
        )
        var preparedByA: [UUID] = []
        var preparedByB: [UUID] = []
        var movedByA: [UUID] = []
        var movedByB: [UUID] = []
        let entryA = makeEntry(
            prepareItemDrag: { itemId in
                preparedByA.append(itemId)
                return true
            },
            moveDraggedItem: { itemId, _, _, _ in
                movedByA.append(itemId)
            }
        )
        let entryB = makeEntry(
            access: .readOnly,
            prepareItemDrag: { itemId in
                preparedByB.append(itemId)
                return true
            },
            moveDraggedItem: { itemId, _, _, _ in
                movedByB.append(itemId)
            }
        )
        let controller = TodoEditorViewController()
        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: entryA
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 160),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        window.contentView = controller.view
        controller.view.layoutSubtreeIfNeeded()
        let rowView = try XCTUnwrap(firstSubview(of: TodoEditorRowView.self, in: controller.view))
        let dragHandle = try XCTUnwrap(firstSubview(of: TodoEditorDragHandleView.self, in: rowView))
        guard dragHandle.bounds.isEmpty == false else {
            return XCTFail("Expected the drag handle to be laid out")
        }
        let location = dragHandle.convert(
            NSPoint(x: dragHandle.bounds.midX, y: dragHandle.bounds.midY),
            to: nil
        )
        dragHandle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: location))
        dragHandle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: location))
        XCTAssertEqual(preparedByA, [item.id])

        controller.update(
            sections: [section],
            emptyTitle: "暂无待办",
            editorEntry: entryB
        )
        dragHandle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: location))

        XCTAssertEqual(preparedByB, [])
        XCTAssertEqual(movedByA, [])
        XCTAssertEqual(movedByB, [])
    }

    func testTextInputRoutesThroughEditorEntry() throws {
        let item = TodoItem(title: "a")
        var editedItemId: UUID?
        var editedEvent: TodoTextEditEvent?
        let entry = makeEntry(titleChanged: { itemId, event in
            editedItemId = itemId
            editedEvent = event
        })
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager()),
            editorEntry: entry
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        window.makeFirstResponder(textView)
        textView.synchronizeReportedText("a")
        textView.setSelectedRange(NSRange(location: 1, length: 0))
        textView.insertText("b", replacementRange: NSRange(location: 1, length: 0))

        XCTAssertEqual(editedItemId, item.id)
        XCTAssertEqual(editedEvent?.beforeText, "a")
        XCTAssertEqual(editedEvent?.afterText, "ab")
    }

    func testBackspaceRoutesThroughEditorEntry() throws {
        let item = TodoItem(title: "")
        var deletedItemId: UUID?
        let entry = makeEntry(deletePressed: { itemId, _ in
            deletedItemId = itemId
            return true
        })
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager()),
            editorEntry: entry
        )
        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))

        textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        XCTAssertEqual(deletedItemId, item.id)
    }

    func testKeyboardStructureCommandsRouteThroughEditorEntry() throws {
        let item = TodoItem(title: "键盘入口")
        var indentedItemId: UUID?
        var outdentedItemId: UUID?
        var focusMoves: [(UUID, VerticalMoveDirection, Int, CGFloat?)] = []
        var itemMoves: [(UUID, TodoParentChildGroupMoveDirection)] = []
        let entry = makeEntry(
            indent: { itemId in indentedItemId = itemId },
            outdent: { itemId in outdentedItemId = itemId },
            moveFocus: { itemId, direction, cursorPosition, horizontalOffset in
                focusMoves.append((itemId, direction, cursorPosition, horizontalOffset))
            },
            moveItemByKeyboard: { itemId, direction in
                itemMoves.append((itemId, direction))
            }
        )
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id))
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        textView.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        textView.doCommand(by: #selector(NSResponder.moveUp(_:)))
        textView.doCommand(by: #selector(NSResponder.moveDown(_:)))

        rowView.keyDown(with: try keyEvent(keyCode: 126, modifierFlags: [.command]))
        rowView.keyDown(with: try keyEvent(keyCode: 125, modifierFlags: [.command]))

        XCTAssertEqual(indentedItemId, item.id)
        XCTAssertEqual(outdentedItemId, item.id)
        XCTAssertEqual(focusMoves.count, 2)
        if focusMoves.count == 2 {
            XCTAssertEqual(focusMoves[0].0, item.id)
            XCTAssertEqual(focusMoves[0].2, 0)
            XCTAssertEqual(focusMoves[1].0, item.id)
            XCTAssertEqual(focusMoves[1].2, 0)
            if case .up = focusMoves[0].1 {
            } else {
                XCTFail("Expected the first focus move to go up")
            }
            if case .down = focusMoves[1].1 {
            } else {
                XCTFail("Expected the second focus move to go down")
            }
        }
        XCTAssertEqual(itemMoves.count, 2)
        if itemMoves.count == 2 {
            XCTAssertEqual(itemMoves[0].0, item.id)
            XCTAssertEqual(itemMoves[1].0, item.id)
            if case .up = itemMoves[0].1 {
            } else {
                XCTFail("Expected the first item move to go up")
            }
            if case .down = itemMoves[1].1 {
            } else {
                XCTFail("Expected the second item move to go down")
            }
        }
    }

    func testMiddleReturnImmediatelyClearsTailFromCurrentTextView() throws {
        let item = TodoItem(title: "abcde")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id], cursorPosition: 2)

        var capturedAction: EnterAction?
        let entry = makeEntry(enterPressed: { _, action in
            capturedAction = action
            return true
        })

        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        window.makeFirstResponder(textView)
        textView.string = "abcde"
        textView.setSelectedRange(NSRange(location: 2, length: 0))

        textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))

        XCTAssertEqual(textView.string, "ab")
        guard case .splitIntoChild(let newCurrentTitle, let childTitle) = capturedAction else {
            return XCTFail("Expected split action")
        }
        XCTAssertEqual(newCurrentTitle, "ab")
        XCTAssertEqual(childTitle, "cde")
    }

    func testSuffixReturnEmitsReplacementAction() throws {
        let item = TodoItem(title: "abcde")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id], cursorPosition: 2, textSelectionLength: 3)

        var capturedAction: EnterAction?
        let entry = makeEntry(enterPressed: { _, action in
            capturedAction = action
            return true
        })

        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        window.makeFirstResponder(textView)
        textView.string = "abcde"
        textView.setSelectedRange(NSRange(location: 2, length: 3))

        textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))

        XCTAssertEqual(textView.string, "ab")
        guard case .insertSiblingBelowAfterTextReplacement(
            let beforeTitle,
            let newCurrentTitle,
            let beforeSelection
        ) = capturedAction else {
            return XCTFail("Expected replacement-and-insert action")
        }
        XCTAssertEqual(beforeTitle, "abcde")
        XCTAssertEqual(newCurrentTitle, "ab")
        XCTAssertEqual(beforeSelection, TodoTextSelection(location: 2, length: 3))
    }

    func testApplySnapshotRestoresTextSelectionAfterUndo() throws {
        let item = TodoItem(title: "aXc")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id], cursorPosition: 2)

        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: .readOnly
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 2, length: 0))

        item.title = "abc"
        selectionManager.configureSelection(cursorPosition: 1, textSelectionLength: 1)
        rowView.apply(snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))

        XCTAssertEqual(textView.string, "abc")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 1, length: 1))
    }

    func testApplySnapshotRestoresChangedSelectionWhenTitleIsUnchanged() throws {
        let item = TodoItem(title: "abc")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id], cursorPosition: 2)

        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: .readOnly
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 2, length: 0))

        selectionManager.configureSelection(cursorPosition: 1, textSelectionLength: 1)
        rowView.apply(snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager))

        XCTAssertEqual(textView.string, "abc")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 1, length: 1))
    }

    func testEscapeCancelsDragSelectionStartedFromRowBlankSpace() throws {
        let item = TodoItem(title: "abc")
        let previouslySelectedItem = TodoItem(title: "previous")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(previouslySelectedItem.id), selectedItemIds: [previouslySelectedItem.id], lastSelectedId: .some(previouslySelectedItem.id), cursorPosition: 3, textSelectionLength: 2)

        let entry = makeEntry(
            selectItem: { itemId, shiftPressed, cursorPosition in
            guard itemId == item.id else { return }
            selectionManager.handleSelect(
                item: item,
                extendingIn: shiftPressed ? [item].map(\.id) : nil,
                cursorPosition: cursorPosition
            )
            },
            captureDragSelectionBefore: {
            selectionManager.captureDragSelectionBefore()
            },
            discardPreparedDragSelection: {
            selectionManager.discardPreparedDragSelection()
            }
        )

        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        var beganCount = 0
        var cancelledCount = 0
        var endedCount = 0
        let interaction = TodoEditorContinuousInteraction()
        let token = try XCTUnwrap(
            interaction.beginCrossItemSelection(
                itemId: item.id,
                sectionId: UUID()
            )
        )
        rowView.onSelectionDragBeganResult = { (itemId: UUID, _: NSPoint) in
            beganCount += 1
            guard itemId == item.id else { return nil }
            selectionManager.beginDragSelection(item: item)
            return token
        }
        rowView.onSelectionDragCancelled = { _ in
            cancelledCount += 1
            selectionManager.cancelDragSelection()
        }
        rowView.onSelectionDragEnded = { _, _ in endedCount += 1 }

        rowView.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: NSPoint(x: 40, y: 20)))
        rowView.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: NSPoint(x: 40, y: 100)))

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        textView.keyDown(with: try escapeKeyEvent())
        rowView.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: NSPoint(x: 40, y: 100)))

        XCTAssertEqual(beganCount, 1)
        XCTAssertEqual(cancelledCount, 1)
        XCTAssertEqual(endedCount, 0)
        XCTAssertEqual(selectionManager.selectedItemIds, [previouslySelectedItem.id])
        XCTAssertEqual(selectionManager.focusedItemId, previouslySelectedItem.id)
        XCTAssertEqual(selectionManager.cursorPosition, 3)
        XCTAssertEqual(selectionManager.textSelectionLength, 2)
    }

    func testRejectedDragSelectionDoesNotBecomeActive() throws {
        let item = TodoItem(title: "abc")
        let selectionManager = SelectionManager()
        var discardCount = 0
        var changedCount = 0
        var endedCount = 0
        let entry = makeEntry(
            captureDragSelectionBefore: {},
            discardPreparedDragSelection: { discardCount += 1 }
        )
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )
        rowView.onSelectionDragBeganResult = { _, _ in nil }
        rowView.onSelectionDragChanged = { _, _, _ in changedCount += 1 }
        rowView.onSelectionDragEnded = { _, _ in endedCount += 1 }

        rowView.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: NSPoint(x: 40, y: 20)))
        rowView.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: NSPoint(x: 40, y: 100)))
        rowView.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: NSPoint(x: 40, y: 100)))

        XCTAssertEqual(discardCount, 1)
        XCTAssertEqual(changedCount, 0)
        XCTAssertEqual(endedCount, 0)
    }

    func testDragSelectionCallbacksKeepTheStartedInteractionToken() throws {
        let item = TodoItem(title: "abc")
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager()),
            editorEntry: .readOnly
        )
        let interaction = TodoEditorContinuousInteraction()
        let token = try XCTUnwrap(
            interaction.beginCrossItemSelection(
                itemId: item.id,
                sectionId: UUID()
            )
        )
        var changedToken: TodoEditorContinuousInteractionToken?
        var endedToken: TodoEditorContinuousInteractionToken?

        rowView.onSelectionDragBeganResult = { _, _ in token }
        rowView.onSelectionDragChanged = { _, _, receivedToken in
            changedToken = receivedToken
        }
        rowView.onSelectionDragEnded = { _, receivedToken in
            endedToken = receivedToken
        }

        rowView.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: NSPoint(x: 40, y: 20)))
        rowView.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: NSPoint(x: 40, y: 100)))
        rowView.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: NSPoint(x: 40, y: 100)))

        XCTAssertEqual(changedToken, token)
        XCTAssertEqual(endedToken, token)
    }

    func testItemDragCallbacksKeepTheStartedInteractionToken() throws {
        let item = TodoItem(title: "abc")
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: SelectionManager()),
            editorEntry: makeEntry()
        )
        let dragHandle = try XCTUnwrap(firstSubview(of: TodoEditorDragHandleView.self, in: rowView))
        let interaction = TodoEditorContinuousInteraction()
        let token = try XCTUnwrap(interaction.beginItemDrag(itemId: item.id))
        var changedToken: TodoEditorContinuousInteractionToken?
        var endedToken: TodoEditorContinuousInteractionToken?

        rowView.onDragBegan = { _, _ in token }
        rowView.onDragChanged = { _, _, receivedToken in
            changedToken = receivedToken
        }
        rowView.onDragEnded = { _, _, receivedToken in
            endedToken = receivedToken
        }

        dragHandle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: NSPoint(x: 8, y: 8)))
        dragHandle.mouseDragged(with: try mouseEvent(type: .leftMouseDragged, location: NSPoint(x: 12, y: 12)))
        dragHandle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: NSPoint(x: 12, y: 12)))

        XCTAssertEqual(changedToken, token)
        XCTAssertEqual(endedToken, token)
    }

    func testExplicitEditorActionRunsTheInterrupterBeforeTheAction() {
        var order: [String] = []
        let item = TodoItem(title: "动作")
        let entry = makeEntry(
            beforeExplicitAction: { order.append("interrupt") },
            toggleCompleted: { _ in order.append("action") }
        )

        entry.toggleCompleted(item.id)

        XCTAssertEqual(order, ["interrupt", "action"])
    }

    func testEscapeClearsCompletedMultipleSelection() throws {
        let item = TodoItem(title: "first")
        let otherItem = TodoItem(title: "second")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id, otherItem.id])

        var clearSelectionCount = 0
        let entry = makeEntry(
            clearSelection: {
            clearSelectionCount += 1
            selectionManager.clearAllSelection()
            },
            hasMultipleSelection: {
                selectionManager.selectedItemIds.count > 1
            }
        )

        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        rowView.keyDown(with: try escapeKeyEvent())

        XCTAssertEqual(clearSelectionCount, 1)
        XCTAssertTrue(selectionManager.selectedItemIds.isEmpty)
        XCTAssertNil(selectionManager.focusedItemId)
    }

    func testMultipleSelectionKeepsRowAsFirstResponder() throws {
        let item = TodoItem(title: "focused")
        let otherItem = TodoItem(title: "other")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id, otherItem.id])

        let entry = makeEntry(
            hasMultipleSelection: { selectionManager.selectedItemIds.count > 1 }
        )
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        let others = [otherItem.id, UUID(), UUID()]
        for mask in 1..<8 {
            let selected = Set(others.indices.filter { mask & (1 << $0) != 0 }.map { others[$0] })
            for editing in [true, false] {
                window.makeFirstResponder(editing ? textView : rowView)
                selectionManager.configureSelection(selectedItemIds: [item.id], cursorPosition: mask, focusesText: true)
                rowView.apply(snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager))
                // 单行可能已调度异步文字焦点，随后的多选必须使它失效。
                selectionManager.configureSelection(selectedItemIds: selected.union([item.id]))
                rowView.apply(snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager))
                XCTAssertTrue(window.firstResponder === rowView)
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
                XCTAssertTrue(window.firstResponder === rowView, "多选后旧的文字焦点请求不能生效")
            }
        }
    }

    func testShiftClickOnRowBlankKeepsRowAsFirstResponder() throws {
        let item = TodoItem(title: "abc")
        let otherItem = TodoItem(title: "other")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(otherItem.id), selectedItemIds: [otherItem.id], lastSelectedId: .some(otherItem.id))

        let entry = makeEntry(
            selectItem: { itemId, shiftPressed, cursorPosition in
                guard itemId == item.id else { return }
                selectionManager.handleSelect(
                    item: item,
                    extendingIn: shiftPressed ? [otherItem, item].map(\.id) : nil,
                    cursorPosition: cursorPosition
                )
            },
            hasMultipleSelection: { selectionManager.selectedItemIds.count > 1 }
        )
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        rowView.mouseDown(
            with: try mouseEvent(
                type: .leftMouseDown,
                location: NSPoint(x: 40, y: 20),
                modifierFlags: [.shift]
            )
        )
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        XCTAssertEqual(selectionManager.selectedItemIds.count, 2, "Shift 点击应形成多选")
        XCTAssertTrue(
            window.firstResponder === rowView,
            "Shift 多选后焦点应移交行，实际 firstResponder=\(String(describing: window.firstResponder))"
        )
    }

    func testBackspaceWithMultipleSelectionRoutesDeleteThroughEditorEntry() throws {
        let item = TodoItem(title: "first")
        let otherItem = TodoItem(title: "second")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id, otherItem.id])

        var deletedItemIds: [UUID] = []
        let entry = makeEntry(
            hasMultipleSelection: { selectionManager.selectedItemIds.count > 1 },
            deletePressed: { itemId, _ in
                deletedItemIds.append(itemId)
                return true
            }
        )
        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: entry
        )

        // 裸 Backspace 应路由删除；Forward Delete 与带 Cmd/Option 的
        // Backspace 不路由（保留文字编辑语义）。
        rowView.keyDown(with: try keyEvent(keyCode: 51, modifierFlags: []))
        rowView.keyDown(with: try keyEvent(keyCode: 117, modifierFlags: []))
        rowView.keyDown(with: try keyEvent(keyCode: 51, modifierFlags: [.command]))
        rowView.keyDown(with: try keyEvent(keyCode: 51, modifierFlags: [.option]))

        XCTAssertEqual(deletedItemIds, [item.id])
    }

    func testItemLevelFocusKeepsRowAsFirstResponder() throws {
        let item = TodoItem(title: "survivor")
        let selectionManager = SelectionManager()
        selectionManager.configureSelection(focusedItemId: .some(item.id), selectedItemIds: [item.id])
        // 条目级焦点（如多选删除后的承接态）：单选也不进入文字编辑。
        selectionManager.configureSelection(focusesText: false)

        let rowView = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager),
            editorEntry: .readOnly
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        let contentView = NSView(frame: window.contentLayoutRect)
        window.contentView = contentView
        rowView.frame = NSRect(x: 0, y: 0, width: 320, height: 60)
        contentView.addSubview(rowView)
        contentView.layoutSubtreeIfNeeded()

        let textView = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: rowView))
        window.makeFirstResponder(textView)

        rowView.apply(snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selectionManager))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        XCTAssertTrue(
            window.firstResponder === rowView,
            "条目级焦点应持有行级焦点，实际 firstResponder=\(String(describing: window.firstResponder))"
        )
    }

    func testSingleLineHeightAndFirstLineControlsStayAlignedDuringComposition() throws {
        let item = TodoItem(title: "")
        let selection = SelectionManager()
        let row = TodoEditorRowView(
            snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selection),
            editorEntry: makeEntry()
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 220),
            styleMask: [], backing: .buffered, defer: false
        )
        let content = try XCTUnwrap(window.contentView)
        content.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            row.topAnchor.constraint(equalTo: content.topAnchor)
        ])
        let title = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: row))
        let check = try XCTUnwrap(firstSubview(of: NSButton.self, in: row))
        let layout = try XCTUnwrap(title.layoutManager)
        let container = try XCTUnwrap(title.textContainer)
        window.makeFirstResponder(title)
        content.layoutSubtreeIfNeeded()
        let height = row.bounds.height
        func checkLayout(_ name: String) {
            content.layoutSubtreeIfNeeded()
            layout.ensureLayout(for: container)
            let textTop = row.bounds.height - row.convert(title.bounds, from: title).maxY + title.textContainerOrigin.y
            let checkMid = row.bounds.height - row.convert(check.bounds, from: check).midY
            XCTAssertEqual(row.bounds.height, height, accuracy: 0.1, name)
            if layout.numberOfGlyphs > 0 {
                let line = layout.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil)
                XCTAssertEqual(textTop + line.midY, checkMid, accuracy: 1, name)
            }
        }
        checkLayout("empty")
        item.title = "已有待办"
        row.apply(snapshot: TodoEditorItemSnapshot(item: item, selectionManager: selection))
        checkLayout("existing")
        title.insertText("", replacementRange: NSRange(location: 0, length: title.string.utf16.count))
        checkLayout("cleared")
        title.insertText("A", replacementRange: title.selectedRange())
        checkLayout("latin")
        title.setMarkedText("ce", selectedRange: NSRange(location: 2, length: 0), replacementRange: title.selectedRange())
        checkLayout("pinyin")
        title.insertText("测试", replacementRange: title.markedRange())
        checkLayout("chinese")
        title.insertText("。🌊", replacementRange: title.selectedRange())
        checkLayout("mixed")
        for text in ["文字", "1", "T", "下一行", "a", ""] {
            title.insertText(text, replacementRange: NSRange(location: 0, length: title.string.utf16.count))
            checkLayout(text)
        }
        title.insertText("首行", replacementRange: title.selectedRange())
        title.insertText("\n下一行", replacementRange: title.selectedRange())
        content.layoutSubtreeIfNeeded()
        let twoLines = row.bounds.height
        XCTAssertGreaterThan(twoLines, height)
        for text in ["首行\n下一行", "A\nB", "英文 Test\n下一行", "字🌊\n新"] {
            title.insertText(text, replacementRange: NSRange(location: 0, length: title.string.utf16.count))
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(row.bounds.height, twoLines, accuracy: 0.1)
        }
        XCTAssertEqual(row.bounds.height - row.convert(check.bounds, from: check).midY, height / 2, accuracy: 1)
    }

    func testSameSnapshotRollsOverAtNewYearWithoutReapplyingRows() throws {
        let calendar = Calendar.current
        let initial = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23)))
        let day = DaySection(date: initial)
        let section = TodoEditorSectionSnapshot(
            section: day, items: [TodoItem(title: "校对", dayDate: day.date)], selectionManager: SelectionManager()
        )
        let controller = TodoEditorViewController()
        let entry = makeEntry()
        func show(_ date: Date) {
            controller.update(sections: [section], emptyTitle: "", editorEntry: entry, referenceDay: date)
        }
        show(initial)
        let header = try XCTUnwrap(firstSubview(of: TodoEditorSectionHeader.self, in: controller.view))
        let editor = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: controller.view))
        XCTAssertEqual(header.titleButton.title, "今天")
        editor.string = "尚未提交"
        editor.setSelectedRange(NSRange(location: 1, length: 2))

        show(try XCTUnwrap(calendar.date(byAdding: .hour, value: 2, to: initial)))
        XCTAssertEqual(header.titleButton.title, "昨天")
        show(try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: initial)))
        XCTAssertEqual(header.titleButton.title, "12 月 31 日")
        show(initial)
        XCTAssertEqual(header.titleButton.title, "今天")
        XCTAssertTrue(firstSubview(of: TodoEditorTextView.self, in: controller.view) === editor)
        XCTAssertEqual(editor.string, "尚未提交")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 2))
        XCTAssertTrue(header.titleButton.isEnabled)
    }

    func testNarrowHeaderKeepsTheDateVisibleNextToALongCustomTitle() throws {
        let day = DaySection(date: .now, title: String(repeating: "很长的分组名称", count: 10))
        let snapshot = TodoEditorSectionSnapshot(
            section: day, items: [TodoItem(title: "校对", dayDate: day.date)], selectionManager: SelectionManager()
        )
        let header = TodoEditorSectionHeader(frame: NSRect(x: 0, y: 0, width: 285, height: 30))
        header.apply(snapshot)
        header.layoutSubtreeIfNeeded()
        let date = try XCTUnwrap(header.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertGreaterThanOrEqual(date.frame.width, date.intrinsicContentSize.width - 1)
        XCTAssertGreaterThan(header.titleButton.frame.width, 40)
        XCTAssertEqual(header.titleButton.title, day.title)
    }

    func testScheduledHeaderPreservesCustomTitleAndDateChangeAvailability() throws {
        let day = DaySection(date: .now, title: "出行计划")
        let selection = SelectionManager()
        let empty = TodoEditorSectionSnapshot(section: day, items: [], selectionManager: selection)
        let view = TodoEditorSectionView(snapshot: empty, editorEntry: makeEntry())
        let title = try XCTUnwrap(firstSubview(of: NSButton.self, in: view))
        XCTAssertEqual(title.title, day.title)
        XCTAssertFalse(title.isEnabled)
        XCTAssertEqual(title.toolTip, "添加待办后即可更改日期")

        let populated = TodoEditorSectionSnapshot(
            section: day, items: [TodoItem(title: "取票", dayDate: day.date)], selectionManager: selection
        )
        view.apply(snapshot: populated)
        XCTAssertTrue(title.isEnabled)
        XCTAssertEqual(title.title, day.title)
        XCTAssertNil(title.toolTip)

        view.bind(editorEntry: .readOnly)
        view.apply(snapshot: populated)
        XCTAssertFalse(title.isEnabled)
        XCTAssertEqual(title.toolTip, "只读列表")
    }

    func testFilteredCompleteDateKeepsProgressAndDateButtonWithoutBecomingEmpty() throws {
        let day = DaySection(date: .now, title: "已送印")
        let completed = TodoItem(title: "核对页码", isCompleted: true, dayDate: day.date)
        let filtered = TodoEditorSectionSnapshot(
            section: day, items: [completed], selectionManager: SelectionManager()
        ).hidingCompleted()
        let view = TodoEditorSectionView(snapshot: filtered, editorEntry: makeEntry())
        let header = try XCTUnwrap(firstSubview(of: TodoEditorSectionHeader.self, in: view))
        XCTAssertTrue(header.titleButton.isEnabled)
        XCTAssertTrue(header.arrangedSubviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "1 / 1" })
        XCTAssertNil(firstSubview(of: TodoEditorRowView.self, in: view))
        let stack = try XCTUnwrap(firstSubview(of: NSStackView.self, in: view))
        XCTAssertFalse(stack.arrangedSubviews.contains { $0 is NSButton })
    }

    func testEmptyLongTermAddButtonUsesItsOwnGroupAndRespectsReadOnlyAccess() throws {
        var additions: [TodoDropDestination] = []
        let entry = makeEntry(addItem: { additions.append($0) })
        for isUrgent in [true, false] {
            let snapshot = TodoEditorSectionSnapshot(
                id: UUID(), title: isUrgent ? "紧急" : "重要",
                destination: .longTerm(isUrgent: isUrgent), items: []
            )
            let view = TodoEditorSectionView(snapshot: snapshot, editorEntry: entry)
            let stack = try XCTUnwrap(firstSubview(of: NSStackView.self, in: view))
            let add = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? NSButton }.first)
            XCTAssertEqual(add.title, "添加待办")
            XCTAssertTrue(add.isEnabled)
            add.performClick(nil)

            view.bind(editorEntry: .readOnly)
            view.apply(snapshot: snapshot)
            XCTAssertFalse(add.isEnabled)
        }
        XCTAssertEqual(additions, [.longTerm(isUrgent: true), .longTerm(isUrgent: false)])
    }

    func testSidebarDropOwnerSurvivesFrameChangesAndReplacement() throws {
        let session = TodoEditorDragSession.shared
        defer { session.end(); session.clearSidebarTargets() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 360),
                              styleMask: [], backing: .buffered, defer: true)
        let content = try XCTUnwrap(window.contentView)
        for destination: SidebarDestination in [.longTerm, .month(year: 2025, month: 12), .month(year: 2026, month: 1)] {
            func attach(_ x: CGFloat) -> SidebarDropFrameView {
                let target = SidebarDropFrameView(frame: .zero)
                target.destination = destination
                target.dragSession = session
                target.updateFrame()
                target.frame = NSRect(x: x, y: 40, width: 100, height: 40)
                content.addSubview(target)
                return target
            }
            let old = attach(10)
            XCTAssertTrue(session.isSidebarTargetRegistered(destination))
            let new = attach(170)
            old.updateFrame()
            old.removeFromSuperview()
            XCTAssertTrue(session.isSidebarTargetRegistered(destination))
            for offset: CGFloat in [0, 5, 20, 85] {
                new.setFrameOrigin(NSPoint(x: 170 + offset, y: 40))
                new.setFrameSize(NSSize(width: 100 + offset, height: 40))
                let center = window.convertPoint(toScreen: new.convert(NSPoint(x: 50, y: 20), to: nil))
                session.begin(itemId: UUID(), screenLocation: center)
                XCTAssertEqual(session.hoveredSidebarDestination, destination)
                session.update(screenLocation: NSPoint(x: center.x - 100, y: center.y))
                XCTAssertNil(session.hoveredSidebarDestination)
                session.end()
            }
            new.removeFromSuperview()
            XCTAssertFalse(session.isSidebarTargetRegistered(destination))
        }
    }

    func testDragHandleRendersIdleAfterEndCancellationOrWindowRemoval() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [], backing: .buffered, defer: true)
        let content = try XCTUnwrap(window.contentView)
        let handle = TodoEditorDragHandleView(frame: NSRect(x: 0, y: 0, width: 20, height: 30))
        content.addSubview(handle)
        func pixels() throws -> Data {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 30,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 80, bitsPerPixel: 32))
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            context.cgContext.clear(handle.bounds)
            handle.draw(handle.bounds)
            return Data(bytes: try XCTUnwrap(bitmap.bitmapData), count: 30 * 80)
        }
        let idle = try pixels()
        let event = try mouseEvent(type: .leftMouseDragged, location: NSPoint(x: 4, y: 5))
        for mode in 0..<3 {
            for length in [1, 4, 10] {
                handle.mouseDown(with: try mouseEvent(type: .leftMouseDown, location: .zero))
                for _ in 0..<length { handle.mouseDragged(with: event) }
                XCTAssertNotEqual(try pixels(), idle)
                switch mode {
                case 0: handle.mouseUp(with: try mouseEvent(type: .leftMouseUp, location: .zero))
                case 1: handle.resetInteractionState()
                default:
                    handle.removeFromSuperview()
                    content.addSubview(handle)
                }
                XCTAssertEqual(try pixels(), idle)
            }
        }
    }

    func testColumnReorderKeepsTheEditingViewAndItsLiveSelection() throws {
        let controller = TodoEditorViewController()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.contentViewController = controller
        defer { window.contentViewController = nil }
        let day = DaySection()
        let target = TodoItem(title: "把🌊保留下来", dayDate: day.date)
        let others = (1...4).map { TodoItem(title: String($0), dayDate: day.date) }
        let selection = SelectionManager()
        selection.handleSelect(item: target)
        let entry = makeEntry()
        func render(_ items: [TodoItem]) {
            let snapshot = TodoEditorSectionSnapshot(section: day, items: items, selectionManager: selection)
            controller.update(sections: [snapshot], emptyTitle: "", editorEntry: entry)
            controller.view.layoutSubtreeIfNeeded()
        }
        render([target] + others)
        let text = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: controller.view))
        XCTAssertTrue(window.makeFirstResponder(text))
        let range = NSRange(location: 1, length: 2)
        text.setSelectedRange(range)
        for index in [4, 2, 0, 3] {
            var items = others
            items.insert(target, at: index)
            render(items)
            XCTAssertTrue(window.firstResponder === text)
            XCTAssertEqual(text.selectedRange(), range)
            XCTAssertEqual((text.string as NSString).substring(with: range), "🌊")
        }
    }

    func testReorderingAndWrappingKeepEveryRowVisibleWithoutAnExtraRefresh() throws {
        let controller = TodoEditorViewController()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 260),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.contentViewController = controller
        defer { window.contentViewController = nil }
        let day = DaySection()
        var items = (0..<10).map { TodoItem(title: String($0), indentLevel: $0 % 4, dayDate: day.date) }
        let entry = makeEntry()
        var identities = [UUID: ObjectIdentifier]()
        for width: CGFloat in [340, 720, 480, 340] {
            items.reverse()
            items[1].title = String(repeating: "长文本🌊 ", count: 50)
            window.setContentSize(NSSize(width: width, height: 260))
            controller.update(sections: [.init(section: day, items: items)], emptyTitle: "", editorEntry: entry)
            controller.view.layoutSubtreeIfNeeded()
            let group = try XCTUnwrap(firstSubview(of: TodoEditorSectionView.self, in: controller.view))
            XCTAssertEqual(group.orderedRows.count, items.count)
            var y: CGFloat = 0
            for (row, item) in zip(group.orderedRows, items) {
                XCTAssertEqual(identities[item.id, default: ObjectIdentifier(row)], ObjectIdentifier(row))
                identities[item.id] = ObjectIdentifier(row)
                let text = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: row))
                XCTAssertEqual(text.string, item.title)
                XCTAssertEqual(row.frame.minY, y, accuracy: 0.5)
                XCTAssertEqual(row.frame.width, group.frame.width - 24, accuracy: 0.5)
                XCTAssertGreaterThanOrEqual(row.frame.height, text.intrinsicContentSize.height + 14)
                y = row.frame.maxY
            }
            XCTAssertEqual(try XCTUnwrap(group.orderedRows.first?.superview).bounds.height, y, accuracy: 0.5)
        }
    }

    func testRepeatedEditingAndScrollingConvergeWithoutAnotherLayoutPass() throws {
        let controller = TodoEditorViewController()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 260),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.contentViewController = controller
        defer { window.contentViewController = nil }
        let day = DaySection()
        let rows = (0..<24).map { TodoItem(title: String($0), indentLevel: $0 % 4, dayDate: day.date) }
        let entry = makeEntry()
        for width: CGFloat in [340, 480, 720, 340] {
            window.setContentSize(NSSize(width: width, height: 260))
            for count in [1, 30, 60, 1] {
                rows[0].title = String(repeating: "候选 🌊", count: count)
                let snapshot = TodoEditorSectionSnapshot(section: day, items: rows)
                controller.update(sections: [snapshot], emptyTitle: "", editorEntry: entry)
                let scroll = try XCTUnwrap(firstSubview(of: NSScrollView.self, in: controller.view))
                let document = try XCTUnwrap(scroll.documentView)
                let text = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: document))
                for offset: CGFloat in [0, 500, 30, 0] {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
                    controller.view.layoutSubtreeIfNeeded()
                    let frames = [document.frame, text.frame]
                    let constraints = allConstraintIdentities(in: document)
                    controller.update(sections: [snapshot], emptyTitle: "", editorEntry: entry)
                    controller.view.layoutSubtreeIfNeeded()
                    XCTAssertEqual([document.frame, text.frame], frames)
                    XCTAssertEqual(allConstraintIdentities(in: document), constraints)
                    XCTAssertFalse(text.needsLayout)
                    XCTAssertFalse(document.needsLayout)
                }
            }
        }
    }

    func testStackPreservesIdentityAndWidthForEveryOrderedSubset() throws {
        struct Key: Identifiable { let id = UUID() }
        let keys = (0..<4).map { _ in Key() }
        for start in [0, 1] {
            let rows = EditorStack<NSView>()
            let stack = rows.stack
            stack.orientation = .vertical
            stack.alignment = .leading
            let header = NSView()
            if start == 1 { stack.addArrangedSubview(header) }
            func check(_ items: [Key]) throws {
                let previous = rows.views
                rows.update(items, start: start) { existing, _, _ in
                    existing ?? NSView()
                }
                XCTAssertEqual(stack.arrangedSubviews.count, start + items.count)
                if start == 1 { XCTAssertTrue(stack.arrangedSubviews.first === header) }
                XCTAssertEqual(Set(rows.views.keys), Set(items.map(\.id)))
                for (id, view) in previous {
                    if let current = rows.views[id] { XCTAssertTrue(current === view) }
                    else { XCTAssertNil(view.superview) }
                }
                for (i, item) in items.enumerated() {
                    let view = try XCTUnwrap(rows.views[item.id])
                    XCTAssertTrue(stack.arrangedSubviews[start + i] === view)
                    let widths = stack.constraints.filter {
                        $0.firstItem === view && $0.firstAttribute == .width && $0.secondItem === stack && $0.isActive
                    }
                    XCTAssertEqual(widths.count, 1)
                }
            }
            func visit(_ prefix: [Key], _ remaining: [Key]) throws {
                try check(prefix)
                try check(prefix.reversed())
                try check(prefix)
                for next in remaining {
                    try visit(prefix + [next], remaining.filter { $0.id != next.id })
                }
            }
            try visit([], keys)
            try check([])
        }
    }

    func testRepeatedSnapshotsKeepRowsAndRefreshStylesForEveryUTF16Unit() throws {
        let selection = SelectionManager()
        let entry = makeEntry()
        let section = DaySection(date: .now)
        let item = TodoItem(title: "draft", dayDate: section.date)
        let controller = TodoEditorViewController()
        for title in ["English", "中文", "🌊e\u{301}", "多行\n换行"] {
            for completed in [false, true, false] {
                item.title = title
                item.isCompleted = completed
                let snapshot = TodoEditorSectionSnapshot(section: section, items: [item], selectionManager: selection)
                controller.update(sections: [snapshot], emptyTitle: "", editorEntry: entry)
                let row = try XCTUnwrap(firstSubview(of: TodoEditorRowView.self, in: controller.view))
                let field = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: row))
                let constraints = allConstraintIdentities(in: row)
                for _ in 0..<5 {
                    controller.update(sections: [snapshot], emptyTitle: "", editorEntry: entry)
                    XCTAssertTrue(firstSubview(of: TodoEditorRowView.self, in: controller.view) === row)
                    XCTAssertEqual(allConstraintIdentities(in: row), constraints)
                    XCTAssertEqual(field.string, title)
                    for i in 0..<title.utf16.count {
                        let style = field.textStorage?.attribute(.strikethroughStyle, at: i, effectiveRange: nil) as? Int
                        XCTAssertEqual(style ?? 0, completed ? NSUnderlineStyle.single.rawValue : 0)
                    }
                }
            }
        }
    }

    func testHeaderKeepsDateAndEditingStateAcrossWidthsAndDayChanges() throws {
        let calendar = Calendar.current
        for year in [2023, 2024, 2025, 2026] {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: 12, day: 31)))
            let section = DaySection(date: date)
            let snapshot = TodoEditorSectionSnapshot(section: section, items: [TodoItem(title: "test", dayDate: date)],
                                                       selectionManager: SelectionManager())
            let controller = TodoEditorViewController()
            let entry = makeEntry()
            controller.update(sections: [snapshot], emptyTitle: "", editorEntry: entry, referenceDay: date)
            let field = try XCTUnwrap(firstSubview(of: TodoEditorTextView.self, in: controller.view))
            field.string = "尚未提交"
            for (delta, expected) in [(1, "昨天"), (0, "今天"), (2, "12 月 31 日")] {
                let next = try XCTUnwrap(calendar.date(byAdding: .day, value: delta, to: date))
                controller.update(sections: [snapshot], emptyTitle: "", editorEntry: entry, referenceDay: next)
                XCTAssertEqual(firstSubview(of: TodoEditorSectionHeader.self, in: controller.view)?.titleButton.title, expected)
                XCTAssertEqual(field.string, "尚未提交")
            }
            for width in [285, 320, 480, 720] {
                section.title = String(repeating: "日期", count: width / 5)
                let header = TodoEditorSectionHeader(frame: NSRect(x: 0, y: 0, width: width, height: 30))
                header.apply(.init(section: section, items: [TodoItem(title: "test", dayDate: date)],
                                   selectionManager: SelectionManager()))
                header.layoutSubtreeIfNeeded()
                let label = try XCTUnwrap(header.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
                XCTAssertGreaterThanOrEqual(label.frame.width, label.intrinsicContentSize.width - 1)
                XCTAssertGreaterThan(header.titleButton.frame.width, 40)
            }
        }
    }

    private func makeEntry(
        access: TodoEditorAccess = .editable,
        claimCurrentList: @escaping () -> Bool = { true },
        beforeExplicitAction: @escaping () -> Void = {},
        titleChanged: @escaping (UUID, TodoTextEditEvent) -> Void = { _, _ in },
        textSelectionChanged: @escaping (UUID, TodoTextSelection) -> Void = { _, _ in },
        inputSessionEnded: @escaping () -> Void = {},
        selectItem: @escaping (UUID, Bool, Int?) -> Void = { _, _, _ in },
        clearSelection: @escaping () -> Void = {},
        captureDragSelectionBefore: @escaping () -> Void = {},
        discardPreparedDragSelection: @escaping () -> Void = {},
        beginDragSelection: @escaping (UUID, Int?) -> Bool = { _, _ in true },
        updateDragSelection: @escaping (UUID) -> Void = { _ in },
        endDragSelection: @escaping () -> Void = {},
        cancelDragSelection: @escaping () -> Void = {},
        hasMultipleSelection: @escaping () -> Bool = { false },
        addItem: @escaping (TodoDropDestination) -> Void = { _ in },
        enterPressed: @escaping (UUID, EnterAction) -> Bool = { _, _ in false },
        deletePressed: @escaping (UUID, TodoTextSelection) -> Bool = { _, _ in false },
        prepareItemDrag: @escaping (UUID) -> Bool = { _ in true },
        dropLayout: @escaping (UUID, TodoDropDestination) -> TodoGroupDropLayout? = { _, _ in nil },
        reportDropRejection: @escaping (TodoListActionRejection) -> Void = { _ in },
        toggleCompleted: @escaping (UUID) -> Void = { _ in },
        indent: @escaping (UUID) -> Void = { _ in },
        outdent: @escaping (UUID) -> Void = { _ in },
        moveFocus: @escaping (UUID, VerticalMoveDirection, Int, CGFloat?) -> Void = { _, _, _, _ in },
        moveItemByKeyboard: @escaping (UUID, TodoParentChildGroupMoveDirection) -> Void = { _, _ in },
        moveDraggedItem: @escaping (UUID, TodoDropDestination, Int, Int) -> Void = { _, _, _, _ in },
        moveDraggedItemToSidebar: @escaping (UUID, SidebarDestination) -> Void = { _, _ in },
        sectionDateChanged: @escaping (UUID, Date) -> Void = { _, _ in }
    ) -> TodoEditorEntry {
        guard access.isEditable else { return .readOnly }
        return TodoEditorEntry(.init(
            claimCurrentList: claimCurrentList,
            titleChanged: titleChanged,
            textSelectionChanged: textSelectionChanged,
            inputSessionEnded: inputSessionEnded,
            selectItem: selectItem,
            clearSelection: clearSelection,
            captureDragSelectionBefore: captureDragSelectionBefore,
            discardPreparedDragSelection: discardPreparedDragSelection,
            beginDragSelection: beginDragSelection,
            updateDragSelection: updateDragSelection,
            endDragSelection: endDragSelection,
            cancelDragSelection: cancelDragSelection,
            hasMultipleSelection: hasMultipleSelection,
            addItem: addItem,
            enterPressed: enterPressed,
            deletePressed: deletePressed,
            prepareItemDrag: prepareItemDrag,
            dropLayout: dropLayout,
            reportDropRejection: reportDropRejection,
            toggleCompleted: toggleCompleted,
            indent: indent,
            outdent: outdent,
            moveFocus: moveFocus,
            moveItemByKeyboard: moveItemByKeyboard,
            moveDraggedItem: moveDraggedItem,
            moveDraggedItemToSidebar: moveDraggedItemToSidebar,
            sectionDateChanged: sectionDateChanged,
            canChangeSectionDate: { _, _ in false }
        )).withBeforeExplicitAction(beforeExplicitAction)
    }

    private func mouseEvent(
        type: NSEvent.EventType,
        location: NSPoint,
        modifierFlags: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: location,
            modifierFlags: modifierFlags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
    }

    private func escapeKeyEvent() throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: 53
        ))
    }

    private func keyEvent(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifierFlags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    private func allConstraintIdentities(in view: NSView) -> [ObjectIdentifier] {
        var identities = view.constraints.map { ObjectIdentifier($0) }
        for subview in view.subviews {
            identities.append(contentsOf: allConstraintIdentities(in: subview))
        }
        return identities
    }

    private func firstSubview<T: NSView>(of type: T.Type, in view: NSView) -> T? {
        if let matchingView = view as? T {
            return matchingView
        }
        for subview in view.subviews {
            if let matchingView = firstSubview(of: type, in: subview) {
                return matchingView
            }
        }
        return nil
    }
}
