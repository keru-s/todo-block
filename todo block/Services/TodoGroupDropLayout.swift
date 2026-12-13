import Foundation

/// 一次拖动在指定列表中的落点。只保存索引和层级，预览与实际提交使用同一套规则。
struct TodoGroupDropLayout {
    struct Position {
        /// 从目标列表移除全部移动项后的索引。
        let index: Int
        let indentLevels: [Int]
        let followingIndent: Int?
    }

    let usesSelection: Bool
    let sourceIndices: [Int]
    let remainingIndices: [Int]
    private let blocks: [TodoHierarchyBlock]
    private let sourceLevels: [Int]
    private let draggedLevel: Int
    private let targetLevels: [Int]
    private let hidden: IndexSet
    private let destinationCount: Int
    private let deepestRoot: Int

    init?(
        draggedItemId: UUID,
        selectedItemIds: Set<UUID>,
        source: [TodoItem],
        destination: [TodoItem],
        hidingCompleted: Bool
    ) {
        guard let draggedIndex = source.firstIndex(where: { $0.id == draggedItemId }) else { return nil }
        usesSelection = selectedItemIds.count > 1
            && selectedItemIds.contains(draggedItemId)
            && selectedItemIds.isSubset(of: source.map(\.id))
        let roots = usesSelection ? selectedItemIds : [draggedItemId]
        blocks = TodoHierarchyBlockEngine.selectedBlocks(rootedAt: roots, in: source)
        sourceIndices = blocks.flatMap(\.range)
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(in: source)
        sourceLevels = levels
        draggedLevel = levels[draggedIndex]
        // 所选同级项一起为最深的后代留出空间，否则带子项的一行会被单独推到另一个父项下。
        let height = blocks.map { block in
            (levels[block.range].max() ?? block.rootIndentLevel) - block.rootIndentLevel
        }.max() ?? 0
        deepestRoot = TodoItem.maxIndentLevel - height

        let moving = Set(blocks.flatMap(\.itemIds))
        let remaining = destination.indices.filter { !moving.contains(destination[$0].id) }
        remainingIndices = remaining
        destinationCount = destination.count
        targetLevels = TodoHierarchyBlockEngine.normalizedIndentLevels(
            remaining.map { destination[$0].indentLevel }, baseIndentLevel: 0
        )
        hidden = hidingCompleted
            ? TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: targetLevels) {
                destination[remaining[$0]].isCompleted
            }
            : IndexSet()
    }

    private func movedLevels(delta: Int, maximumRoot: Int) -> [Int] {
        var limit = min(maximumRoot, deepestRoot)
        var result: [Int] = []
        result.reserveCapacity(sourceIndices.count)
        for block in blocks {
            // 后一个独立选中的组不能成为前一组的后代。
            let root = min(limit, max(0, block.rootIndentLevel + delta))
            result.append(contentsOf: sourceLevels[block.range].map { root + ($0 - block.rootIndentLevel) })
            limit = root
        }
        return result
    }

    private func boundary(before index: Int) -> (end: Int, previous: Int?) {
        let end = remainingIndices.firstIndex { $0 >= index } ?? remainingIndices.count
        return (end, (0..<end).last { !hidden.contains($0) })
    }

    func previousVisibleIndent(before index: Int) -> Int? {
        boundary(before: index).previous.map { targetLevels[$0] }
    }

    func position(before insertionIndex: Int, indentLevel: Int) -> Position? {
        let index = min(max(0, insertionIndex), destinationCount)
        // 单组原地松手和多组之间的边界沿用不同的可放置条件。
        if remainingIndices.count != destinationCount, blocks.contains(where: { block in
            index > block.range.lowerBound
                && (usesSelection ? index < block.range.upperBound : index <= block.range.upperBound)
        }) {
            return nil
        }

        let (originalEnd, previous) = boundary(before: index)
        var end = originalEnd
        let maximum = previous.map { min(TodoItem.maxIndentLevel, targetLevels[$0] + 1) } ?? 0
        let requested = min(max(0, indentLevel), TodoItem.maxIndentLevel)
        let levels = movedLevels(delta: min(requested, maximum) - draggedLevel, maximumRoot: maximum)
        guard let first = levels.first, let shallowest = levels.min() else { return nil }

        // 必须先移除所有移动组，才知道可见前驱和它后面哪些隐藏分支不能成为父项。
        if let previous, first > 0 {
            let requestedRoot = requested - draggedLevel + blocks[0].rootIndentLevel
            end = ((previous + 1)..<end).first {
                targetLevels[$0] < requestedRoot && targetLevels[$0] <= first
            } ?? end
        }
        let next = targetLevels.indices.contains(end) ? targetLevels[end] : nil
        // 浅层插入会割断原有父子组。直接拒绝，不挪动或接管未选中的子项。
        if let next, next > shallowest { return nil }
        return Position(index: end, indentLevels: levels, followingIndent: next)
    }
}
