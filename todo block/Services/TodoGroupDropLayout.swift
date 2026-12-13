import Foundation

/// 一次拖动在指定列表中的落点。只保存索引和层级，预览与实际提交使用同一套规则。
struct TodoGroupDropLayout {
    struct Position {
        /// 从目标列表移除全部移动项后的索引。
        let index: Int
        let indentLevels: [Int]
        let followingIndent: Int?
    }

    enum Decision {
        case place(Position)
        case unavailable
        case blockedByHiddenChild
    }

    private struct TargetRow {
        let displayedIndent: Int
        let effectiveIndent: Int
        let isHidden: Bool
    }

    let usesSelection: Bool
    let sourceIndices: [Int]
    let remainingIndices: [Int]
    private let blocks: [TodoHierarchyBlock]
    private let sourceLevels: [Int]
    private let draggedLevel: Int
    private let shallowestRootThroughHandle: Int
    private let rootLimitThroughHandle: Int
    private let target: [TargetRow]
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
        var shallowest = 0
        var shallowestRootIndexThroughHandle = 0
        for (index, block) in blocks.enumerated() {
            if block.rootIndentLevel < blocks[shallowest].rootIndentLevel { shallowest = index }
            if block.range.contains(draggedIndex) { shallowestRootIndexThroughHandle = shallowest }
            let height = (levels[block.range].max() ?? block.rootIndentLevel) - block.rootIndentLevel
            limits[shallowest] = min(limits[shallowest], TodoItem.maxIndentLevel - height)
        }
        depthLimits = limits
        shallowestRootThroughHandle = blocks[shallowestRootIndexThroughHandle].rootIndentLevel
        rootLimitThroughHandle = limits[...shallowestRootIndexThroughHandle].min() ?? TodoItem.maxIndentLevel

        let moving = Set(blocks.flatMap(\.itemIds))
        let remaining = destination.indices.filter { !moving.contains(destination[$0].id) }
        remainingIndices = remaining
        destinationCount = destination.count
        let displayed = remaining.map { destination[$0].indentLevel }
        let effective = TodoHierarchyBlockEngine.normalizedIndentLevels(displayed, baseIndentLevel: 0)
        let hidden = hidingCompleted
            ? TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: effective) {
                destination[remaining[$0]].isCompleted
            }
            : IndexSet()
        target = effective.indices.map {
            TargetRow(displayedIndent: displayed[$0], effectiveIndent: effective[$0], isHidden: hidden.contains($0))
        }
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
        guard case .place(let position) = decision(before: insertionIndex, indentLevel: indentLevel) else { return nil }
        return position
    }

    func decision(before insertionIndex: Int, indentLevel: Int) -> Decision {
        let index = min(max(0, insertionIndex), destinationCount)
        // 单组原地松手和多组之间的边界沿用不同的可放置条件。
        if remainingIndices.count != destinationCount, blocks.contains(where: { block in
            index > block.range.lowerBound
                && (usesSelection ? index < block.range.upperBound : index <= block.range.upperBound)
        }) {
            return .unavailable
        }

        // 先移除所有移动组，再用可见前一行的显示缩进限制手柄，按实际层级限制组根。
        let boundary = remainingIndices.firstIndex { $0 >= index } ?? remainingIndices.count
        let previous = (0..<boundary).last { !target[$0].isHidden }
        let handleLimit = previous.map { target[$0].displayedIndent + 1 } ?? 0
        let maximum = previous.map { target[$0].effectiveIndent + 1 } ?? 0
        let requested = min(max(0, indentLevel), handleLimit, TodoItem.maxIndentLevel)
        // 手柄所在组已到边界时，继续右拖不能再把其他组拉进新的父项下。
        // 按整组根的可用空间限制共同位移，保留从组内子项手柄拖动时的相对偏移。
        let maximumDelta = min(maximum, rootLimitThroughHandle) - shallowestRootThroughHandle
        let delta = min(requested - draggedLevel, maximumDelta)
        let levels = movedLevels(delta: delta, maximumRoot: maximum)
        guard let first = levels.first, let shallowest = levels.min() else { return .unavailable }

        // 同级的隐藏项保留在前面。仅在更浅的隐藏分支前插入，避免它成为新父项。
        var end = boundary
        if let previous, first > 0 {
            end = ((previous + 1)..<boundary).first { target[$0].effectiveIndent < first } ?? boundary
        }
        let next = target.indices.contains(end) ? target[end].effectiveIndent : nil
        // 浅层插入会接管未选中的子项。只有被隐藏分支挡住时才需要说明原因。
        if let next, next > shallowest {
            return end < boundary ? .blockedByHiddenChild : .unavailable
        }
        return .place(Position(index: end, indentLevels: levels, followingIndent: next))
    }
}
