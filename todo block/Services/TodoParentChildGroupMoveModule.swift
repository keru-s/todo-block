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

    private struct PlacementContext {
        let source: [TodoItemSnapshot]
        let destination: [TodoItemSnapshot]
        let layout: TodoGroupDropLayout
    }

    private func placementContext(
        draggedItemId: UUID,
        destination: TodoDropDestination
    ) -> PlacementContext? {
        guard let item = store.todoItemsCache[draggedItemId] else { return nil }
        let origin = store.destination(for: item).normalized
        let source = store.items(in: origin).map(TodoItemSnapshot.init)
        let target = origin == destination.normalized
            ? source : store.items(in: destination.normalized).map(TodoItemSnapshot.init)
        guard let layout = TodoGroupDropLayout(
            draggedItemId: draggedItemId,
            selectedItemIds: selectionManager.selectedItemIds,
            source: source,
            destination: target,
            hidingCompleted: selectionManager.hidesCompletedItems
        ) else { return nil }
        return PlacementContext(source: source, destination: target, layout: layout)
    }

    func dropLayout(draggedItemId: UUID, destination: TodoDropDestination) -> TodoGroupDropLayout? {
        placementContext(draggedItemId: draggedItemId, destination: destination)?.layout
    }

    private func plannedPlacement(
        for intent: TodoParentChildGroupMoveIntent
    ) -> PlacementPlan? {
        guard let request = placementRequest(for: intent),
              let context = placementContext(draggedItemId: request.draggedItemId, destination: request.destination),
              let position = context.layout.position(before: request.insertionIndex, indentLevel: request.indentLevel)
        else { return nil }

        let target = context.layout.remainingIndices.map { context.destination[$0] }
        let snapshots = context.layout.sourceIndices.map { context.source[$0] }
        let moved = TodoHierarchyBlockEngine.movedSnapshots(
            snapshots,
            indentLevels: position.indentLevels,
            destination: request.destination,
            afterItem: position.index > 0 ? target[position.index - 1] : nil,
            targetItems: target
        )
        guard snapshots.count == moved.count, let first = moved.first else { return nil }
        var transitions = zip(snapshots, moved).compactMap { before, after -> TodoItemTransition? in
            guard !before.matchesUserState(of: after) else { return nil }
            return TodoItemTransition(before: before, after: after)
        }
        guard !transitions.isEmpty else { return nil }

        if let level = position.followingIndent, let last = moved.last,
           let adjusted = adjustedNeighbor(target[position.index], at: level, after: last) {
            transitions.append(TodoItemTransition(before: target[position.index], after: adjusted))
        }
        let selectionAfter = context.layout.usesSelection
            ? TodoSelectionState(selectionManager: selectionManager)
            : TodoSelectionState(focusing: request.draggedItemId, cursorPosition: selectionManager.cursorPosition)
        return PlacementPlan(itemTransitions: transitions, selectionAfter: selectionAfter, attention: .item(first.id))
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
        let moveOrder = direction == .up ? rootIds : Array(rootIds.reversed())
        let roots = Set(rootIds)
        func plan(fixedHiddenIds: Set<UUID>? = nil) -> [TodoItemSnapshot]? {
            var working = beforeSnapshots
            for rootId in moveOrder {
                guard let moved = plannedMove(
                    itemId: rootId, direction: direction, snapshots: working, fixedHiddenIds: fixedHiddenIds
                ) else { return nil }
                working = moved
            }
            return working
        }

        guard var workingSnapshots = plan() else { return nil }
        if rootIds.count > 1 {
            func preservesOrder(_ rows: [TodoItemSnapshot]) -> Bool {
                rows.lazy.filter { roots.contains($0.id) }.map(\.id).elementsEqual(rootIds)
            }
            // 逐组移动可能让已完成的父项中途消失，后一组就会越过前一组。
            // 仅在错序时用命令开始时的可见范围重算，仍会错序则整次保持原位。
            if !preservesOrder(workingSnapshots) {
                guard selectionManager.hidesCompletedItems else { return nil }
                let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(in: items)
                let hidden = TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: levels) {
                    beforeSnapshots[$0].isCompleted
                }
                let hiddenIds = Set(hidden.map { beforeSnapshots[$0].id })
                guard let stable = plan(fixedHiddenIds: hiddenIds), preservesOrder(stable) else { return nil }
                workingSnapshots = stable
            }
            separateSelectedGroups(roots, in: &workingSnapshots)
        }

        let afterById = Dictionary(uniqueKeysWithValues: workingSnapshots.map { ($0.id, $0) })
        return beforeSnapshots.compactMap { before in
            guard let after = afterById[before.id], before.matchesUserState(of: after) == false else {
                return nil
            }
            return TodoItemTransition(before: before, after: after)
        }
    }

    // 多选时按原有顺序逐组移动。越过同一个父项后，后移的组可能进入先移的组。
    // 只调整包含多个原始组根的分支，让各组的后代随各自的根一起平移。
    private func separateSelectedGroups(_ roots: Set<UUID>, in snapshots: inout [TodoItemSnapshot]) {
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(snapshots.map(\.indentLevel), baseIndentLevel: 0)
        var end = 0
        for start in snapshots.indices where start >= end && roots.contains(snapshots[start].id) {
            let range = TodoHierarchyBlockEngine.blockRange(startingAt: start, indentLevels: levels)
            end = range.upperBound
            guard range.dropFirst().contains(where: { roots.contains(snapshots[$0].id) }) else { continue }

            var reduction = 0
            for index in range {
                if roots.contains(snapshots[index].id) {
                    reduction = levels[index] - levels[start]
                }
                snapshots[index] = snapshots[index].replacing(indentLevel: levels[index] - reduction)
            }
        }
    }

    private func plannedMove(
        itemId: UUID,
        direction: TodoParentChildGroupMoveDirection,
        snapshots: [TodoItemSnapshot],
        fixedHiddenIds: Set<UUID>?
    ) -> [TodoItemSnapshot]? {
        guard let currentIndex = snapshots.firstIndex(where: { $0.id == itemId }) else {
            return nil
        }
        let indentLevels = TodoHierarchyBlockEngine.normalizedIndentLevels(
            snapshots.map(\.indentLevel),
            baseIndentLevel: 0
        )
        // 菜单与快捷键共用此计划。只从可见分支选目标，移动范围仍包含完整子树。
        let hidden: IndexSet
        if let fixedHiddenIds {
            hidden = IndexSet(snapshots.indices.filter { fixedHiddenIds.contains(snapshots[$0].id) })
        } else if selectionManager.hidesCompletedItems {
            hidden = TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: indentLevels) {
                snapshots[$0].isCompleted
            }
        } else {
            hidden = IndexSet()
        }
        guard !hidden.contains(currentIndex) else { return nil }
        let movingRange = TodoHierarchyBlockEngine.blockRange(startingAt: currentIndex, indentLevels: indentLevels)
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
        if snapshots.indices.contains(targetInsertIndex), let last = movedSnapshots.last,
           let adjusted = adjustedNeighbor(snapshots[targetInsertIndex], at: indentLevels[targetInsertIndex], after: last) {
            remainingSnapshots[adjustedInsertIndex] = adjusted
        }
        return (remainingSnapshots + movedSnapshots).sorted { $0.sortOrder < $1.sortOrder }
    }

    // 新前驱可能让紧随其后的跳级行多缩进一级。上下移动和拖放都只修正会换父项的邻行。
    private func adjustedNeighbor(
        _ next: TodoItemSnapshot,
        at level: Int,
        after last: TodoItemSnapshot
    ) -> TodoItemSnapshot? {
        guard next.indentLevel > level, last.indentLevel >= level else { return nil }
        return next.replacing(indentLevel: level)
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
            return TodoHierarchyBlockEngine.blockRange(startingAt: nextBlockStart, indentLevels: indentLevels).upperBound
        }
    }
}
