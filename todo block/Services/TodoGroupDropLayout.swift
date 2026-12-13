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
    private let handleRootLevel: Int
    private let handleRootLimit: Int
    private let targetLevels: [Int]
    private let hidden: IndexSet
    private let destinationCount: Int
    private let depthLimits: [Int]

    init?(
        draggedItemId: UUID,
        selectedItemIds: Set<UUID>,
        source: [TodoItemSnapshot],
        destination: [TodoItemSnapshot],
        hidingCompleted: Bool
    ) {
        guard let draggedIndex = source.firstIndex(where: { $0.id == draggedItemId }) else { return nil }
        let rows = source.map { (id: $0.id, indentLevel: $0.indentLevel) }
        usesSelection = selectedItemIds.count > 1
            && selectedItemIds.contains(draggedItemId)
            && selectedItemIds.isSubset(of: rows.lazy.map(\.id))
        let roots = usesSelection ? selectedItemIds : [draggedItemId]
        let selection = TodoHierarchyBlockEngine.selectedBlocks(rootedAt: roots, rows: rows)
        let levels = selection.levels
        blocks = selection.blocks
        sourceIndices = blocks.flatMap(\.range)
        sourceLevels = levels
        draggedLevel = levels[draggedIndex]
        // 各组连续落下时，后一个独立组不能比前一组更深。并排的组一起给后代留空间，
        // 原本更浅的组则从自己的层级开始计算，不能反过来把前一组也拉到顶层。
        var limits = Array(repeating: TodoItem.maxIndentLevel, count: blocks.count)
        var first = 0
        var handleRoot = 0
        for (index, block) in blocks.enumerated() {
            if block.rootIndentLevel < blocks[first].rootIndentLevel { first = index }
            if block.range.contains(draggedIndex) { handleRoot = first }
            let height = (levels[block.range].max() ?? block.rootIndentLevel) - block.rootIndentLevel
            limits[first] = min(limits[first], TodoItem.maxIndentLevel - height)
        }
        depthLimits = limits
        handleRootLevel = blocks[handleRoot].rootIndentLevel
        handleRootLimit = limits[...handleRoot].min() ?? TodoItem.maxIndentLevel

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
        var limit = maximumRoot
        var result: [Int] = []
        result.reserveCapacity(sourceIndices.count)
        for (block, depthLimit) in zip(blocks, depthLimits) {
            let root = min(limit, depthLimit, max(0, block.rootIndentLevel + delta))
            result.append(contentsOf: sourceLevels[block.range].map { root + ($0 - block.rootIndentLevel) })
            limit = root
        }
        return result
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

        var end = remainingIndices.firstIndex { $0 >= index } ?? remainingIndices.count
        let previous = (0..<end).last { !hidden.contains($0) }
        let maximum = previous.map { min(TodoItem.maxIndentLevel, targetLevels[$0] + 1) } ?? 0
        let requested = min(max(0, indentLevel), TodoItem.maxIndentLevel)
        // 手柄所在组已到边界时，继续右拖不能再把其他组拉进新的父项下。
        // 按整组根的可用空间限制共同位移，保留从组内子项手柄拖动时的相对偏移。
        let delta = min(requested - draggedLevel, min(maximum, handleRootLimit) - handleRootLevel)
        let levels = movedLevels(delta: delta, maximumRoot: maximum)
        guard let first = levels.first, let shallowest = levels.min() else { return nil }

        // 必须先移除所有移动组，才知道可见前驱和它后面哪些隐藏分支不能成为父项。
        if let previous, first > 0 {
            let requestedRoot = requested - draggedLevel + blocks[0].rootIndentLevel
            // 若还有更浅的组，必须越过同级的隐藏分支，才能保留它与原父项的关系。
            let beforeHiddenSibling = requestedRoot > first && first == shallowest
            end = ((previous + 1)..<end).first {
                targetLevels[$0] < first || (beforeHiddenSibling && targetLevels[$0] == first)
            } ?? end
        }
        let next = targetLevels.indices.contains(end) ? targetLevels[end] : nil
        // 浅层插入会割断原有父子组。直接拒绝，不挪动或接管未选中的子项。
        if let next, next > shallowest { return nil }
        return Position(index: end, indentLevels: levels, followingIndent: next)
    }
}
