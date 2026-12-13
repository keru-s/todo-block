import AppKit
import XCTest
@testable import todo_block

@MainActor
final class TodoListPresentationTests: XCTestCase {
    func testDayChangeWakeAndClockNotificationsRefreshTheMainWindowWithoutEdits() throws {
        let notifications = NotificationCenter()
        let workspace = NotificationCenter()
        let calendar = Calendar.current
        var now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12)))
        let day = MainWindowDay(now: { now }, notifications: notifications, workspaceNotifications: workspace)
        let changes: [(NotificationCenter, Notification.Name)] = [
            (notifications, .NSCalendarDayChanged),
            (workspace, NSWorkspace.didWakeNotification),
            (notifications, .NSSystemClockDidChange),
            (notifications, .NSSystemTimeZoneDidChange),
            (notifications, NSApplication.didBecomeActiveNotification)
        ]

        for (center, name) in changes {
            now = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: now))
            let expected = calendar.startOfDay(for: now)
            center.post(name: name, object: nil)
            let deadline = Date.now.addingTimeInterval(1)
            while day.date != expected, Date.now < deadline {
                RunLoop.main.run(until: Date.now.addingTimeInterval(0.01))
            }
            XCTAssertEqual(day.date, expected, name.rawValue)
            let month: SidebarDestination = name == .NSCalendarDayChanged
                ? .month(year: 2026, month: 12) : .month(year: 2027, month: 1)
            XCTAssertEqual(day.month, month, name.rawValue)
        }
    }

    func testTodayReadsTheCurrentMonthEvenBeforeTheWakeNotification() throws {
        let calendar = Calendar.current
        var now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23)))
        let day = MainWindowDay(now: { now }, notifications: NotificationCenter(), workspaceNotifications: NotificationCenter())
        now = try XCTUnwrap(calendar.date(byAdding: .hour, value: 2, to: now))
        XCTAssertEqual(day.month, .month(year: 2026, month: 12))
        XCTAssertEqual(day.refresh(), .month(year: 2027, month: 1))
        XCTAssertEqual(day.date, calendar.startOfDay(for: now))
        XCTAssertEqual(SidebarMonths(sections: [], currentMonth: day.month).destinations, [.month(year: 2027, month: 1)])
    }

    func testMonthGridUsesExistingDestinationsAndKeepsCurrentMonthUnmarkedWhenEmpty() throws {
        let now = SidebarDestination.month(year: 2026, month: 12)
        let days = try [(2026, 8, 1), (2023, 2, 2), (2026, 8, 15), (2023, 10, 3)].map { year, month, day in
            let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: year, month: month, day: day)))
            return DaySection(date: date)
        }
        let index = SidebarMonths(sections: days, currentMonth: now)
        XCTAssertEqual(index.years, [2026, 2023])
        XCTAssertEqual(index.destinations, [
            now, .month(year: 2026, month: 8), .month(year: 2023, month: 10), .month(year: 2023, month: 2)
        ])
        XCTAssertEqual(index.marked, Set(index.destinations.dropFirst()))
        XCTAssertEqual(SidebarMonths(sections: [], currentMonth: now).destinations, [now])
    }

    func testFilterRetainsOnlyAncestorsNeededForOpenChildrenAndPreservesSourceOrder() {
        let section = snapshot([(0, true), (1, true), (2, true), (1, true), (2, false), (0, true), (0, false)])
        let filtered = section.hidingCompleted()
        XCTAssertEqual(filtered.items.map(\.title), ["0", "3", "4", "6"])
        XCTAssertEqual(filtered.items.map(\.indentLevel), [0, 1, 2, 0])
        XCTAssertEqual(filtered.allItems, section.items)
        XCTAssertEqual(filtered.hidingCompleted(), filtered)
        XCTAssertEqual(filtered.destination, section.destination)
        XCTAssertEqual(filtered.id, section.id)
    }

    func testFilterAndDropUseEffectiveHierarchyWithoutRewritingSkippedLevels() {
        let section = snapshot([(0, false), (2, true), (2, false), (0, true)])
        let filtered = section.hidingCompleted()
        XCTAssertEqual(filtered.items.map(\.title), ["0", "1", "2"])
        XCTAssertEqual(filtered.allItems.map(\.indentLevel), [0, 2, 2, 0])
        XCTAssertEqual(filtered.hidingCompleted(), filtered)

        let gap = snapshot([(0, false), (2, true), (0, false)]).hidingCompleted()
        XCTAssertEqual(gap.insertionIndex(forVisibleIndex: 1, indentLevel: 2), 1)
    }

    func testFilteredInsertionKeepsTheVisibleParentAcrossAHiddenBranch() {
        let section = snapshot([(0, false), (1, true), (0, true), (1, true), (0, false), (0, true)])
        let filtered = section.hidingCompleted()
        XCTAssertEqual(filtered.items.map(\.title), ["0", "4"])
        XCTAssertEqual(filtered.insertionIndex(forVisibleIndex: 0, indentLevel: 0), 0)
        XCTAssertEqual(filtered.insertionIndex(forVisibleIndex: 1, indentLevel: 0), 4)
        XCTAssertEqual(filtered.insertionIndex(forVisibleIndex: 1, indentLevel: 1), 2)
        XCTAssertEqual(filtered.insertionIndex(forVisibleIndex: 2, indentLevel: 1), 5)
        XCTAssertEqual(filtered.insertionIndex(forVisibleIndex: 2, indentLevel: 0), 6)
        for index in 0...section.items.count {
            XCTAssertEqual(section.insertionIndex(forVisibleIndex: index, indentLevel: 1), index)
        }
    }

    func testFilteringSelectionExcludesHiddenTargetsWithoutClearingOtherMonths() throws {
        let section = snapshot([(0, false), (0, true), (0, false)])
        let ids = section.items.map(\.id)
        let filtered = section.hidingCompleted()
        let selection = SelectionManager()
        selection.configureSelection(
            focusedItemId: .some(ids[1]), selectedItemIds: Set(ids), lastSelectedId: .some(ids[1]),
            cursorPosition: 1, textSelectionLength: 1
        )
        XCTAssertNil(selection.excludingHiddenRows(in: [section]))
        let visible = try XCTUnwrap(selection.excludingHiddenRows(in: [filtered]))
        XCTAssertEqual(visible.focusedItemId, ids[0])
        XCTAssertEqual(visible.lastSelectedId, ids[0])
        XCTAssertEqual(visible.selectedItemIds, [ids[0], ids[2]])
        XCTAssertFalse(visible.focusesText)
        selection.restore(visible)
        XCTAssertNil(selection.excludingHiddenRows(in: [filtered]))
        let otherMonth = UUID()
        selection.restore(TodoSelectionState(focusing: otherMonth, cursorPosition: 4))
        XCTAssertNil(selection.excludingHiddenRows(in: [filtered]))
        selection.restore(TodoSelectionState(focusing: ids[1], cursorPosition: 1))
        let cleared = try XCTUnwrap(selection.excludingHiddenRows(in: [filtered]))
        XCTAssertTrue(cleared.selectedItemIds.isEmpty)
        XCTAssertNil(cleared.focusedItemId)
        XCTAssertNil(cleared.lastSelectedId)
    }

    private func snapshot(_ rows: [(Int, Bool)]) -> TodoEditorSectionSnapshot {
        let items = rows.enumerated().map { index, row in
            TodoItem(title: String(index), isCompleted: row.1, indentLevel: row.0)
        }
        return TodoEditorSectionSnapshot(section: DaySection(), items: items, selectionManager: SelectionManager())
    }
}
