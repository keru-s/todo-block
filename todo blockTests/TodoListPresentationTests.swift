import AppKit
import Observation
import SwiftData
import XCTest
@testable import todo_block

@MainActor
final class TodoListPresentationTests: XCTestCase {
    func testDisplayDefaultsAndDecorationStayIndependentOfContent() {
        XCTAssertNil(TodoAppearance.system.appearance)
        XCTAssertTrue(TodoAppearance.defaultShowsCompleted)
        XCTAssertTrue(SidebarWaterlight.defaultVisible)
        XCTAssertEqual(Set([TodoAppearance.preferenceKey, TodoAppearance.completedKey,
                            SidebarWaterlight.preferenceKey]).count, 3)
        for height in -1...300 {
            let available = CGFloat(height)
            XCTAssertNil(SidebarWaterlight.height(available: available, enabled: false))
            let shown = SidebarWaterlight.height(available: available, enabled: true)
            XCTAssertEqual(shown, height < 44 ? nil : min(148, available))
        }
    }

    func testProjectionTracksSelectionModelEditsHistoryAndScopeChanges() throws {
        let container = try TestStore.memory()
        let store = TodoStore.shared
        defer { store.reset() }
        store.initialize(with: container.mainContext)
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_780_000_000))
        let scope = TodoClipboardScope.scheduledMonth(
            year: Calendar.current.component(.year, from: day), month: Calendar.current.component(.month, from: day)
        )
        let selection = SelectionManager()
        let projection = TodoEditorProjection()
        let editor = TodoListActionModule(store: store, selectionManager: selection).editorEntry
        func verify(file: StaticString = #filePath, line: UInt = #line) {
            let current = projection.sections(scope, selection: selection)
            let expected = store.daySection(on: day).map {
                [TodoEditorSectionSnapshot(section: $0, items: store.items(for: day), selectionManager: selection)]
            } ?? []
            XCTAssertEqual(current, expected, file: file, line: line)
        }
        verify()
        for n in 1...10 {
            let row = store.createItem(title: "a", dayDate: day)
            verify()
            editor.selectItem(row.id, shiftPressed: n.isMultiple(of: 2), cursorPosition: 1)
            verify()
            let changed = XCTestExpectation(description: "A cached projection invalidates its observer")
            _ = withObservationTracking {
                projection.sections(scope, selection: selection)
            } onChange: { changed.fulfill() }
            editor.titleChanged(row.id, .init(
                beforeText: "a", afterText: "abc", beforeSelection: .init(location: 1, length: 0),
                afterSelection: .init(location: 3, length: 0), kind: .insertion
            ))
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 0.1), .completed)
            verify()
            store.toggleComplete(row)
            verify()
            XCTAssertTrue(store.undo())
            verify()
            XCTAssertTrue(store.redo())
            verify()
            store.deleteItem(row)
            verify()
            XCTAssertTrue(store.undo())
            verify()
            XCTAssertEqual(projection.sections(.longTerm, selection: selection).map(\.items), [[], []])
            XCTAssertEqual(projection.sections(.day(day), selection: selection).first?.items.count, n)
            verify()
        }
        store.initialize(with: container.mainContext)
        verify()
    }

    func testEditorPaletteTracksAppearanceAndSystemContrast() throws {
        let colors = [TodoDesignTokens.paper, TodoDesignTokens.sidebar, TodoDesignTokens.selection,
                      TodoDesignTokens.accent, TodoDesignTokens.ink]
        let samples: [(NSAppearance.Name, [Int])] = [
            (.aqua, [0xFFFFFF, 0xF0FAFF, 0xCCEFFF, 0x006EAC, 0x152E40]),
            (.darkAqua, [0x16202E, 0x192B3D, 0x1C4769, 0x63D0FC, 0xECF5FF])
        ]
        for (name, expected) in samples {
            try XCTUnwrap(NSAppearance(named: name)).performAsCurrentDrawingAppearance {
                for (color, rgb) in zip(colors, expected) {
                    guard let resolved = color.usingColorSpace(.sRGB) else { return XCTFail("sRGB") }
                    for (channel, shift) in zip([resolved.redComponent, resolved.greenComponent, resolved.blueComponent], [16, 8, 0]) {
                        XCTAssertEqual(Int((channel * 255).rounded()), rgb >> shift & 255)
                    }
                }
            }
        }
        // AppKit 按当前系统设置解析高对比度名称。直接验证颜色选择，不改用户设置。
        for name: NSAppearance.Name in [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
            for override: NSColor? in [nil, .labelColor, .separatorColor] {
                let color = TodoDesignTokens.resolve(name, day: .white, night: .black, contrast: override)
                XCTAssertEqual(color, override ?? (name == .accessibilityHighContrastAqua ? .white : .black))
            }
        }
    }

    func testPreviewUsesOneInMemoryContextAndFixturePathsCannotEscape() throws {
        let preview = TodoPreviewSupport.sharedContainer
        XCTAssertTrue(preview === TodoPreviewSupport.sharedContainer)
        XCTAssertTrue(preview.configurations.allSatisfy(\.isStoredInMemoryOnly))
        XCTAssertTrue(try TestStore.memory().configurations.allSatisfy(\.isStoredInMemoryOnly))
        XCTAssertThrowsError(try TestStore.reopen(in: URL.temporaryDirectory.deletingLastPathComponent()))
    }

    func testTodayAndSidebarMatchEveryMonthBoundaryWithoutCreatingTasks() throws {
        let calendar = Calendar.current
        let center = NotificationCenter()
        let workspace = NotificationCenter()
        let container = try TestStore.memory()
        let store = TodoStore.shared
        store.initialize(with: container.mainContext)
        defer { store.reset() }
        for year in [2023, 2024, 2025, 2026] {
            for month in 1...12 {
                let start = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: 1)))
                var now = start.addingTimeInterval(-1)
                let clock = MainWindowDay(now: { now }, notifications: center, workspaceNotifications: workspace)
                let target = SidebarDestination.month(year: year, month: month)
                XCTAssertNotEqual(clock.month, target)
                now = start
                if month.isMultiple(of: 2) {
                    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
                    let deadline = Date.now.addingTimeInterval(1)
                    while clock.date != start && Date.now < deadline {
                        RunLoop.main.run(until: Date.now.addingTimeInterval(0.005))
                    }
                    XCTAssertEqual(clock.date, start)
                }
                XCTAssertEqual(clock.refresh(), target)
                let section = store.getOrCreateSection(for: clock.date)
                XCTAssertTrue(section === store.getOrCreateSection(for: start.addingTimeInterval(60)))
                XCTAssertEqual(SidebarMonths(sections: store.validDaySections, currentMonth: clock.month).destinations.first,
                               target)
                XCTAssertTrue(store.items(for: start).isEmpty)
                XCTAssertFalse(store.canUndo)
            }
        }
    }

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

    func testMonthArrowsKeepWorkingAfterSelectedMonthLosesItsLastSection() throws {
        let previous = SidebarDestination.month(year: 2025, month: 12)
        let next = SidebarDestination.month(year: 2026, month: 2)
        let days = try [12, 1].map { month in
            DaySection(date: try XCTUnwrap(Calendar.current.date(from: DateComponents(
                year: month == 12 ? 2025 : 2026, month: month, day: 1))))
        }
        for sections in [days, Array(days.prefix(1))] {
            let index = SidebarMonths(sections: sections, currentMonth: next)
            let neighbors = index.neighbors(year: 2026, month: 1)
            XCTAssertEqual(neighbors.previous, previous)
            XCTAssertEqual(neighbors.next, next)
            XCTAssertNil(index.neighbors(year: 2025, month: 12).previous)
            XCTAssertNil(index.neighbors(year: 2026, month: 2).next)
        }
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

    func testFilterAndDropUseEffectiveHierarchyWithoutRewritingSkippedLevels() throws {
        let section = snapshot([(0, false), (2, true), (2, false), (0, true)])
        let filtered = section.hidingCompleted()
        XCTAssertEqual(filtered.items.map(\.title), ["0", "1", "2"])
        XCTAssertEqual(filtered.allItems.map(\.indentLevel), [0, 2, 2, 0])
        XCTAssertEqual(filtered.hidingCompleted(), filtered)

        let (gap, layout) = try filteredDropTarget([(0, false), (2, true), (0, false)])
        // 指针超出可达缩进时，隐藏的同级项仍排在新项前面。
        for request in 1...4 {
            let position = try XCTUnwrap(layout.position(before: gap.sourceIndex(forVisibleIndex: 1), indentLevel: request))
            XCTAssertEqual(position.index, 2)
            XCTAssertEqual(position.indentLevels, [1])
        }
    }

    func testFilteredInsertionKeepsTheVisibleParentAcrossAHiddenBranch() throws {
        let rows = [(0, false), (1, true), (0, true), (1, true), (0, false), (0, true)]
        let (filtered, layout) = try filteredDropTarget(rows)
        XCTAssertEqual(filtered.items.map(\.title), ["0", "4"])
        for (index, level, expected) in [(0, 0, 0), (1, 0, 4), (1, 1, 2), (2, 1, 5), (2, 0, 6)] {
            let before = filtered.sourceIndex(forVisibleIndex: index)
            XCTAssertEqual(layout.position(before: before, indentLevel: level)?.index, expected)
        }
        let section = snapshot(rows)
        for index in 0...section.items.count {
            XCTAssertEqual(section.sourceIndex(forVisibleIndex: index), index)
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

    private func filteredDropTarget(_ rows: [(Int, Bool)]) throws -> (TodoEditorSectionSnapshot, TodoGroupDropLayout) {
        let target = items(rows)
        let source = TodoItem(title: "移入")
        let layout = try XCTUnwrap(TodoGroupDropLayout(
            draggedItemId: source.id, selectedItemIds: [], source: [TodoItemSnapshot(from: source)],
            destination: target.map(TodoItemSnapshot.init), hidingCompleted: true
        ))
        let section = TodoEditorSectionSnapshot(section: DaySection(), items: target, selectionManager: SelectionManager())
        return (section.hidingCompleted(), layout)
    }

    private func items(_ rows: [(Int, Bool)]) -> [TodoItem] {
        rows.enumerated().map { index, row in
            TodoItem(title: String(index), isCompleted: row.1, indentLevel: row.0)
        }
    }

    private func snapshot(_ rows: [(Int, Bool)]) -> TodoEditorSectionSnapshot {
        TodoEditorSectionSnapshot(section: DaySection(), items: items(rows), selectionManager: SelectionManager())
    }
}
