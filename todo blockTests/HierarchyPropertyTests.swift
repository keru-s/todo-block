import XCTest
@testable import todo_block

@MainActor
final class HierarchyPropertyTests: XCTestCase {
    // 独立参考模型。读一行时弹出没有归属的祖先，再把该行压入路径。
    private func paths(_ levels: [Int]) -> [[Int]] {
        var path: [Int] = []
        return levels.enumerated().map { index, depth in
            path = Array(path.prefix(depth))
            path.append(index)
            return path
        }
    }

    private func outlines(_ count: Int, check: ([Int], [[Int]], Set<Int>) -> Bool) {
        let choices = 2 * (TodoItem.maxIndentLevel + 1)
        var total = 1
        for n in 1...count {
            total *= choices
            for code in 0..<total {
                var digits = code
                var marked = Set<Int>()
                let raw = (0..<n).map { i in
                    let digit = digits % choices
                    digits /= choices
                    if !digit.isMultiple(of: 2) { marked.insert(i) }
                    return digit / 2
                }
                if !check(raw, paths(raw), marked) {
                    XCTFail("levels=\(raw) marked=\(marked.sorted())")
                    return
                }
            }
        }
    }

    // 基例与归纳步使用生产转移函数，涵盖每一个可能的前缀/后缀摘要。
    func testDepthAndVisibilityInductionStepsForAllStates() {
        let maxDepth = TodoItem.maxIndentLevel
        for base in 0...maxDepth {
            for previous in -1...maxDepth {
                for raw in 0...maxDepth {
                    let prior = previous < 0 ? nil : previous
                    let depth = TodoHierarchyBlockEngine.normalizedDepth(raw, previous: prior, base: base)
                    let bound = previous < 0 ? base : previous + 1
                    XCTAssertTrue((0...maxDepth).contains(depth))
                    XCTAssertTrue(depth <= bound && depth <= raw)
                    XCTAssertTrue(depth == bound || depth == raw)
                    XCTAssertEqual(TodoHierarchyBlockEngine.normalizedDepth(depth, previous: prior, base: base), depth)
                }
            }
        }
        // nil 表示后缀全完成。否则摘要是后缀开头至首个未完成项（含）的最小深度。
        let suffixes: [Int?] = [nil] + (0...maxDepth).map(Optional.some)
        for minimum in suffixes {
            for level in 0...maxDepth {
                for completed in [false, true] {
                    let step = TodoHierarchyBlockEngine.visibilityStep(
                        level: level, completed: completed, suffix: minimum ?? -1
                    )
                    let hasOpenDescendant = minimum.map { $0 > level } ?? false
                    let extended = completed ? minimum.map { min(level, $0) } : level
                    XCTAssertEqual(step.hidden, completed && !hasOpenDescendant)
                    XCTAssertEqual(step.state, extended ?? -1)
                }
            }
        }
    }

    func testVisibilityAndSelectionAreWholeSubtrees() {
        let ids = (0..<5).map { _ in UUID() }
        outlines(5) { raw, ancestry, marked in
            let rows = Array(zip(ids, raw))
            let result = TodoHierarchyBlockEngine.selectedBlocks(rootedAt: Set(marked.map { ids[$0] }), rows: rows)
            let hidden = TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: result.levels) {
                marked.contains($0)
            }
            let covered = raw.indices.filter { !marked.isDisjoint(with: ancestry[$0]) }
            let visible = Set(raw.indices.filter { !marked.contains($0) }.flatMap { ancestry[$0] })
            return result.levels == ancestry.map { $0.count - 1 }
                && result.blocks.flatMap(\.itemIds) == covered.map { ids[$0] }
                && Array(hidden) == raw.indices.filter { !visible.contains($0) }
        }
    }

    func testFilteredIndentPreservesDescendantsAndCannotAdoptHiddenSiblings() {
        outlines(4) { raw, ancestry, completed in
            let rows = self.rows(raw, completed)
            let visible = Set(raw.indices.filter { !completed.contains($0) }.flatMap { ancestry[$0] })
            for root in raw.indices {
                let group = raw.indices.filter { ancestry[$0].contains(root) }
                for step in [-1, 1] {
                    let changes = TodoIndentRule.transitions(
                        in: rows, for: rows[root].id, requestedDelta: step, hidingCompleted: true
                    )
                    if changes.isEmpty { continue }
                    let after = changes.compactMap(\.after)
                    guard visible.contains(root), after.map(\.id) == group.map({ rows[$0].id }),
                          after.allSatisfy({ (0...4).contains($0.indentLevel) }) else { return false }
                    var next = rows
                    for (index, item) in zip(group, after) { next[index] = item }
                    let order = next.indices.sorted { next[$0].sortOrder < next[$1].sortOrder }
                    let newPaths = self.paths(order.map { next[$0].indentLevel })
                    for (position, old) in order.enumerated() {
                        let path = newPaths[position].map { order[$0] }
                        if group.contains(old) {
                            guard path.suffix(from: path.firstIndex(of: root) ?? path.count)
                                .elementsEqual(ancestry[old].dropFirst(ancestry[root].count - 1)) else { return false }
                            if path.dropLast().contains(where: { !visible.contains($0) && !group.contains($0) }) {
                                return false
                            }
                        } else if !visible.contains(old), ancestry[old].dropLast() == ancestry[root].dropLast(),
                                  path.contains(root) {
                            return false
                        }
                    }
                }
            }
            return true
        }
    }

    func testCompletionChangesOnlySelectedSubtreesAndNeverReparents() {
        outlines(3) { raw, ancestry, completed in
            let rows = self.rows(raw, completed)
            for mask in 1..<(1 << rows.count) {
                let selected = Set(rows.indices.filter { mask & (1 << $0) != 0 })
                for value in [false, true] {
                    let changes = TodoCompletionRule.transitions(
                        in: rows, for: Set(selected.map { rows[$0].id }), isCompleted: value
                    )
                    let result = rows.map { row in changes.first { $0.before?.id == row.id }?.after ?? row }
                        .sorted { $0.sortOrder < $1.sortOrder }
                    let order = result.compactMap { Int($0.title) }
                    let newPaths = self.paths(result.map(\.indentLevel))
                    guard Set(order) == Set(rows.indices) else { return false }
                    for (index, old) in order.enumerated() {
                        let touched = !selected.isDisjoint(with: ancestry[old])
                        guard newPaths[index].map({ order[$0] }) == ancestry[old],
                              result[index].id == rows[old].id,
                              result[index].isCompleted == (touched ? value : completed.contains(old))
                        else { return false }
                    }
                }
            }
            return true
        }
    }

    private func rows(_ raw: [Int], _ completed: Set<Int>) -> [TodoItemSnapshot] {
        raw.indices.map {
            TodoItemSnapshot(title: String($0), isCompleted: completed.contains($0),
                             indentLevel: raw[$0], sortOrder: Double($0),
                             containerKindRaw: "scheduled", dayDate: Date(timeIntervalSince1970: 0))
        }
    }

    func testDropPartitionsAllRowsAndPreservesEachMovedSubtree() {
        outlines(3) { raw, ancestry, marked in
            let rows = self.rows(raw, [])
            for handle in raw.indices {
                let selected = marked.contains(handle) ? marked : [handle]
                let moving = raw.indices.filter { !selected.isDisjoint(with: ancestry[$0]) }
                guard let layout = TodoGroupDropLayout(
                    draggedItemId: rows[handle].id, selectedItemIds: Set(marked.map { rows[$0].id }),
                    source: rows, destination: rows, hidingCompleted: false
                ), layout.sourceIndices == moving,
                    layout.remainingIndices == raw.indices.filter({ !moving.contains($0) }) else { return false }
                for slot in 0...rows.count {
                    for depth in 0...TodoItem.maxIndentLevel {
                        guard let drop = layout.position(before: slot, indentLevel: depth) else { continue }
                        guard (0...layout.remainingIndices.count).contains(drop.index),
                              drop.indentLevels.count == moving.count,
                              drop.indentLevels.allSatisfy({ (0...TodoItem.maxIndentLevel).contains($0) }),
                              (drop.followingIndent ?? 0) <= drop.indentLevels.min() ?? 0 else { return false }
                        var order = layout.remainingIndices
                        var levels = order.map { raw[$0] }
                        if let next = drop.followingIndent { levels[drop.index] = next }
                        order.insert(contentsOf: moving, at: drop.index)
                        levels.insert(contentsOf: drop.indentLevels, at: drop.index)
                        let paths = self.paths(levels)
                        for i in moving.indices {
                            let path = paths[drop.index + i].map { order[$0] }.filter { moving.contains($0) }
                            guard path == ancestry[moving[i]].filter({ moving.contains($0) }) else { return false }
                        }
                    }
                }
            }
            return true
        }
    }

    func testCrossListDropCannotAdoptHiddenChildrenOrExceedHandleLimit() {
        let source = rows([0, 1, 0], [])
        outlines(3) { raw, ancestry, completed in
            let target = self.rows(raw, completed)
            let visible = Set(raw.indices.filter { !completed.contains($0) }.flatMap { ancestry[$0] })
            for handle in source.indices {
                guard let layout = TodoGroupDropLayout(
                    draggedItemId: source[handle].id, selectedItemIds: Set(source.map(\.id)),
                    source: source, destination: target, hidingCompleted: true
                ) else { return false }
                for slot in 0...raw.count {
                    let previous = (0..<slot).last { visible.contains($0) }
                    let limit = previous.map { min(4, raw[$0] + 1) } ?? 0
                    for depth in 0...5 {
                        let decision = layout.decision(before: slot, indentLevel: depth)
                        switch decision {
                        case .blockedByHiddenChild:
                            let start = previous.map { $0 + 1 } ?? 0
                            guard start < slot, (start..<slot).allSatisfy({ !visible.contains($0) }) else { return false }
                        case .unavailable: continue
                        case .place(let drop):
                            let moved = drop.indentLevels
                            guard moved.count == 3, moved[1] == moved[0] + 1, moved[2] <= moved[0],
                                  moved.allSatisfy({ (0...4).contains($0) }),
                                  (drop.followingIndent ?? 0) <= moved[2],
                                  let capped = layout.position(before: slot, indentLevel: min(limit, depth)),
                                  capped.index == drop.index, capped.indentLevels == moved else { return false }
                            var after = raw
                            if let level = drop.followingIndent { after[drop.index] = level }
                            after.insert(contentsOf: moved, at: drop.index)
                            let paths = self.paths(after)
                            let group = drop.index..<(drop.index + 3)
                            for i in after.indices where !group.contains(i) {
                                if paths[i].contains(where: group.contains) { return false }
                            }
                        }
                    }
                }
            }
            return true
        }
    }
}
