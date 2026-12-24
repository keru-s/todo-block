//
//  TodoEditorDropResolverTests.swift
//  todo blockTests
//

import AppKit
import CoreGraphics
import XCTest
@testable import todo_block

@MainActor
final class TodoEditorDropResolverTests: XCTestCase {
    func testHorizontalLocationResolvesIndentFromListContentOrigin() {
        let baseX: CGFloat = 120

        let rootDrop = TodoEditorDropResolver.resolvedDrop(
            destination: .longTerm(isUrgent: false),
            index: 1,
            x: baseX + 10,
            baseX: baseX
        )
        let childDrop = TodoEditorDropResolver.resolvedDrop(
            destination: .longTerm(isUrgent: false),
            index: 1,
            x: baseX + TodoDesignTokens.indentWidth + 4,
            baseX: baseX
        )

        XCTAssertEqual(rootDrop.requestedIndentLevel, 0)
        XCTAssertEqual(childDrop.requestedIndentLevel, 1)
    }

    @MainActor
    func testDropRuleClampsTheRequestedDepthToThePreviousRowOrRoot() throws {
        let source = TodoItem(title: "S")
        let target = [TodoItem(title: "A"), TodoItem(title: "B", indentLevel: 1)]
        let layout = try XCTUnwrap(TodoGroupDropLayout(
            draggedItemId: source.id, selectedItemIds: [], source: [TodoItemSnapshot(from: source)],
            destination: target.map(TodoItemSnapshot.init), hidingCompleted: false
        ))
        for (index, expected) in [(0, 0), (1, 1), (2, 2)] {
            let drop = TodoEditorDropResolver.resolvedDrop(
                destination: .longTerm(isUrgent: false), index: index, x: 400, baseX: 0
            )
            XCTAssertGreaterThan(drop.requestedIndentLevel, expected)
            XCTAssertEqual(layout.position(before: drop.index, indentLevel: drop.requestedIndentLevel)?.indentLevels, [expected])
        }
    }

    @MainActor
    func testNoncontiguousSelectionKeepsTheFirstAndLastSiblingsTogetherAtMaximumDepth() throws {
        let rows = [0, 0, 1, 2, 0].map { TodoItem(title: "来源", indentLevel: $0) }
        let target = [0, 1, 2, 3].map { TodoItem(title: "目标", indentLevel: $0) }
        let layout = try XCTUnwrap(TodoGroupDropLayout(
            draggedItemId: rows[0].id, selectedItemIds: [rows[0].id, rows[2].id, rows[4].id],
            source: rows.map(TodoItemSnapshot.init), destination: target.map(TodoItemSnapshot.init), hidingCompleted: false
        ))
        XCTAssertEqual(layout.sourceIndices, [0, 2, 3, 4])
        XCTAssertEqual(layout.position(before: 4, indentLevel: 4)?.indentLevels, [3, 3, 4, 3])
    }

    @MainActor
    func testChildHandleStopsOneLevelPastTheVisiblePredecessor() throws {
        let source = [0, 1].map { TodoItem(title: "来源", indentLevel: $0) }
        for previousIndent in [1, 2] {
            let target = [0, previousIndent].map { TodoItem(title: "目标", indentLevel: $0) }
            let layout = try XCTUnwrap(TodoGroupDropLayout(
                draggedItemId: source[1].id, selectedItemIds: Set(source.map(\.id)),
                source: source.map(TodoItemSnapshot.init), destination: target.map(TodoItemSnapshot.init),
                hidingCompleted: false
            ))
            for requested in 3...4 {
                let position = try XCTUnwrap(layout.position(before: 2, indentLevel: requested))
                XCTAssertEqual(position.indentLevels, [previousIndent, previousIndent + 1])
            }
        }
    }

    @MainActor
    func testDraggingByAChildAtTheDepthLimitKeepsOtherRootsIndependent() throws {
        let source = [0, 1, 2, 3, 4, 0].map { TodoItem(title: "来源", indentLevel: $0) }
        let target = [0, 1, 2].map { TodoItem(title: "目标", indentLevel: $0) }
        let layout = try XCTUnwrap(TodoGroupDropLayout(
            draggedItemId: source[2].id, selectedItemIds: [source[1].id, source[2].id, source[5].id],
            source: source.map(TodoItemSnapshot.init), destination: target.map(TodoItemSnapshot.init),
            hidingCompleted: false
        ))
        for requested in 2...4 {
            let position = try XCTUnwrap(layout.position(before: 3, indentLevel: requested))
            XCTAssertEqual(position.indentLevels, [1, 2, 3, 4, 0])
        }
    }

    @MainActor
    func testMixedDepthDropDistinguishesAHiddenObstacleFromAVisibleBoundary() throws {
        let source = [0, 1, 2, 0].map { TodoItem(title: "来源", indentLevel: $0) }
        let target = [
            TodoItem(title: "A"), TodoItem(title: "Y", indentLevel: 1),
            TodoItem(title: "H", isCompleted: true, indentLevel: 1)
        ]
        for filtered in [false, true] {
            let layout = try XCTUnwrap(TodoGroupDropLayout(
                draggedItemId: source[2].id, selectedItemIds: [source[2].id, source[3].id],
                source: source.map(TodoItemSnapshot.init), destination: target.map(TodoItemSnapshot.init),
                hidingCompleted: filtered
            ))
            // 指针都在 Y 下方。放在 H 前会让浅层项接管 H，放在 H 后则会让深层项成为 H 的子项。
            switch layout.decision(before: filtered ? 3 : 2, indentLevel: 2) {
            case .blockedByHiddenChild: XCTAssertTrue(filtered)
            case .unavailable: XCTAssertFalse(filtered)
            case .place: XCTFail("不能改变未移动分支的归属")
            }
            let allowed = try XCTUnwrap(layout.position(before: 3, indentLevel: 1))
            XCTAssertEqual(allowed.index, 3)
            XCTAssertEqual(allowed.indentLevels, [1, 0])
        }
    }

    @MainActor
    func testHiddenChildCannotBlockADeeperBranchInTheSameDrag() throws {
        let source = [0, 1, 0, 1, 2, 3, 4].map { TodoItem(title: "来源", indentLevel: $0) }
        let target = [TodoItem(title: "X"), TodoItem(title: "H", isCompleted: true, indentLevel: 1)]
        let layout = try XCTUnwrap(TodoGroupDropLayout(
            draggedItemId: source[1].id, selectedItemIds: [source[1].id, source[2].id],
            source: source.map(TodoItemSnapshot.init), destination: target.map(TodoItemSnapshot.init),
            hidingCompleted: true
        ))
        for requested in 1...4 {
            let position = try XCTUnwrap(layout.position(before: 2, indentLevel: requested))
            XCTAssertEqual(position.index, 2)
            XCTAssertEqual(position.indentLevels, [1, 0, 1, 2, 3, 4])
        }
    }

    @MainActor
    func testUnregisteredSidebarTargetNoLongerMatchesOldFrame() {
        let session = TodoEditorDragSession.shared
        let destination = SidebarDestination.month(year: 2026, month: 6)
        let point = CGPoint(x: 40, y: 40)
        var invalidatedDestination: SidebarDestination?

        session.clearSidebarTargets()
        let observerId = session.addObserver(
            onSidebarTargetInvalidated: { destination in
                invalidatedDestination = destination
            },
            onExternalAction: {}
        )
        defer { session.removeObserver(observerId) }
        session.registerSidebarTarget(destination, frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        session.begin(itemId: UUID(), screenLocation: point)

        XCTAssertEqual(session.hoveredSidebarDestination, destination)

        session.unregisterSidebarTarget(destination)
        session.update(screenLocation: point)

        XCTAssertNil(session.hoveredSidebarDestination)
        XCTAssertEqual(invalidatedDestination, destination)
        session.end()
        session.clearSidebarTargets()
    }

    @MainActor
    func testMonthCellsShareAViewportButOnlyTheVisibleCellAcceptsADrop() throws {
        let session = TodoEditorDragSession.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 210, height: 176),
            styleMask: [], backing: .buffered, defer: false
        )
        let scroll = NSScrollView(frame: window.contentLayoutRect)
        window.contentView = scroll
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 210, height: 352))
        scroll.documentView = document
        var cells: [SidebarDropFrameView] = []
        for year in 2025...2026 {
            for month in 1...12 {
                let x = ((month - 1) % 3) * 70
                let y = (year - 2025) * 176 + ((month - 1) / 3) * 44
                let cell = SidebarDropFrameView(frame: NSRect(x: x, y: y, width: 66, height: 40))
                cell.clipsToBounds = false
                cell.destination = .month(year: year, month: month)
                cell.dragSession = session
                document.addSubview(cell)
                cells.append(cell)
            }
        }
        defer {
            session.end()
            cells.forEach { $0.removeFromSuperview() }
        }
        session.begin(itemId: UUID(), screenLocation: .zero)
        for year in [2025, 2026, 2025] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: (year - 2025) * 176))
            for month in 1...12 {
                let x = ((month - 1) % 3) * 70
                let y = ((month - 1) / 3) * 44
                let center = NSPoint(x: x + 33, y: y + 20)
                session.update(screenLocation: window.convertPoint(toScreen: center))
                XCTAssertEqual(session.hoveredSidebarDestination, .month(year: year, month: month))
                session.update(screenLocation: window.convertPoint(toScreen: NSPoint(x: x + 68, y: y + 20)))
                XCTAssertNil(session.hoveredSidebarDestination)
            }
        }
    }

    @MainActor
    func testReplacingMonthRowDoesNotInvalidateTheNewDropTarget() throws {
        let session = TodoEditorDragSession.shared
        let destination = SidebarDestination.month(year: 2026, month: 11)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 200),
            styleMask: [], backing: .buffered, defer: false
        )
        let container = try XCTUnwrap(window.contentView)
        func attach(at origin: CGFloat) -> SidebarDropFrameView {
            let row = SidebarDropFrameView(frame: NSRect(x: 0, y: origin, width: 200, height: 44))
            row.destination = destination
            row.dragSession = session
            container.addSubview(row)
            return row
        }

        let oldRow = attach(at: 20)
        let replacement = attach(at: 90)
        defer {
            session.end()
            replacement.removeFromSuperview()
        }
        let point = window.convertPoint(toScreen: NSPoint(x: 12, y: 110))
        session.begin(itemId: UUID(), screenLocation: point)
        XCTAssertEqual(session.hoveredSidebarDestination, destination)
        oldRow.setFrameOrigin(NSPoint(x: 0, y: 10))
        session.update(screenLocation: point)
        XCTAssertEqual(session.hoveredSidebarDestination, destination)
        oldRow.removeFromSuperview()
        XCTAssertEqual(session.hoveredSidebarDestination, destination)
        session.update(screenLocation: point)
        XCTAssertEqual(session.hoveredSidebarDestination, destination)
        replacement.removeFromSuperview()
        XCTAssertNil(session.hoveredSidebarDestination)
    }

    @MainActor
    func testSidebarTargetFollowsItsVisibleRowAfterScrollAndRelayout() {
        let session = TodoEditorDragSession.shared
        let destination = SidebarDestination.month(year: 2026, month: 5)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 180),
            styleMask: [], backing: .buffered, defer: false
        )
        let scroll = NSScrollView(frame: window.contentLayoutRect)
        window.contentView = scroll
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 500))
        scroll.documentView = document
        let row = NSTableRowView(frame: NSRect(x: 0, y: 100, width: 200, height: 36))
        document.addSubview(row)
        let target = SidebarDropFrameView(frame: row.bounds)
        target.dragSession = session
        target.destination = destination
        row.addSubview(target)
        scroll.contentView.scroll(to: .zero)
        defer {
            session.end()
            target.removeFromSuperview()
        }

        func center() -> NSPoint {
            let middle = NSPoint(x: target.bounds.midX, y: target.bounds.midY)
            return window.convertPoint(toScreen: target.convert(middle, to: nil))
        }
        let original = center()
        session.begin(itemId: UUID(), screenLocation: original)
        XCTAssertEqual(session.hoveredSidebarDestination, destination)

        scroll.contentView.scroll(to: NSPoint(x: 0, y: 60))
        session.update(screenLocation: original)
        XCTAssertNil(session.hoveredSidebarDestination)
        let scrolled = center()
        session.update(screenLocation: scrolled)
        XCTAssertEqual(session.hoveredSidebarDestination, destination)

        row.setFrameOrigin(NSPoint(x: 0, y: 144))
        session.update(screenLocation: scrolled)
        XCTAssertNil(session.hoveredSidebarDestination)
        session.update(screenLocation: center())
        XCTAssertEqual(session.hoveredSidebarDestination, destination)
    }

    @MainActor
    func testExternalActionNotifiesTheCurrentEditor() {
        let session = TodoEditorDragSession.shared
        var notificationCount = 0
        let observerId = session.addObserver(
            onSidebarTargetInvalidated: { _ in },
            onExternalAction: { notificationCount += 1 }
        )
        defer { session.removeObserver(observerId) }

        session.notifyExternalAction()

        XCTAssertEqual(notificationCount, 1)
    }
}
