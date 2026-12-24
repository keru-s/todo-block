import XCTest
@testable import todo_block

@MainActor
final class TodoIndentRuleTests: XCTestCase {
    func testFourIndentStepsAllowFiveLevelsAndRejectAnotherTab() throws {
        var rows = [0, 1, 2, 3, 3].enumerated().map { index, depth in
            TodoItemSnapshot(from: TodoItem(title: String(index), indentLevel: depth, sortOrder: Double(index + 1)))
        }
        let last = rows[4]
        let changes = TodoIndentRule.transitions(in: rows, for: last.id, requestedDelta: 1, hidingCompleted: false)
        XCTAssertEqual(changes.count, 1)
        rows[4] = try XCTUnwrap(changes.first?.after)
        XCTAssertEqual(rows.map(\.indentLevel), [0, 1, 2, 3, 4])
        XCTAssertTrue(TodoIndentRule.transitions(
            in: rows, for: last.id, requestedDelta: 1, hidingCompleted: true
        ).isEmpty)
        let outdent = TodoIndentRule.transitions(in: rows, for: last.id, requestedDelta: -1, hidingCompleted: false)
        XCTAssertTrue(try XCTUnwrap(outdent.first?.after).matchesUserState(of: last))
    }

    func testFilteredIndentPlansAllDescendantsBetweenTheVisibleParentAndHiddenBranch() {
        let items = [
            TodoItem(title: "A", sortOrder: 1),
            TodoItem(title: "H", isCompleted: true, sortOrder: 4),
            TodoItem(title: "B", sortOrder: 5),
            TodoItem(title: "C", isCompleted: true, indentLevel: 1, sortOrder: 6)
        ]
        let snapshots = items.map(TodoItemSnapshot.init)
        let changes = TodoIndentRule.transitions(
            in: snapshots, for: items[2].id, requestedDelta: 1, hidingCompleted: true
        )
        let moved = changes.compactMap(\.after)
        XCTAssertEqual(moved.map(\.id), [items[2].id, items[3].id])
        XCTAssertEqual(moved.map(\.indentLevel), [1, 2])
        XCTAssertEqual(moved.map(\.sortOrder), [2, 3])
        XCTAssertEqual(moved.map(\.isCompleted), [false, true])
        XCTAssertTrue(zip(snapshots, items).allSatisfy { $0.matchesUserState(of: $1) })
    }

    func testOutdentAtNonzeroIndexPreservesSkippedChildrenBeforeCrossingHiddenTail() {
        // 首次只消除跳级，第二次才越过末尾的隐藏分支。切片从 1 开始。
        let rows = [0, 2, 2, 2, 1, 2].enumerated().map { index, level in
            TodoItemSnapshot(from: TodoItem(
                title: String(index), isCompleted: index >= 4,
                indentLevel: level, sortOrder: Double(index + 1)
            ))
        }
        let first = TodoIndentRule.transitions(
            in: rows, for: rows[1].id, requestedDelta: -1, hidingCompleted: true
        ).compactMap(\.after)
        XCTAssertEqual(first.map(\.id), rows[1...3].map(\.id))
        XCTAssertEqual(first.map(\.indentLevel), [1, 2, 2])
        XCTAssertEqual(first.map(\.sortOrder), [2, 3, 4])

        let second = TodoIndentRule.transitions(
            in: [rows[0]] + first + rows.suffix(2), for: rows[1].id,
            requestedDelta: -1, hidingCompleted: true
        ).compactMap(\.after)
        let result = ([rows[0]] + second + rows.suffix(2)).sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(result.map(\.id), [0, 4, 5, 1, 2, 3].map { rows[$0].id })
        XCTAssertEqual(result.map(\.indentLevel), [0, 1, 2, 0, 1, 1])
    }
}
