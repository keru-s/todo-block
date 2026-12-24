import Foundation

enum TodoParentChildGroupMoveDirection: Equatable { case up, down }

enum TodoParentChildGroupMoveIntent: Equatable {
    case step(itemId: UUID, direction: TodoParentChildGroupMoveDirection)
    case moveSelectedGroups(direction: TodoParentChildGroupMoveDirection)
    case place(draggedItemId: UUID, destination: TodoDropDestination, insertionIndex: Int, indentLevel: Int)
    case placeInSidebar(draggedItemId: UUID, destination: SidebarDestination)
}

@MainActor final class TodoParentChildGroupMoveModule {
    private let store: TodoStore
    private let selectionManager: SelectionManager

    init(store: TodoStore, selectionManager: SelectionManager) {
        self.store = store
        self.selectionManager = selectionManager
    }

    func availability(for intent: TodoParentChildGroupMoveIntent) -> TodoListCommandAvailability { prepare(intent).availability }

    private enum Preparation {
        case stale, unchanged, ready(MovementPlan)

        var availability: TodoListCommandAvailability {
            switch self {
            case .stale: .unavailable(.itemNoLongerAvailable)
            case .unchanged: .unavailable(nil)
            case .ready: .available
            }
        }
    }

    private func prepare(_ intent: TodoParentChildGroupMoveIntent) -> Preparation {
        switch intent {
        case .step(let id, let direction):
            guard let item = store.todoItemsCache[id] else { return .stale }
            guard
                let moves = plannedTransitions(
                    direction: direction, rootIds: [id], items: store.snapshots(in: store.destination(for: item)))
            else { return .unchanged }
            return .ready(
                MovementPlan(
                    itemTransitions: moves, selectionAfter: .init(focusing: id, cursorPosition: selectionManager.cursorPosition),
                    attention: .item(id)))
        case .moveSelectedGroups(let direction):
            let selection = selectionManager.state
            var ids = selection.selectedItemIds
            if ids.isEmpty, let focus = selection.focusedItemId { ids.insert(focus) }
            let items = ids.compactMap { store.todoItemsCache[$0] }
            guard items.count == ids.count else { return .stale }
            guard let moves = plannedSelectedGroupTransitions(direction: direction, items: items) else { return .unchanged }
            return .ready(
                MovementPlan(
                    itemTransitions: moves, selectionAfter: selection,
                    attention: selection.focusedItemId.map(TodoOperationAttention.item)))
        case let .place(id, destination, index, indent):
            guard store.todoItemsCache[id] != nil else { return .stale }
            guard let plan = plannedPlacement(id, in: destination, before: index, indent: indent) else { return .unchanged }
            return .ready(plan)
        case let .placeInSidebar(id, sidebar):
            let target: TodoDropDestination =
                switch sidebar {
                case .longTerm: .longTerm(isUrgent: false)
                case let .month(year, month): .scheduled(date: store.dropDate(year: year, month: month))
                }
            return prepare(.place(draggedItemId: id, destination: target, insertionIndex: 0, indentLevel: 0))
        }
    }

    @discardableResult func execute(_ intent: TodoParentChildGroupMoveIntent) -> TodoListActionResult {
        var result = prepare(intent)
        if case .ready = result {
            let previous = selectionManager.state
            selectionManager.activateHistoryContext()
            if previous != selectionManager.state { result = prepare(intent) }
        }
        switch result {
        case .stale: return .rejected(.itemNoLongerAvailable)
        case .unchanged: return .noChange
        case .ready(let plan):
            let operation = TodoOperationUnit(
                actionName: "移动", itemTransitions: plan.itemTransitions,
                selectionTransitions: [
                    .init(
                        historyContext: selectionManager.historyContext, before: selectionManager.state,
                        after: plan.selectionAfter)
                ], attention: plan.attention)
            return store.undoManager.perform(operation, store: store) ? .performed : .noChange
        }
    }

    private struct MovementPlan {
        let itemTransitions: [TodoItemTransition]
        let selectionAfter: TodoSelectionState
        let attention: TodoOperationAttention?
    }

    private struct PlacementContext {
        let source: [TodoItemSnapshot]
        let destination: [TodoItemSnapshot]
        let layout: TodoGroupDropLayout
    }

    private func placementContext(draggedItemId: UUID, destination: TodoDropDestination) -> PlacementContext? {
        guard let item = store.todoItemsCache[draggedItemId] else { return nil }
        let origin = store.destination(for: item)
        let source = store.snapshots(in: origin)
        let target = origin == destination.normalized ? source : store.snapshots(in: destination)
        guard
            let layout = TodoGroupDropLayout(
                draggedItemId: draggedItemId, selectedItemIds: selectionManager.selectedItemIds, source: source,
                destination: target, hidingCompleted: selectionManager.hidesCompletedItems)
        else { return nil }
        return PlacementContext(source: source, destination: target, layout: layout)
    }

    func dropLayout(draggedItemId: UUID, destination: TodoDropDestination) -> TodoGroupDropLayout? {
        placementContext(draggedItemId: draggedItemId, destination: destination)?.layout
    }

    private func plannedPlacement(_ id: UUID, in destination: TodoDropDestination, before index: Int, indent: Int)
        -> MovementPlan?
    {
        guard let context = placementContext(draggedItemId: id, destination: destination),
            let position = context.layout.position(before: index, indentLevel: indent)
        else { return nil }

        let target = context.layout.remainingIndices.map { context.destination[$0] }
        let snapshots = context.layout.sourceIndices.map { context.source[$0] }
        guard let first = snapshots.first, snapshots.count == position.indentLevels.count else { return nil }
        let order = TodoInsertionOrder(count: snapshots.count, at: position.index, in: target, by: \.sortOrder)
        let date: Date? = if case .scheduled(let day) = destination.normalized { day } else { nil }
        let moved = snapshots.enumerated().map { i, row in
            row.replacing(
                indentLevel: position.indentLevels[i], sortOrder: order.inserted[i],
                containerKindRaw: destination.containerKind.rawValue, dayDate: date)
        }
        var transitions = zip(snapshots, moved).compactMap { before, after -> TodoItemTransition? in
            before.matchesUserState(of: after) ? nil : .init(before: before, after: after)
        }
        guard !transitions.isEmpty || order.reindexed != nil else { return nil }
        let indices = order.reindexed != nil ? Array(target.indices) : (position.followingIndent == nil ? [] : [position.index])
        for i in indices {
            let before = target[i]
            var after = before.replacing(sortOrder: order.reindexed?[i])
            if i == position.index, let level = position.followingIndent, let last = moved.last {
                after = adjustedNeighbor(after, at: level, after: last) ?? after
            }
            if !before.matchesUserState(of: after) { transitions.append(.init(before: before, after: after)) }
        }
        let selectionAfter =
            context.layout.usesSelection
            ? selectionManager.state : TodoSelectionState(focusing: id, cursorPosition: selectionManager.cursorPosition)
        return MovementPlan(itemTransitions: transitions, selectionAfter: selectionAfter, attention: .item(first.id))
    }

    private func plannedSelectedGroupTransitions(direction: TodoParentChildGroupMoveDirection, items: [TodoItem])
        -> [TodoItemTransition]?
    {
        let selectedByDestination = Dictionary(grouping: items, by: store.destination(for:))
        var itemTransitions: [TodoItemTransition] = []

        for (destination, destinationSelection) in selectedByDestination {
            let currentItems = store.snapshots(in: destination)
            let rootIds = TodoHierarchyBlockEngine.selectedBlocks(
                rootedAt: Set(destinationSelection.map(\.id)), rows: currentItems.map { ($0.id, $0.indentLevel) }
            ).blocks.compactMap { $0.itemIds.first }
            guard rootIds.isEmpty == false,
                let destinationTransitions = plannedTransitions(direction: direction, rootIds: rootIds, items: currentItems)
            else { return nil }
            itemTransitions.append(contentsOf: destinationTransitions)
        }

        return itemTransitions.isEmpty ? nil : itemTransitions
    }

    private func plannedTransitions(
        direction: TodoParentChildGroupMoveDirection, rootIds: [UUID], items beforeSnapshots: [TodoItemSnapshot]
    ) -> [TodoItemTransition]? {
        let moveOrder = direction == .up ? rootIds : Array(rootIds.reversed())
        let roots = Set(rootIds)
        func plan(fixedHiddenIds: Set<UUID>? = nil) -> [TodoItemSnapshot]? {
            var working = beforeSnapshots
            for rootId in moveOrder {
                guard
                    let moved = plannedMove(
                        itemId: rootId, direction: direction, snapshots: working, fixedHiddenIds: fixedHiddenIds)
                else { return nil }
                working = moved
            }
            return working
        }

        guard var workingSnapshots = plan() else { return nil }
        if rootIds.count > 1 {
            func preservesOrder(_ rows: [TodoItemSnapshot]) -> Bool {
                rows.lazy.filter { roots.contains($0.id) }.map(\.id).elementsEqual(rootIds)
            }
            if !preservesOrder(workingSnapshots) {
                guard selectionManager.hidesCompletedItems else { return nil }
                let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(
                    beforeSnapshots.map(\.indentLevel), baseIndentLevel: 0)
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
            guard let after = afterById[before.id], before.matchesUserState(of: after) == false else { return nil }
            return TodoItemTransition(before: before, after: after)
        }
    }

    private func separateSelectedGroups(_ roots: Set<UUID>, in snapshots: inout [TodoItemSnapshot]) {
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(snapshots.map(\.indentLevel), baseIndentLevel: 0)
        var end = 0
        for start in snapshots.indices where start >= end && roots.contains(snapshots[start].id) {
            let range = TodoHierarchyBlockEngine.blockRange(startingAt: start, indentLevels: levels)
            end = range.upperBound
            guard range.dropFirst().contains(where: { roots.contains(snapshots[$0].id) }) else { continue }

            var reduction = 0
            for index in range {
                if roots.contains(snapshots[index].id) { reduction = levels[index] - levels[start] }
                snapshots[index] = snapshots[index].replacing(indentLevel: levels[index] - reduction)
            }
        }
    }

    private func plannedMove(
        itemId: UUID, direction: TodoParentChildGroupMoveDirection, snapshots: [TodoItemSnapshot], fixedHiddenIds: Set<UUID>?
    ) -> [TodoItemSnapshot]? {
        guard let currentIndex = snapshots.firstIndex(where: { $0.id == itemId }) else { return nil }
        let indentLevels = TodoHierarchyBlockEngine.normalizedIndentLevels(snapshots.map(\.indentLevel), baseIndentLevel: 0)
        let hidden: IndexSet
        if let fixedHiddenIds {
            hidden = IndexSet(snapshots.indices.filter { fixedHiddenIds.contains(snapshots[$0].id) })
        } else if selectionManager.hidesCompletedItems {
            hidden = TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: indentLevels) { snapshots[$0].isCompleted }
        } else {
            hidden = IndexSet()
        }
        guard !hidden.contains(currentIndex) else { return nil }
        let movingRange = TodoHierarchyBlockEngine.blockRange(startingAt: currentIndex, indentLevels: indentLevels)
        let rootIndentLevel = indentLevels[currentIndex]
        guard
            let targetInsertIndex = Self.stepInsertionIndex(
                direction: direction, movingRange: movingRange, indentLevels: indentLevels, hidden: hidden)
        else { return nil }

        let movingSnapshots = movingRange.map { snapshots[$0] }
        var remainingSnapshots = snapshots
        remainingSnapshots.removeSubrange(movingRange)
        let adjustedInsertIndex = targetInsertIndex <= currentIndex ? targetInsertIndex : targetInsertIndex - movingRange.count
        let order = TodoInsertionOrder(count: movingRange.count, at: adjustedInsertIndex, in: remainingSnapshots, by: \.sortOrder)
        if let keys = order.reindexed {
            for i in remainingSnapshots.indices { remainingSnapshots[i] = remainingSnapshots[i].replacing(sortOrder: keys[i]) }
        }

        let maximumRootLevel = targetInsertIndex == 0 ? 0 : indentLevels[targetInsertIndex - 1] + 1
        let hasSiblings = movingRange.dropFirst().contains { indentLevels[$0] <= indentLevels[$0 - 1] }
        let alignGroup = hasSiblings || hidden.intersects(integersIn: movingRange)
        let reduction = alignGroup ? max(0, rootIndentLevel - maximumRootLevel) : 0
        let movedSnapshots = movingSnapshots.enumerated().map { offset, snapshot in
            snapshot.replacing(
                indentLevel: indentLevels[movingRange.lowerBound + offset] - reduction, sortOrder: order.inserted[offset])
        }
        if snapshots.indices.contains(targetInsertIndex), let last = movedSnapshots.last,
            let adjusted = adjustedNeighbor(
                remainingSnapshots[adjustedInsertIndex], at: indentLevels[targetInsertIndex], after: last)
        {
            remainingSnapshots[adjustedInsertIndex] = adjusted
        }
        remainingSnapshots.insert(contentsOf: movedSnapshots, at: adjustedInsertIndex)
        return remainingSnapshots
    }

    private func adjustedNeighbor(_ next: TodoItemSnapshot, at level: Int, after last: TodoItemSnapshot) -> TodoItemSnapshot? {
        guard next.indentLevel > level, last.indentLevel >= level else { return nil }
        return next.replacing(indentLevel: level)
    }

    static func stepInsertionIndex(
        direction: TodoParentChildGroupMoveDirection, movingRange: Range<Int>, indentLevels: [Int], hidden: IndexSet
    ) -> Int? {
        let currentIndex = movingRange.lowerBound
        let rootIndentLevel = indentLevels[currentIndex]
        switch direction {
        case .up:
            guard let previous = (0..<currentIndex).last(where: { !hidden.contains($0) && indentLevels[$0] <= rootIndentLevel })
            else { return nil }
            var start = previous
            while start > 0, hidden.contains(start - 1) { start -= 1 }
            return (start..<previous).first { indentLevels[$0] < rootIndentLevel } ?? previous
        case .down:
            guard let nextBlockStart = (movingRange.upperBound..<indentLevels.count).first(where: { !hidden.contains($0) }) else {
                return nil
            }
            if rootIndentLevel > indentLevels[nextBlockStart] { return nextBlockStart + 1 }
            return TodoHierarchyBlockEngine.blockRange(startingAt: nextBlockStart, indentLevels: indentLevels).upperBound
        }
    }
}
