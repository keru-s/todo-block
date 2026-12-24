import AppKit
import SwiftData
import XCTest
@testable import todo_block

@MainActor
final class SelectionBenchmarks: XCTestCase {
    func testSelection() throws {
        let day = Date(timeIntervalSince1970: 1_780_000_000)
        let calendar = Calendar.current
        let scope = TodoClipboardScope.scheduledMonth(
            year: calendar.component(.year, from: day), month: calendar.component(.month, from: day)
        )
        for count in [100, 1000, 10000] {
            let container = try TestStore.memory()
            let store = TodoStore.shared
            defer { store.reset() }
            let context = container.mainContext
            context.autosaveEnabled = false
            var ids = [UUID]()
            for i in 0..<count {
                let row = TodoItem(title: "row \(i)", sortOrder: Double(i),
                                   dayDate: day.addingTimeInterval(-86400 * Double(i / 20)))
                ids.append(row.id)
                if i.isMultiple(of: 20) { context.insert(DaySection(date: row.dayDate, title: "day")) }
                context.insert(row)
            }
            try context.save()
            store.initialize(with: context)
            let selection = SelectionManager()
            let module = TodoListParticipationModule(actionModule: TodoListActionModule(
                store: store, selectionManager: selection, commandScope: scope
            ))
            module.appear(isActive: true)
            let editor = module.editorEntry
            for action in ["click", "dragStart", "shift", "enter", "toggle"] {
                var samples = [UInt64]()
                for i in 0..<34 {
                    let index = (i * 7) % 19 + 1
                    if action == "shift" { editor.selectItem(ids[0], shiftPressed: false, cursorPosition: 0) }
                    if action == "enter" || action == "toggle" {
                        editor.selectItem(ids[index], shiftPressed: false, cursorPosition: 0)
                    }
                    let start = DispatchTime.now().uptimeNanoseconds
                    if action == "enter" {
                        _ = editor.enterPressed(ids[index], .insertSiblingBelow)
                    } else if action == "toggle" {
                        editor.toggleCompleted(ids[index])
                    } else if action == "dragStart" {
                        _ = editor.beginDragSelection(ids[index], nil)
                    } else {
                        editor.selectItem(ids[index], shiftPressed: action == "shift", cursorPosition: 0)
                    }
                    let elapsed = DispatchTime.now().uptimeNanoseconds - start
                    if i == 0 { print("FIRST_NS", count, action, elapsed) }
                    if i >= 3 { samples.append(elapsed) }
                    if action == "enter" || action == "toggle" {
                        let rows = store.items(for: day)
                        if action == "enter" {
                            XCTAssertEqual(rows.count, 21)
                            XCTAssertEqual(rows[index + 1].id, selection.focusedItemId)
                            XCTAssertTrue(rows[index + 1].title.isEmpty)
                        } else {
                            XCTAssertEqual(rows.filter(\.isCompleted).map(\.id), [ids[index]])
                        }
                        XCTAssertTrue(store.undo())
                        XCTAssertEqual(store.items(for: day).map(\.id), Array(ids.prefix(20)))
                        continue
                    }
                    XCTAssertEqual(selection.focusedItemId, ids[index])
                    XCTAssertEqual(selection.selectedItemIds, action == "shift" ? Set(ids[0...index]) : [ids[index]])
                    if action == "dragStart" {
                        XCTAssertTrue(selection.isDragSelecting)
                        editor.endDragSelection()
                    }
                }
                print("SELECTION_NS", count, action, samples.map(String.init).joined(separator: ","))
            }
            module.update(isActive: false)
        }
    }

    func testEditorUpdates() throws { try measureEditor(inWindow: false) }
    func testWindowUpdates() throws { try measureEditor(inWindow: true) }

    func testMonthUpdates() throws { try measureEditor(inWindow: true, month: true) }

    private func measureEditor(inWindow: Bool, month: Bool = false) throws {
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_780_000_000))
        let scope = TodoClipboardScope.scheduledMonth(
            year: Calendar.current.component(.year, from: day), month: Calendar.current.component(.month, from: day)
        )
        for count in [20, 100] {
            let container = try TestStore.memory()
            let store = TodoStore.shared
            defer { store.reset() }
            let context = container.mainContext
            context.autosaveEnabled = false
            var sections = [DaySection]()
            var ids = [UUID]()
            for index in 0..<count {
                let date = Calendar.current.date(byAdding: .day, value: -(index / 20), to: day)!
                if index.isMultiple(of: 20) {
                    let section = DaySection(date: date, title: "day")
                    context.insert(section)
                    sections.append(section)
                }
                let item = TodoItem(title: "row \(index)", sortOrder: Double(index), dayDate: date)
                ids.append(item.id)
                context.insert(item)
            }
            try context.save()
            store.initialize(with: context)
            let selection = SelectionManager()
            let module = TodoListParticipationModule(actionModule: TodoListActionModule(
                store: store, selectionManager: selection, commandScope: scope
            ))
            module.appear(isActive: true)
            let editor = module.editorEntry
            let controller = TodoEditorViewController()
            controller.view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
            let window = inWindow ? NSWindow(
                contentRect: controller.view.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: true
            ) : nil
            window?.contentViewController = controller
            defer { window?.contentViewController = nil }
            #if HAS_EDITOR_PROJECTION
            let projection = TodoEditorProjection()
            #endif
            func contentForView() -> [TodoEditorSectionSnapshot] {
                if month {
                    #if HAS_EDITOR_PROJECTION
                    return projection.sections(scope, selection: selection)
                    #else
                    // 旧 TodoListView.appKitEditorSections 的月查询与映射。
                    let calendar = Calendar.current
                    let days = store.sections(year: calendar.component(.year, from: day),
                                              month: calendar.component(.month, from: day))
                    return days.map { TodoEditorSectionSnapshot(section: $0, items: store.items(for: $0.date),
                                                                 selectionManager: selection) }
                    #endif
                }
                return sections.map { TodoEditorSectionSnapshot(section: $0, items: store.items(for: $0.date),
                                                                 selectionManager: selection) }
            }
            func render() {
                let content = contentForView()
                controller.update(sections: content, emptyTitle: "", editorEntry: editor)
                controller.view.layoutSubtreeIfNeeded()
            }
            render()
            XCTAssertTrue(controller.view.window === window)
            for toggle in [false, true] {
                let action = (month ? "month" : inWindow ? "window" : "render") + (toggle ? "Toggle" : "Click")
                var samples = [UInt64]()
                for i in 0..<34 {
                    let id = ids[(i * 7) % 19 + 1]
                    if toggle {
                        editor.selectItem(id, shiftPressed: false, cursorPosition: 0)
                        render()
                    }
                    let start = DispatchTime.now().uptimeNanoseconds
                    if toggle { editor.toggleCompleted(id) }
                    else { editor.selectItem(id, shiftPressed: false, cursorPosition: 0) }
                    render()
                    let elapsed = DispatchTime.now().uptimeNanoseconds - start
                    if i == 0 { print("FIRST_NS", count, action, elapsed) }
                    if i >= 3 { samples.append(elapsed) }
                    if month {
                        let content = contentForView()
                        XCTAssertEqual(content.flatMap(\.items).count, count)
                        XCTAssertEqual(content.first?.items.filter(\.isCompleted).map(\.id), toggle ? [id] : [])
                        if !toggle { XCTAssertEqual(content.first?.items.first(where: \.isFocused)?.id, id) }
                    }
                    XCTAssertNotEqual(window?.isVisible, true)
                    XCTAssertNotEqual(window?.isKeyWindow, true)
                    if toggle {
                        XCTAssertEqual(store.items(for: day).filter(\.isCompleted).map(\.id), [id])
                        XCTAssertTrue(store.undo())
                        render()
                        XCTAssertEqual(store.items(for: day).map(\.id), Array(ids.prefix(20)))
                    } else {
                        XCTAssertEqual(selection.focusedItemId, id)
                    }
                }
                print("SELECTION_NS", count, action, samples.map(String.init).joined(separator: ","))
            }
            module.update(isActive: false)
        }
    }

    #if HAS_EDITOR_PROJECTION
    func testConsecutiveCompletionsAndFocus() async throws {
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_780_000_000))
        let scope = TodoClipboardScope.day(day)
        for nested in [false, true] {
            let container = try TestStore.memory()
            let context = container.mainContext
            context.autosaveEnabled = false
            let store = TodoStore.shared
            defer { store.reset() }
            context.insert(DaySection(date: day))
            let rows = (0..<100).map { i in
                TodoItem(title: "row \(i)", isCompleted: i >= 80, indentLevel: nested ? i % 2 : 0,
                         sortOrder: Double(i), dayDate: day)
            }
            for row in rows { context.insert(row) }
            try context.save()
            store.initialize(with: context)
            let selection = SelectionManager()
            let module = TodoListParticipationModule(actionModule: TodoListActionModule(
                store: store, selectionManager: selection, commandScope: scope, todayProvider: { day }))
            module.appear(isActive: true)
            let editor = module.editorEntry
            let projection = TodoEditorProjection()
            let controller = TodoEditorViewController()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: true)
            window.contentViewController = controller
            defer {
                module.update(isActive: false)
                window.contentViewController = nil
            }
            func render() {
                controller.update(sections: projection.sections(scope, selection: selection), emptyTitle: "", editorEntry: editor)
                controller.view.layoutSubtreeIfNeeded()
            }
            render()
            var focus = [UInt64](), toggle = [UInt64]()
            for i in 0..<34 {
                let row = rows[i * 2]
                let start = DispatchTime.now().uptimeNanoseconds
                editor.selectItem(row.id, shiftPressed: false, cursorPosition: 0)
                render()
                while (window.firstResponder as? TodoEditorTextView)?.string != row.title {
                    guard DispatchTime.now().uptimeNanoseconds - start < 1_000_000_000 else {
                        return XCTFail("文本编辑器未接管输入")
                    }
                    await Task.yield()
                }
                let ready = DispatchTime.now().uptimeNanoseconds - start
                let begin = DispatchTime.now().uptimeNanoseconds
                editor.toggleCompleted(row.id)
                render()
                let elapsed = DispatchTime.now().uptimeNanoseconds - begin
                if i >= 3 { focus.append(ready); toggle.append(elapsed) }
                XCTAssertTrue(row.isCompleted)
                XCTAssertEqual(rows[i * 2 + 1].isCompleted, nested)
                XCTAssertEqual(store.items(for: day).filter(\.isCompleted).count, 20 + (i + 1) * (nested ? 2 : 1))
                XCTAssertFalse(window.isVisible || window.isKeyWindow)
            }
            let kind = nested ? "nested" : "flat"
            print("INTERACTION_NS", kind, "focus", focus.map(String.init).joined(separator: ","))
            print("INTERACTION_NS", kind, "toggle", toggle.map(String.init).joined(separator: ","))
        }
    }

    func testCopyGroup() throws {
        for count in [100, 1000, 10000] {
            let container = try TestStore.memory()
            let context = container.mainContext
            context.autosaveEnabled = false
            let store = TodoStore.shared
            defer { store.reset() }
            let day = Calendar.current.startOfDay(for: .now)
            context.insert(DaySection(date: day))
            var ids = [UUID]()
            for i in 0..<count {
                let row = TodoItem(title: "row \(i)", indentLevel: i % 2, sortOrder: Double(i), dayDate: day)
                ids.append(row.id)
                context.insert(row)
            }
            try context.save()
            store.initialize(with: context)
            for partial in [false, true] {
                let roots = Set(ids.indices.filter { !partial || $0 % 4 == 0 }.map { ids[$0] })
                let selection = TodoClipboardSelectionSnapshot(focusedItemId: nil, selectedItemIds: roots)
                let indices = ids.indices.filter { !partial || $0 % 4 < 2 }
                let expectedIDs = Set(indices.map { ids[$0] })
                let expected = indices.map { ($0 % 2 == 0 ? "" : "  ") + "- [ ] row \($0)" }.joined(separator: "\n")
                var times = [UInt64]()
                for i in 0..<12 {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let result = store.exportMarkdown(scope: .day(day), selection: selection)
                    let elapsed = DispatchTime.now().uptimeNanoseconds - start
                    XCTAssertEqual(result?.ids, expectedIDs)
                    XCTAssertEqual(result?.markdown, expected)
                    if i > 0 { times.append(elapsed) }
                }
                print("INTERACTION_NS", count, partial ? "subtrees" : "copy", times.map(String.init).joined(separator: ","))
            }
        }
    }

    func testWriteCosts() throws {
        let container = try TestStore.memory()
        let context = container.mainContext
        context.autosaveEnabled = false
        let store = TodoStore.shared
        store.initialize(with: context)
        defer { store.reset() }
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_780_000_000))
        let first = store.createItem(title: "input", dayDate: day)
        for _ in 1...19 { _ = store.createItem(title: "other", dayDate: day) }
        try context.save()
        var values: [String: [UInt64]] = [:]
        for i in 0..<210 {
            let present = TodoItemSnapshot(from: first)
            let change = TodoItemTransition(before: present, after: present.replacing(
                isCompleted: true, sortOrder: 21_000))
            let item = TodoItemSnapshot(title: "", indentLevel: 0, sortOrder: 1500,
                                        containerKindRaw: TodoContainerKind.scheduled.rawValue, dayDate: day)
            for (key, transition) in [("toggle", change), ("enter", .init(before: nil, after: item))] {
                let unit = TodoOperationUnit(actionName: key, itemTransitions: [transition])
                let start = DispatchTime.now().uptimeNanoseconds
                let done = store.undoManager.perform(unit, store: store)
                let end = DispatchTime.now().uptimeNanoseconds
                if i >= 10 { values[key, default: []].append(end - start) }
                XCTAssertTrue(done)
                if key == "toggle" {
                    XCTAssertTrue(first.isCompleted)
                    XCTAssertEqual(store.items(for: day).last?.id, first.id)
                } else {
                    XCTAssertEqual(store.items(for: day)[1].id, item.id)
                }
                XCTAssertTrue(store.undo())
                XCTAssertEqual(store.items(for: day).first?.id, first.id)
            }
        }
        for (key, ns) in values {
            XCTAssertEqual(ns.count, 200)
            print("WRITE_NS", key, ns.map(String.init).joined(separator: ","))
        }
    }
    #endif
}
