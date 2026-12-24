import Foundation

enum TodoIndentRule {
    static func transitions(in items: [TodoItemSnapshot], for itemId: UUID, requestedDelta: Int, hidingCompleted: Bool)
        -> [TodoItemTransition]
    {
        guard let start = items.firstIndex(where: { $0.id == itemId }) else { return [] }
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(items.map(\.indentLevel), baseIndentLevel: 0)
        let range = TodoHierarchyBlockEngine.blockRange(startingAt: start, indentLevels: levels)
        let before = items[range]
        let original = before.map(\.indentLevel)
        let delta =
            requestedDelta > 0
            ? min(requestedDelta, TodoItem.maxIndentLevel - (original.max() ?? 0)) : max(requestedDelta, -(original.min() ?? 0))
        guard delta != 0 else { return [] }

        var after = before.map { $0.replacing(indentLevel: $0.indentLevel + delta) }
        var adjustments: [TodoItemTransition] = []
        var target = start
        if hidingCompleted {
            let hidden = TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: levels) { items[$0].isCompleted }
            guard !hidden.contains(start) else { return [] }
            if delta < 0 {
                var end = range.upperBound
                let newLevel = after[0].indentLevel
                var wouldAdoptHiddenSibling = false
                while end < items.count, levels[end] > newLevel {
                    if levels[end] == levels[start], hidden.contains(end) { wouldAdoptHiddenSibling = true }
                    end += 1
                }
                if wouldAdoptHiddenSibling { target = end }
            } else {
                let previous = (0..<start).last { !hidden.contains($0) }
                let gap = (previous.map { $0 + 1 } ?? 0)..<start
                target = gap.first { levels[$0] <= levels[start] } ?? start
                if target < start {
                    guard let previous, let parent = (0...previous).last(where: { levels[$0] <= levels[start] }),
                        levels[parent] == levels[start], !hidden.contains(parent)
                    else { return [] }
                }
            }

            if target != start {
                var remaining = items
                remaining.removeSubrange(range)
                let index = target < start ? target : target - range.count
                let order = TodoInsertionOrder(count: after.count, at: index, in: remaining, by: \.sortOrder)
                for i in after.indices { after[i] = after[i].replacing(sortOrder: order.inserted[i]) }
                if let keys = order.reindexed {
                    adjustments = zip(remaining, keys).compactMap { row, key in
                        row.sortOrder == key ? nil : .init(before: row, after: row.replacing(sortOrder: key))
                    }
                }
            }
        }

        if after.count > 1 {
            let proposed = TodoHierarchyBlockEngine.normalizedIndentLevels(
                after.map(\.indentLevel), baseIndentLevel: target == 0 ? 0 : levels[target - 1] + 1)
            let expected = levels[range].map { proposed[0] + ($0 - levels[start]) }
            if proposed != expected {
                guard delta < 0 else { return [] }
                for index in after.indices { after[index] = after[index].replacing(indentLevel: expected[index]) }
            }
        }
        return zip(before, after).map { TodoItemTransition(before: $0.0, after: $0.1) } + adjustments
    }
}
