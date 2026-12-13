import Foundation

enum TodoIndentRule {
    /// 以当前分组快照决定整组的缩进和顺序，连续按键时无需等待编辑器刷新。
    static func transitions(
        in items: [TodoItemSnapshot],
        for itemId: UUID,
        requestedDelta: Int,
        hidingCompleted: Bool
    ) -> [TodoItemTransition] {
        guard let start = items.firstIndex(where: { $0.id == itemId }) else { return [] }
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(items.map(\.indentLevel), baseIndentLevel: 0)
        let range = TodoHierarchyBlockEngine.blockRange(startingAt: start, indentLevels: levels)
        let before = items[range]
        let original = before.map(\.indentLevel)
        let delta = requestedDelta > 0
            ? min(requestedDelta, TodoItem.maxIndentLevel - (original.max() ?? 0))
            : max(requestedDelta, -(original.min() ?? 0))
        guard delta != 0 else { return [] }

        var after = before.map { $0.replacing(indentLevel: $0.indentLevel + delta) }
        var target = start
        if hidingCompleted {
            let hidden = TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: levels) {
                items[$0].isCompleted
            }
            guard !hidden.contains(start) else { return [] }
            let previous = (0..<start).last { !hidden.contains($0) }
            let gap = (previous.map { $0 + 1 } ?? 0)..<start
            target = gap.first { levels[$0] <= levels[start] } ?? start
            if target < start {
                // 已勾选的同级项若仍有未完成后代，就仍是可见的父项。
                guard let previous,
                      let parent = (0...previous).last(where: { levels[$0] <= levels[start] }),
                      levels[parent] == levels[start], !hidden.contains(parent)
                else { return [] }

                // 在可见父项已有的子项之后、隐藏分支之前插入整组。
                let lower = items[target - 1].sortOrder
                let upper = items[target].sortOrder
                let step = (upper - lower) / Double(after.count + 1)
                var lastOrder = lower
                for index in after.indices {
                    let order = lower + Double(index + 1) * step
                    guard lastOrder < order, order < upper else { return [] }
                    after[index] = after[index].replacing(sortOrder: order)
                    lastOrder = order
                }
            }
        }

        // 父项不能再深入时，逐行加一可能把两个同级子项变成父子。
        if delta > 0, after.count > 1 {
            let proposed = TodoHierarchyBlockEngine.normalizedIndentLevels(
                after.map(\.indentLevel), baseIndentLevel: target == 0 ? 0 : levels[target - 1] + 1
            )
            guard proposed.indices.allSatisfy({
                proposed[$0] - proposed[0] == levels[start + $0] - levels[start]
            }) else { return [] }
        }
        return zip(before, after).map { TodoItemTransition(before: $0.0, after: $0.1) }
    }
}
