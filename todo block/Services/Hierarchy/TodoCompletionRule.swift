import Foundation

enum TodoCompletionRule {
    private struct CompletionBlock {
        let indices: [Int]
        let wasComplete, isComplete: Bool
    }

    /// 输入为同一列表按当前顺序排列的快照。输出包含勾选及其引发的全部换位。
    static func transitions(in items: [TodoItemSnapshot], for itemIds: Set<UUID>, isCompleted: Bool) -> [TodoItemTransition] {
        // 单个平级待办完成时，若没有已完成的前项，只需把它移到未完成区的末尾。
        // 同键、插值精度不足和乱序的旧数据走完整的稳定分组。
        if itemIds.count == 1, let id = itemIds.first, let i = items.firstIndex(where: { $0.id == id }),
            items.allSatisfy({ $0.indentLevel == 0 })
        {
            let row = items[i]
            guard row.isCompleted != isCompleted else { return [] }
            if !isCompleted || !items.contains(where: \.isCompleted) && i == items.count - 1 {
                return [.init(before: row, after: row.replacing(isCompleted: isCompleted))]
            }
            if let last = items.last?.sortOrder, items.allSatisfy({ !$0.isCompleted }), last + 1000 > last,
                (last + 1000).isFinite, items.indices.dropFirst().allSatisfy({ items[$0 - 1].sortOrder < items[$0].sortOrder })
            {
                return [.init(before: row, after: row.replacing(isCompleted: true, sortOrder: last + 1000))]
            }
        }
        let originalOrder = Array(items.indices)
        let indentLevels = TodoHierarchyBlockEngine.normalizedIndentLevels(items.map(\.indentLevel), baseIndentLevel: 0)
        var completion = items.map(\.isCompleted)
        var index = 0

        func siblingBlocks(at level: Int, parentIsSelected: Bool) -> [CompletionBlock] {
            var blocks: [CompletionBlock] = []
            while index < items.count, indentLevels[index] == level {
                let rootIndex = index
                let item = items[rootIndex]
                let isSelected = parentIsSelected || itemIds.contains(item.id)
                if isSelected { completion[rootIndex] = isCompleted }

                index += 1
                let children = siblingBlocks(at: level + 1, parentIsSelected: isSelected)
                blocks.append(
                    CompletionBlock(
                        indices: [rootIndex] + children.flatMap(\.indices),
                        wasComplete: item.isCompleted && children.allSatisfy(\.wasComplete),
                        isComplete: completion[rootIndex] && children.allSatisfy(\.isComplete)))
            }

            if isCompleted, blocks.contains(where: { !$0.wasComplete && $0.isComplete }) {
                return blocks.filter { !$0.isComplete } + blocks.filter(\.isComplete)
            }
            return blocks
        }

        let order: [Int]
        if items.allSatisfy({ $0.indentLevel == 0 }) {
            // 扁平列表用一次稳定划分，无需为每行创建子树。
            var finished = false
            for i in items.indices where itemIds.contains(items[i].id) {
                finished = finished || (!completion[i] && isCompleted)
                completion[i] = isCompleted
            }
            order = finished ? items.indices.filter { !completion[$0] } + items.indices.filter { completion[$0] } : originalOrder
        } else {
            order = siblingBlocks(at: 0, parentIsSelected: false).flatMap(\.indices)
        }
        var sortOrders = items.map(\.sortOrder)
        var reorderedIndentLevels = order.map { items[$0].indentLevel }
        if order != originalOrder {
            sortOrders = reorderedKeys(order, original: sortOrders)
            // 只修正换位后会改变父子关系的旧数据缩进。
            let expectedLevels = order.map { indentLevels[$0] }
            let actualLevels = TodoHierarchyBlockEngine.normalizedIndentLevels(reorderedIndentLevels, baseIndentLevel: 0)
            for position in order.indices where expectedLevels[position] != actualLevels[position] {
                reorderedIndentLevels[position] = expectedLevels[position]
            }
        }

        return order.enumerated().compactMap { position, originalIndex in
            let row = items[originalIndex]
            let nextCompletion = completion[originalIndex]
            let nextSortOrder = sortOrders[position]
            let nextIndentLevel = reorderedIndentLevels[position]
            guard nextCompletion != row.isCompleted || nextSortOrder != row.sortOrder || nextIndentLevel != row.indentLevel else {
                return nil
            }

            let before = row
            return TodoItemTransition(
                before: before,
                after: before.replacing(isCompleted: nextCompletion, indentLevel: nextIndentLevel, sortOrder: nextSortOrder))
        }
    }

    // 保留递增的原键。只给跨过其他行的分支分配新键，避免写入未移动的待办。
    private static func reorderedKeys(_ order: [Int], original: [Double]) -> [Double] {
        guard zip(original, original.dropFirst()).allSatisfy(<) else { return order.indices.map { Double($0 + 1) * 1000 } }
        var keys = order.map { original[$0] }
        var left = 0
        while left + 1 < order.count {
            var right = left + 1
            while right < order.count, order[right] < order[left] { right += 1 }
            if right > left + 1 {
                let bounds = right < order.count ? [keys[left], keys[right]] : [keys[left]]
                let gap = TodoInsertionOrder(count: right - left - 1, at: 1, in: bounds, by: \.self)
                guard gap.reindexed == nil else { return original }
                keys[(left + 1)..<right] = gap.inserted[...]
            }
            left = right
        }
        return keys
    }
}
