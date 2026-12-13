import Foundation

enum TodoParentChildGroupMoveDirection: Equatable {
    case up
    case down
}

enum TodoParentChildGroupMoveIntent: Equatable {
    case step(itemId: UUID, direction: TodoParentChildGroupMoveDirection)
    case moveSelectedGroups(direction: TodoParentChildGroupMoveDirection)
    case place(
        draggedItemId: UUID,
        destination: TodoDropDestination,
        insertionIndex: Int,
        indentLevel: Int
    )
    case placeInSidebar(
        draggedItemId: UUID,
        destination: SidebarDestination
    )
}

@MainActor
final class TodoParentChildGroupMoveModule {
    private let store: TodoStore
    private let selectionManager: SelectionManager

    init(store: TodoStore, selectionManager: SelectionManager) {
        self.store = store
        self.selectionManager = selectionManager
    }

    func availability(for intent: TodoParentChildGroupMoveIntent) -> TodoListCommandAvailability {
        switch intent {
        case .step(let itemId, let direction):
            guard store.todoItemsCache[itemId] != nil else {
                return .unavailable(.itemNoLongerAvailable)
            }
            return plannedStepMoveTransitions(itemId: itemId, direction: direction) == nil
                ? .unavailable(nil)
                : .available
        case .moveSelectedGroups(let direction):
            guard hasStaleSelectionForGroupMove == false else {
                return .unavailable(.itemNoLongerAvailable)
            }
            return plannedSelectedGroupTransitions(direction: direction) == nil
                ? .unavailable(nil)
                : .available
        case .place(let draggedItemId, _, _, _),
             .placeInSidebar(let draggedItemId, _):
            guard store.todoItemsCache[draggedItemId] != nil else {
                return .unavailable(.itemNoLongerAvailable)
            }
            return plannedPlacement(for: intent) == nil ? .unavailable(nil) : .available
        }
    }

    @discardableResult
    func execute(_ intent: TodoParentChildGroupMoveIntent) -> TodoListActionResult {
        switch availability(for: intent) {
        case .unavailable(nil):
            return .noChange
        case .unavailable(let rejection?):
            return .rejected(rejection)
        case .available:
            break
        }

        selectionManager.activateHistoryContext()

        switch intent {
        case .step(let itemId, let direction):
            return executeStepMove(itemId: itemId, direction: direction)
        case .moveSelectedGroups(let direction):
            return executeSelectedGroupMove(direction: direction)
        case .place, .placeInSidebar:
            return executePlacement(intent)
        }
    }

    private struct PlacementRequest {
        let draggedItemId: UUID
        let destination: TodoDropDestination
        let insertionIndex: Int
        let indentLevel: Int
    }

    private struct PlacementPlan {
        let itemTransitions: [TodoItemTransition]
        let selectionAfter: TodoSelectionState
        let attention: TodoOperationAttention
    }

    /// 父子组移动只描述完整前后状态；统一操作单元负责检查、应用和登记历史。
    private struct MovementPlan {
        let itemTransitions: [TodoItemTransition]
        let selectionBefore: TodoSelectionState
        let selectionAfter: TodoSelectionState
        let attention: TodoOperationAttention?

        func operationUnit(
            historyContext: TodoSelectionHistoryContext
        ) -> TodoOperationUnit {
            TodoOperationUnit(
                actionName: "移动",
                itemTransitions: itemTransitions,
                selectionTransitions: [
                    TodoSelectionTransition(
                        historyContext: historyContext,
                        before: selectionBefore,
                        after: selectionAfter
                    )
                ],
                attention: attention
            )
        }
    }

    private enum SelectedPlacementPlan {
        case notEligible
        case eligible(PlacementPlan?)
    }

    private func executeStepMove(
        itemId: UUID,
        direction: TodoParentChildGroupMoveDirection
    ) -> TodoListActionResult {
        guard let item = store.todoItemsCache[itemId] else {
            return .rejected(.itemNoLongerAvailable)
        }
        guard let itemTransitions = plannedStepMoveTransitions(
            itemId: itemId,
            direction: direction
        ) else {
            return .noChange
        }
        let selectionBefore = TodoSelectionState(selectionManager: selectionManager)
        return perform(
            MovementPlan(
                itemTransitions: itemTransitions,
                selectionBefore: selectionBefore,
                selectionAfter: TodoSelectionState(
                    focusing: item.id,
                    cursorPosition: selectionManager.cursorPosition
                ),
                attention: .item(item.id)
            )
        )
    }

    private func plannedStepMoveTransitions(
        itemId: UUID,
        direction: TodoParentChildGroupMoveDirection
    ) -> [TodoItemTransition]? {
        guard let item = store.todoItemsCache[itemId] else { return nil }
        return plannedTransitions(
            direction: direction,
            rootIds: [itemId],
            items: store.items(in: store.destination(for: item))
        )
    }

    private func executeSelectedGroupMove(
        direction: TodoParentChildGroupMoveDirection
    ) -> TodoListActionResult {
        guard hasStaleSelectionForGroupMove == false else {
            return .rejected(.itemNoLongerAvailable)
        }
        guard let itemTransitions = plannedSelectedGroupTransitions(direction: direction) else {
            return .noChange
        }
        let selection = TodoSelectionState(selectionManager: selectionManager)
        return perform(
            MovementPlan(
                itemTransitions: itemTransitions,
                selectionBefore: selection,
                selectionAfter: selection,
                attention: selection.focusedItemId.map(TodoOperationAttention.item)
            )
        )
    }

    private func executePlacement(
        _ intent: TodoParentChildGroupMoveIntent
    ) -> TodoListActionResult {
        guard let plan = plannedPlacement(for: intent) else {
            return .noChange
        }
        return perform(
            MovementPlan(
                itemTransitions: plan.itemTransitions,
                selectionBefore: TodoSelectionState(selectionManager: selectionManager),
                selectionAfter: plan.selectionAfter,
                attention: plan.attention
            )
        )
    }

    private func perform(_ plan: MovementPlan) -> TodoListActionResult {
        let didMove = store.undoManager.perform(
            plan.operationUnit(historyContext: selectionManager.historyContext),
            store: store
        )
        return didMove ? .performed : .noChange
    }

    private func plannedPlacement(
        for intent: TodoParentChildGroupMoveIntent
    ) -> PlacementPlan? {
        guard let request = placementRequest(for: intent),
              let draggedItem = store.todoItemsCache[request.draggedItemId]
        else {
            return nil
        }

        switch plannedSelectedPlacement(
            draggedItem: draggedItem,
            destination: request.destination,
            insertionIndex: request.insertionIndex,
            indentLevel: request.indentLevel
        ) {
        case .eligible(let plan):
            return plan
        case .notEligible:
            return plannedSinglePlacement(
                draggedItem: draggedItem,
                destination: request.destination,
                insertionIndex: request.insertionIndex,
                indentLevel: request.indentLevel
            )
        }
    }

    private func placementRequest(
        for intent: TodoParentChildGroupMoveIntent
    ) -> PlacementRequest? {
        switch intent {
        case let .place(draggedItemId, destination, insertionIndex, indentLevel):
            return PlacementRequest(
                draggedItemId: draggedItemId,
                destination: destination,
                insertionIndex: insertionIndex,
                indentLevel: indentLevel
            )
        case let .placeInSidebar(draggedItemId, sidebarDestination):
            switch sidebarDestination {
            case .longTerm:
                let destination = TodoDropDestination.longTerm(isUrgent: false)
                return PlacementRequest(
                    draggedItemId: draggedItemId,
                    destination: destination,
                    insertionIndex: 0,
                    indentLevel: 0
                )
            case .month(let year, let month):
                let target = store.tailItemForScheduledMonth(year: year, month: month)
                let destination = TodoDropDestination.scheduled(date: target.date)
                return PlacementRequest(
                    draggedItemId: draggedItemId,
                    destination: destination,
                    insertionIndex: 0,
                    indentLevel: 0
                )
            }
        case .step, .moveSelectedGroups:
            return nil
        }
    }

    private func plannedSelectedPlacement(
        draggedItem: TodoItem,
        destination: TodoDropDestination,
        insertionIndex: Int,
        indentLevel: Int
    ) -> SelectedPlacementPlan {
        let sourceDestination = store.destination(for: draggedItem).normalized
        let sourceItems = store.items(in: sourceDestination)
        let selectedItemIds = selectionManager.selectedItemIds
        let sourceItemIds = Set(sourceItems.map(\.id))
        guard selectedItemIds.count > 1,
              selectedItemIds.isSubset(of: sourceItemIds),
              selectedItemIds.contains(draggedItem.id)
        else {
            return .notEligible
        }

        let rootIds = TodoHierarchyBlockEngine.blockRootIds(
            selectedFrom: selectedItemIds,
            in: sourceItems
        )
        let movingItemIds = Set(
            TodoHierarchyBlockEngine.itemIdsCoveredByBlocks(
                rootedAt: Set(rootIds),
                in: sourceItems
            )
        )
        let movingItems = sourceItems.filter { movingItemIds.contains($0.id) }
        guard movingItems.count > 1 else {
            return .notEligible
        }

        let normalizedDestination = destination.normalized
        let destinationItems = store.items(in: normalizedDestination)
        let normalizedInsertionIndex = min(max(insertionIndex, 0), destinationItems.count)
        if sourceDestination == normalizedDestination {
            let dropsInsideMovingGroup = rootIds.contains { rootId in
                guard let rootIndex = sourceItems.firstIndex(where: { $0.id == rootId }),
                      let block = TodoHierarchyBlockEngine.block(
                          startingAt: rootIndex,
                          in: sourceItems
                      )
                else {
                    return false
                }
                return normalizedInsertionIndex > block.range.lowerBound
                    && normalizedInsertionIndex < block.range.upperBound
            }
            if dropsInsideMovingGroup {
                return .eligible(nil)
            }
        }

        guard let draggedIndex = sourceItems.firstIndex(where: { $0.id == draggedItem.id }) else {
            return .eligible(nil)
        }
        let snapshots = movingItems.map(TodoItemSnapshot.init)
        guard let movedSnapshots = plannedMovedSnapshots(
            snapshots: snapshots,
            sourceItems: sourceItems,
            movingItemIds: movingItemIds,
            destination: normalizedDestination,
            insertionIndex: normalizedInsertionIndex,
            indentLevel: indentLevel,
            draggedIndex: draggedIndex,
            sourceIndices: movingItems.compactMap { movingItem in
                sourceItems.firstIndex { $0.id == movingItem.id }
            }
        ) else {
            return .eligible(nil)
        }
        return .eligible(
            placementPlan(
                before: snapshots,
                after: movedSnapshots,
                selectionAfter: TodoSelectionState(selectionManager: selectionManager)
            )
        )
    }

    private func plannedSinglePlacement(
        draggedItem: TodoItem,
        destination: TodoDropDestination,
        insertionIndex: Int,
        indentLevel: Int
    ) -> PlacementPlan? {
        let sourceDestination = store.destination(for: draggedItem).normalized
        let sourceItems = store.items(in: sourceDestination)
        guard let draggedIndex = sourceItems.firstIndex(where: { $0.id == draggedItem.id }),
              let movingBlock = TodoHierarchyBlockEngine.block(
                  startingAt: draggedIndex,
                  in: sourceItems
              )
        else {
            return nil
        }

        let normalizedDestination = destination.normalized
        let destinationItems = store.items(in: normalizedDestination)
        let normalizedInsertionIndex = min(max(insertionIndex, 0), destinationItems.count)
        let movingItemIds = Set(movingBlock.itemIds)
        if sourceDestination == normalizedDestination,
           normalizedInsertionIndex > movingBlock.range.lowerBound,
           normalizedInsertionIndex <= movingBlock.range.upperBound
        {
            return nil
        }

        let snapshots = movingBlock.range.map { TodoItemSnapshot(from: sourceItems[$0]) }
        guard let movedSnapshots = plannedMovedSnapshots(
            snapshots: snapshots,
            sourceItems: sourceItems,
            movingItemIds: movingItemIds,
            destination: normalizedDestination,
            insertionIndex: normalizedInsertionIndex,
            indentLevel: indentLevel,
            draggedIndex: draggedIndex,
            sourceIndices: Array(movingBlock.range)
        ) else {
            return nil
        }
        return placementPlan(
            before: snapshots,
            after: movedSnapshots,
            selectionAfter: TodoSelectionState(
                focusing: draggedItem.id,
                cursorPosition: selectionManager.cursorPosition
            )
        )
    }

    private func placementPlan(
        before snapshots: [TodoItemSnapshot],
        after movedSnapshots: [TodoItemSnapshot],
        selectionAfter: TodoSelectionState
    ) -> PlacementPlan? {
        guard snapshots.count == movedSnapshots.count else { return nil }
        let itemTransitions: [TodoItemTransition] = zip(snapshots, movedSnapshots).compactMap { pair -> TodoItemTransition? in
            let (before, after) = pair
            guard before.matchesUserState(of: after) == false else { return nil }
            return TodoItemTransition(before: before, after: after)
        }
        guard itemTransitions.isEmpty == false,
              let firstMovedSnapshot = movedSnapshots.first
        else { return nil }
        return PlacementPlan(
            itemTransitions: itemTransitions,
            selectionAfter: selectionAfter,
            attention: .item(firstMovedSnapshot.id)
        )
    }

    private func plannedMovedSnapshots(
        snapshots: [TodoItemSnapshot],
        sourceItems: [TodoItem],
        movingItemIds: Set<UUID>,
        destination: TodoDropDestination,
        insertionIndex: Int,
        indentLevel: Int,
        draggedIndex: Int,
        sourceIndices: [Int]
    ) -> [TodoItemSnapshot]? {
        guard snapshots.count == sourceIndices.count else { return nil }

        let destinationItems = store.items(in: destination)
        let targetItems = destinationItems.filter { movingItemIds.contains($0.id) == false }
        let removedBeforeInsertion = destinationItems.prefix(insertionIndex).reduce(into: 0) {
            count, item in
            if movingItemIds.contains(item.id) {
                count += 1
            }
        }
        let adjustedInsertionIndex = min(
            max(0, insertionIndex - removedBeforeInsertion),
            targetItems.count
        )
        let afterItem = adjustedInsertionIndex > 0 ? targetItems[adjustedInsertionIndex - 1] : nil
        let requestedIndent = min(max(indentLevel, 0), TodoItem.maxIndentLevel)
        let clampedIndent = min(
            requestedIndent,
            afterItem.map { min(TodoItem.maxIndentLevel, $0.indentLevel + 1) } ?? 0
        )
        let normalizedIndentLevels = TodoHierarchyBlockEngine.normalizedIndentLevels(in: sourceItems)
        guard normalizedIndentLevels.indices.contains(draggedIndex) else { return nil }

        return TodoHierarchyBlockEngine.movedSnapshots(
            snapshots,
            sourceItems: sourceItems,
            sourceIndices: sourceIndices,
            destination: destination,
            afterItem: afterItem,
            targetItems: targetItems,
            indentDelta: clampedIndent - normalizedIndentLevels[draggedIndex]
        )
    }

    private func plannedSelectedGroupTransitions(
        direction: TodoParentChildGroupMoveDirection
    ) -> [TodoItemTransition]? {
        let selectedIds = selectedItemIdsForGroupMove()
        let selectedItems = selectedIds.compactMap { store.todoItemsCache[$0] }
        guard selectedItems.isEmpty == false, selectedItems.count == selectedIds.count else {
            return nil
        }

        let selectedByDestination = Dictionary(grouping: selectedItems) {
            store.destination(for: $0).normalized
        }
        var itemTransitions: [TodoItemTransition] = []

        for (destination, destinationSelection) in selectedByDestination {
            let currentItems = store.items(in: destination)
            let rootIds = TodoHierarchyBlockEngine.blockRootIds(
                selectedFrom: Set(destinationSelection.map(\.id)),
                in: currentItems
            )
            guard rootIds.isEmpty == false,
                  let destinationTransitions = plannedTransitions(
                      direction: direction,
                      rootIds: rootIds,
                      items: currentItems
                  )
            else {
                return nil
            }
            itemTransitions.append(contentsOf: destinationTransitions)
        }

        return itemTransitions.isEmpty ? nil : itemTransitions
    }

    private func selectedItemIdsForGroupMove() -> Set<UUID> {
        if selectionManager.selectedItemIds.isEmpty,
           let focusedItemId = selectionManager.focusedItemId
        {
            return [focusedItemId]
        }
        return selectionManager.selectedItemIds
    }

    private var hasStaleSelectionForGroupMove: Bool {
        selectedItemIdsForGroupMove().contains { store.todoItemsCache[$0] == nil }
    }

    private func plannedTransitions(
        direction: TodoParentChildGroupMoveDirection,
        rootIds: [UUID],
        items: [TodoItem]
    ) -> [TodoItemTransition]? {
        let beforeSnapshots = items.map(TodoItemSnapshot.init)
        var workingSnapshots = beforeSnapshots
        let moveOrder = direction == .up ? rootIds : Array(rootIds.reversed())

        for rootId in moveOrder {
            guard let moved = plannedMove(
                itemId: rootId,
                direction: direction,
                snapshots: workingSnapshots
            ) else {
                return nil
            }
            workingSnapshots = moved
        }

        let afterById = Dictionary(uniqueKeysWithValues: workingSnapshots.map { ($0.id, $0) })
        return beforeSnapshots.compactMap { before in
            guard let after = afterById[before.id], before.matchesUserState(of: after) == false else {
                return nil
            }
            return TodoItemTransition(before: before, after: after)
        }
    }

    private func plannedMove(
        itemId: UUID,
        direction: TodoParentChildGroupMoveDirection,
        snapshots: [TodoItemSnapshot]
    ) -> [TodoItemSnapshot]? {
        guard let currentIndex = snapshots.firstIndex(where: { $0.id == itemId }) else {
            return nil
        }
        let indentLevels = TodoHierarchyBlockEngine.normalizedIndentLevels(
            snapshots.map(\.indentLevel),
            baseIndentLevel: 0
        )
        // 菜单与快捷键共用此计划。只从可见分支选目标，移动范围仍包含完整子树。
        let hidden = selectionManager.hidesCompletedItems
            ? TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: indentLevels) {
                snapshots[$0].isCompleted
            }
            : IndexSet()
        guard !hidden.contains(currentIndex) else { return nil }
        let movingRange = blockRange(startingAt: currentIndex, indentLevels: indentLevels)
        let rootIndentLevel = indentLevels[currentIndex]
        guard let targetInsertIndex = stepInsertionIndex(
            direction: direction, movingRange: movingRange, indentLevels: indentLevels, hidden: hidden
        ) else { return nil }

        let movingSnapshots = movingRange.map { snapshots[$0] }
        let movingIds = Set(movingSnapshots.map(\.id))
        var remainingSnapshots = snapshots.filter { movingIds.contains($0.id) == false }
        let removedBeforeInsert = snapshots.prefix(targetInsertIndex).reduce(into: 0) {
            count, snapshot in
            if movingIds.contains(snapshot.id) {
                count += 1
            }
        }
        let adjustedInsertIndex = min(
            max(0, targetInsertIndex - removedBeforeInsert),
            remainingSnapshots.count
        )
        let afterSnapshot = adjustedInsertIndex > 0
            ? remainingSnapshots[adjustedInsertIndex - 1]
            : nil
        let baseSortOrder: Double
        let stepSize: Double
        if let afterSnapshot,
           let afterIndex = remainingSnapshots.firstIndex(where: { $0.id == afterSnapshot.id })
        {
            if afterIndex + 1 < remainingSnapshots.count {
                let gap = remainingSnapshots[afterIndex + 1].sortOrder - afterSnapshot.sortOrder
                stepSize = gap / Double(movingSnapshots.count + 1)
                baseSortOrder = afterSnapshot.sortOrder + stepSize
            } else {
                baseSortOrder = afterSnapshot.sortOrder + 1000
                stepSize = 0.001
            }
        } else if let firstSnapshot = remainingSnapshots.first {
            baseSortOrder = firstSnapshot.sortOrder - 1000
            stepSize = 0.001
        } else {
            baseSortOrder = 1000
            stepSize = 0.001
        }

        // 同级或回到上一级意味着组内有分支。落点过浅时，逐行限制深度会把同级项变成父子。
        // 有分支或带隐藏项时按根节点的落差平移整组，其他移动保留原显示缩进。
        let maximumRootLevel = targetInsertIndex == 0 ? 0 : indentLevels[targetInsertIndex - 1] + 1
        let hasSiblings = movingRange.dropFirst().contains { indentLevels[$0] <= indentLevels[$0 - 1] }
        let alignGroup = hasSiblings || hidden.intersects(integersIn: movingRange)
        let reduction = alignGroup ? max(0, rootIndentLevel - maximumRootLevel) : 0
        let movedSnapshots = movingSnapshots.enumerated().map { offset, snapshot in
            snapshot.replacing(
                indentLevel: indentLevels[movingRange.lowerBound + offset] - reduction,
                sortOrder: baseSortOrder + Double(offset) * stepSize
            )
        }
        // 原来跳级的邻行紧接隐藏子项时，仅在层级会变深时保住它原有的归属。
        if hidden.contains(movingRange.upperBound - 1), snapshots.indices.contains(targetInsertIndex) {
            let next = snapshots[targetInsertIndex]
            let level = indentLevels[targetInsertIndex]
            if next.indentLevel > level, let last = movedSnapshots.last, last.indentLevel >= level {
                remainingSnapshots[adjustedInsertIndex] = next.replacing(indentLevel: level)
            }
        }
        return (remainingSnapshots + movedSnapshots).sorted { $0.sortOrder < $1.sortOrder }
    }

    private func stepInsertionIndex(
        direction: TodoParentChildGroupMoveDirection,
        movingRange: Range<Int>,
        indentLevels: [Int],
        hidden: IndexSet
    ) -> Int? {
        let currentIndex = movingRange.lowerBound
        let rootIndentLevel = indentLevels[currentIndex]
        switch direction {
        case .up:
            guard let previous = (0..<currentIndex).last(where: {
                !hidden.contains($0) && indentLevels[$0] <= rootIndentLevel
            }) else { return nil }
            // 子项移到可见分支之前时，不能落到该分支上方被隐藏的父项下面。
            var start = previous
            while start > 0, hidden.contains(start - 1) { start -= 1 }
            return (start..<previous).first { indentLevels[$0] < rootIndentLevel } ?? previous
        case .down:
            guard let nextBlockStart = (movingRange.upperBound..<indentLevels.count).first(where: {
                !hidden.contains($0)
            }) else { return nil }
            if rootIndentLevel > indentLevels[nextBlockStart] {
                return nextBlockStart + 1
            }
            return blockRange(startingAt: nextBlockStart, indentLevels: indentLevels).upperBound
        }
    }

    private func blockRange(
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

}
