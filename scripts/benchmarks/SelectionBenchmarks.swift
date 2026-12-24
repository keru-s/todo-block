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
}
