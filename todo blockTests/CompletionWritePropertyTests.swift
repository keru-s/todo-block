import XCTest
import SwiftData
@testable import todo_block

@MainActor
final class CompletionWritePropertyTests: XCTestCase {
    func testInsertionPreservesStrictOrderOrRenumbersTheWholeList() {
        let domain: [Double] = [-.greatestFiniteMagnitude, -1, -.leastNonzeroMagnitude, 0,
                                .leastNonzeroMagnitude, 1, Double(1).nextUp, .greatestFiniteMagnitude]
        for mask in 0..<(1 << domain.count) {
            let keys = domain.indices.filter { mask & (1 << $0) != 0 }.map { domain[$0] }
            for index in 0...keys.count {
                for count in [1, 2, 3, 8] {
                    let order = TodoInsertionOrder(count: count, at: index, in: keys, by: \.self)
                    var result = order.reindexed ?? keys
                    result.insert(contentsOf: order.inserted, at: index)
                    XCTAssertEqual(result.count, keys.count + count)
                    XCTAssertTrue(result.allSatisfy(\.isFinite))
                    XCTAssertTrue(zip(result, result.dropFirst()).allSatisfy(<))
                    if order.reindexed != nil {
                        XCTAssertEqual(result, (1...result.count).map { Double($0) * 1000 })
                    }
                }
            }
        }
    }

    private let date = Date(timeIntervalSince1970: 1_780_000_000)
    private func check(_ keys: [Double], levels: [Int], completed: Set<Int>, selected: Int,
                       expected: [Int], changed: Set<Int>?) -> Bool {
        let rows = keys.indices.map { i in
            TodoItemSnapshot(title: String(i), isCompleted: completed.contains(i), indentLevel: levels[i],
                             sortOrder: keys[i], containerKindRaw: TodoContainerKind.scheduled.rawValue, dayDate: date)
        }
        let changes = TodoCompletionRule.transitions(in: rows, for: [rows[selected].id], isCompleted: true)
        var result = rows
        var seen = Set<Int>()
        for change in changes {
            guard let before = change.before, let after = change.after, let i = rows.firstIndex(where: { $0.id == before.id }),
                  before.matchesUserState(of: rows[i]), after.id == before.id, seen.insert(i).inserted else { return false }
            result[i] = after
        }
        let order = result.indices.sorted { result[$0].sortOrder < result[$1].sortOrder }
        let sorted = order.map { result[$0].sortOrder }
        var end = selected + 1
        while end < levels.count && levels[end] > levels[selected] { end += 1 }
        let finished = completed.union(selected..<end)
        return (changed == nil || seen == changed) && order == expected && sorted.allSatisfy(\.isFinite)
            && zip(sorted, sorted.dropFirst()).allSatisfy(<)
            && result.indices.allSatisfy { result[$0].matchesUserState(of: rows[$0].replacing(isCompleted: finished.contains($0), sortOrder: result[$0].sortOrder)) }
    }

    func testOnlySelectedLeafIsWrittenAtEveryPosition() {
        for n in 2...128 {
            let keys = (0..<n).map { Double($0) * 1000 }
            for i in 0..<n {
                guard check(keys, levels: Array(repeating: 0, count: n), completed: [], selected: i,
                            expected: keys.indices.filter { $0 != i } + [i], changed: [i]) else {
                    return XCTFail("n=\(n), i=\(i)")
                }
            }
        }
    }

    func testCompletingALeafStablyPartitionsEveryExistingCompletionMask() {
        for count in 1...8 {
            let keys = (0..<count).map(Double.init)
            for mask in 0..<(1 << count) {
                let done = Set(keys.indices.filter { mask & (1 << $0) != 0 })
                for selected in keys.indices where !done.contains(selected) {
                    let next = done.union([selected])
                    let expected = keys.indices.filter { !next.contains($0) } + keys.indices.filter(next.contains)
                    guard check(keys, levels: Array(repeating: 0, count: count), completed: done,
                                selected: selected, expected: expected, changed: nil) else {
                        return XCTFail("count=\(count), completed=\(done.sorted()), selected=\(selected)")
                    }
                }
            }
        }
    }

    func testOnlyFinishingLastOpenChildCanReorderRootGroups() {
        let levels = [0, 1, 1, 0, 1, 0]
        let keys = levels.indices.map(Double.init)
        for mask in 0..<(1 << levels.count) {
            let done = Set(levels.indices.filter { mask & (1 << $0) != 0 })
            for selected in [1, 2] where !done.contains(selected) {
                let next = done.union([selected])
                let first = selected == 1 && !next.contains(2) ? [0, 2, 1] : [0, 1, 2]
                let roots = [first, [3, 4], [5]]
                let groups = first.allSatisfy(next.contains)
                    ? roots.filter { !$0.allSatisfy(next.contains) } + roots.filter { $0.allSatisfy(next.contains) }
                    : roots
                guard check(keys, levels: levels, completed: done, selected: selected,
                            expected: groups.flatMap({ $0 }), changed: nil) else {
                    return XCTFail("completed=\(done.sorted()), selected=\(selected)")
                }
            }
        }
    }

    func testMovedBranchDoesNotRewriteSiblingsOrCompletedTail() {
        let keys = (1...7).map { Double($0) * 1000 }
        XCTAssertTrue(check(keys, levels: [0,1,2,1,1,1,0], completed: [5], selected: 1,
                            expected: [0,3,4,1,2,5,6], changed: [1,2]))
        XCTAssertTrue(check(keys, levels: [0,1,2,0,1,0,1], completed: [5,6], selected: 0,
                            expected: [3,4,0,1,2,5,6], changed: [0,1,2]))
    }

    func testDenseAndTiedKeysRemainFiniteAndStrict() {
        for keys in [[0.0, 1, 1.nextUp], [2,2,2], [0,Double.greatestFiniteMagnitude.nextDown,Double.greatestFiniteMagnitude]] {
            XCTAssertTrue(check(keys, levels: [0,0,0], completed: [2], selected: 0, expected: [1,0,2], changed: nil))
        }
    }

    func testOrderAndKeysSurviveUndoAndRedoAtEveryPosition() throws {
        let container = try TestStore.memory()
        let context = container.mainContext
        context.autosaveEnabled = false
        let store = TodoStore.shared
        defer { store.reset() }
        context.insert(DaySection(date: date, title: "day"))
        let rows = (0..<12).map { TodoItem(title: String($0), sortOrder: Double($0), dayDate: date) }
        rows.forEach { context.insert($0) }
        try context.save()
        store.initialize(with: context)
        let ids = rows.map(\.id)
        for i in rows.indices {
            store.toggleComplete(rows[i])
            let actual = store.items(for: date)
            XCTAssertEqual(actual.map(\.id), ids.filter { $0 != ids[i] } + [ids[i]])
            XCTAssertEqual(actual.filter(\.isCompleted).map(\.id), [ids[i]])
            let keys = actual.map(\.sortOrder)
            XCTAssertTrue(store.undo())
            XCTAssertEqual(store.items(for: date).map(\.id), ids)
            XCTAssertEqual(store.items(for: date).map(\.sortOrder), rows.indices.map(Double.init))
            XCTAssertFalse(store.items(for: date).contains(where: \.isCompleted))
            XCTAssertTrue(store.redo())
            XCTAssertEqual(store.items(for: date).map(\.sortOrder), keys)
            XCTAssertEqual(store.items(for: date).map(\.id), actual.map(\.id))
            XCTAssertTrue(store.undo())
        }
    }

}
