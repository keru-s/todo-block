import Foundation

struct TodoGroupDropLayout {
    struct Position {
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
        let displayedIndent, effectiveIndent: Int
        let isHidden: Bool
    }

    let usesSelection: Bool
    let sourceIndices: [Int]
    let remainingIndices: [Int]
    private let blocks: [TodoHierarchyBlock]
    private let sourceLevels: [Int]
    private let draggedLevel, shallowestRootThroughHandle, rootLimitThroughHandle: Int
    private let target: [TargetRow]
    private let destinationCount: Int
    private let depthLimits: [Int]

    init?(
        draggedItemId: UUID, selectedItemIds: Set<UUID>, source: [TodoItemSnapshot], destination: [TodoItemSnapshot],
        hidingCompleted: Bool
    ) {
        guard let draggedIndex = source.firstIndex(where: { $0.id == draggedItemId }) else { return nil }
        let rows = source.map { (id: $0.id, indentLevel: $0.indentLevel) }
        usesSelection =
            selectedItemIds.count > 1 && selectedItemIds.contains(draggedItemId)
            && selectedItemIds.isSubset(of: rows.lazy.map(\.id))
        let roots = usesSelection ? selectedItemIds : [draggedItemId]
        let selection = TodoHierarchyBlockEngine.selectedBlocks(rootedAt: roots, rows: rows)
        let levels = selection.levels
        blocks = selection.blocks
        sourceIndices = blocks.flatMap(\.range)
        sourceLevels = levels
        draggedLevel = levels[draggedIndex]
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
        let hidden =
            hidingCompleted
            ? TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: effective) {
                destination[remaining[$0]].isCompleted
            } : IndexSet()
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

    private func overlapsMovingGroup(at index: Int) -> Bool {
        guard remainingIndices.count != destinationCount else { return false }
        return blocks.contains { block in
            let inside = block.range.dropFirst().contains(index)
            let immediatelyAfterSingleGroup = !usesSelection && index == block.range.upperBound
            return inside || immediatelyAfterSingleGroup
        }
    }

    func decision(before insertionIndex: Int, indentLevel: Int) -> Decision {
        let index = min(max(0, insertionIndex), destinationCount)
        if overlapsMovingGroup(at: index) { return .unavailable }
        let boundary = remainingIndices.firstIndex { $0 >= index } ?? remainingIndices.count
        let previous = (0..<boundary).last { !target[$0].isHidden }
        let handleLimit = previous.map { target[$0].displayedIndent + 1 } ?? 0
        let maximum = previous.map { target[$0].effectiveIndent + 1 } ?? 0
        let requested = min(max(0, indentLevel), handleLimit, TodoItem.maxIndentLevel)
        let maximumDelta = min(maximum, rootLimitThroughHandle) - shallowestRootThroughHandle
        let delta = min(requested - draggedLevel, maximumDelta)
        let levels = movedLevels(delta: delta, maximumRoot: maximum)
        guard let first = levels.first, let shallowest = levels.min() else { return .unavailable }

        var end = boundary
        if let previous, first > 0 { end = ((previous + 1)..<boundary).first { target[$0].effectiveIndent < first } ?? boundary }
        let next = target.indices.contains(end) ? target[end].effectiveIndent : nil
        if let next, next > shallowest { return end < boundary ? .blockedByHiddenChild : .unavailable }
        return .place(Position(index: end, indentLevels: levels, followingIndent: next))
    }
}
