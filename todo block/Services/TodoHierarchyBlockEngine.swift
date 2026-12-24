import Foundation

struct TodoHierarchyBlock: Equatable {
    let range: Range<Int>
    let itemIds: [UUID]
    let rootIndentLevel: Int
}

enum TodoHierarchyBlockEngine {
    static func blockRange(
        startingAt startIndex: Int,
        indentLevels: [Int]
    ) -> Range<Int> {
        let rootIndentLevel = indentLevels[startIndex]
        var endIndex = startIndex + 1
        while endIndex < indentLevels.count, indentLevels[endIndex] > rootIndentLevel {
            endIndex += 1
        }
        return startIndex..<endIndex
    }

    static func normalizedIndentLevels(in items: [TodoItem]) -> [Int] {
        normalizedIndentLevels(items.map(\.indentLevel), baseIndentLevel: 0)
    }

    static func normalizedIndentLevels(
        _ indentLevels: [Int],
        baseIndentLevel: Int
    ) -> [Int] {
        var previous: Int?
        return indentLevels.map { raw in
            let depth = normalizedDepth(raw, previous: previous, base: baseIndentLevel)
            previous = depth
            return depth
        }
    }

    static func normalizedDepth(_ raw: Int, previous: Int?, base: Int) -> Int {
        let limit = previous.map { $0 + 1 } ?? max(0, base)
        return min(max(raw, 0), limit, TodoItem.maxIndentLevel)
    }

    static func visibilityStep(level: Int, completed: Bool, suffix: Int) -> (hidden: Bool, state: Int) {
        if completed && suffix <= level { return (true, suffix) }
        return (false, level)
    }

    /// 只隐藏整棵都已完成的分支。有可见后代的祖先必须保留，即便存储的缩进有跳级。
    static func hiddenCompletedIndices(
        normalizedLevels: [Int],
        isCompleted: (Int) -> Bool
    ) -> IndexSet {
        var hidden = IndexSet()
        var nextVisibleLevel = -1
        for index in normalizedLevels.indices.reversed() {
            let step = visibilityStep(level: normalizedLevels[index], completed: isCompleted(index),
                                      suffix: nextVisibleLevel)
            if step.hidden { hidden.insert(index) }
            nextVisibleLevel = step.state
        }
        return hidden
    }

    static func itemIdsCoveredByBlocks(
        rootedAt rootIds: Set<UUID>,
        in items: [TodoItem]
    ) -> [UUID] {
        selectedBlocks(rootedAt: rootIds, in: items).flatMap(\.itemIds)
    }

    static func blockRootIds(
        selectedFrom selectedIds: Set<UUID>,
        in items: [TodoItem]
    ) -> [UUID] {
        selectedBlocks(rootedAt: selectedIds, in: items).compactMap { block in
            block.itemIds.first
        }
    }

    private static func selectedBlocks(
        rootedAt rootIds: Set<UUID>,
        in items: [TodoItem]
    ) -> [TodoHierarchyBlock] {
        selectedBlocks(rootedAt: rootIds, rows: items.map { ($0.id, $0.indentLevel) }).blocks
    }

    static func selectedBlocks(
        rootedAt rootIds: Set<UUID>,
        rows: [(id: UUID, indentLevel: Int)]
    ) -> (blocks: [TodoHierarchyBlock], levels: [Int]) {
        let levels = normalizedIndentLevels(rows.map(\.indentLevel), baseIndentLevel: 0)
        var blocks: [TodoHierarchyBlock] = []
        for (index, row) in rows.enumerated()
        where index >= (blocks.last?.range.upperBound ?? 0) && rootIds.contains(row.id) {
            let range = blockRange(startingAt: index, indentLevels: levels)
            blocks.append(TodoHierarchyBlock(
                range: range, itemIds: rows[range].map(\.id), rootIndentLevel: levels[index]
            ))
        }
        return (blocks, levels)
    }
}

/// 当相邻浮点数之间放不下新行时，在同一撤销单元中重排目标列表。
struct TodoInsertionOrder {
    let inserted: [Double]
    let reindexed: [Double]?

    init<Row>(count: Int, at index: Int, in rows: [Row], by key: KeyPath<Row, Double>) {
        precondition(count > 0 && (0...rows.count).contains(index))
        let lower = index > 0 ? rows[index - 1][keyPath: key] : nil
        let upper = index < rows.count ? rows[index][keyPath: key] : nil
        let step = lower.flatMap { l in upper.map { ($0 - l) / Double(count + 1) } } ?? 1000
        let start = lower ?? upper.map { $0 - step * Double(count + 1) } ?? 0
        let keys = (1...count).map { start + Double($0) * step }
        if keys.allSatisfy(\.isFinite), keys[0] > (lower ?? -.infinity),
           keys[count - 1] < (upper ?? .infinity), zip(keys, keys.dropFirst()).allSatisfy(<) {
            inserted = keys
            reindexed = nil
        } else {
            inserted = (1...count).map { Double(index + $0) * 1000 }
            reindexed = rows.indices.map { Double($0 + 1 + ($0 < index ? 0 : count)) * 1000 }
        }
    }

    @MainActor
    func adjustments(in rows: [TodoItem], replacing item: TodoItem? = nil, title: String? = nil) -> [TodoItemTransition] {
        if reindexed == nil {
            guard let item, let title, title != item.title else { return [] }
            let before = TodoItemSnapshot(from: item)
            return [.init(before: before, after: before.replacing(title: title))]
        }
        return rows.enumerated().compactMap { i, row in
            let before = TodoItemSnapshot(from: row)
            let after = before.replacing(title: row === item ? title : nil, sortOrder: reindexed?[i])
            return before.matchesUserState(of: after) ? nil : .init(before: before, after: after)
        }
    }
}
