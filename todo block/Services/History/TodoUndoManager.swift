import Foundation

enum TodoOperationValueTarget { case before, after }

enum TodoHistoryDisplayScope {
    case all
    case today(on: Date)
}

struct TodoHistoryApplicationResult {
    let destination: TodoDropDestination
    let itemId: UUID?
    let sourceHistoryContext: TodoSelectionHistoryContext?
    let sourceSelectionState: TodoSelectionState?
}

struct TodoHistoryExecutionResult { let presentationResult: TodoHistoryApplicationResult? }

enum TodoOperationAttention {
    case item(UUID)
    case destination(TodoDropDestination)
}

struct TodoItemTransition {
    let before, after: TodoItemSnapshot?

    var itemId: UUID? { before?.id ?? after?.id }

    var isValid: Bool {
        if let before, let after { return before.id == after.id }
        return itemId != nil
    }

    var changesUserState: Bool {
        switch (before, after) {
        case (nil, nil): false
        case let (before?, after?): before.matchesUserState(of: after) == false
        default: true
        }
    }

    func snapshot(for target: TodoOperationValueTarget) -> TodoItemSnapshot? { target == .before ? before : after }
}

struct TodoSelectionTransition {
    let historyContext: TodoSelectionHistoryContext
    let before, after: TodoSelectionState
}

extension TodoSelectionTransition {
    init(selectionManager: SelectionManager, before: TodoSelectionState, after: TodoSelectionState) {
        selectionManager.activateHistoryContext()
        self.init(historyContext: selectionManager.historyContext, before: before, after: after)
    }

    func state(for target: TodoOperationValueTarget) -> TodoSelectionState { target == .before ? before : after }

    func apply(for target: TodoOperationValueTarget) {
        SelectionManager.applyHistoryState(state(for: target), for: historyContext)
    }
}

struct TodoOperationUnit {
    let actionName: String
    let itemTransitions: [TodoItemTransition]
    let daySectionTransitions: [TodoDaySectionTransition]
    let selectionTransitions: [TodoSelectionTransition]
    let attention: TodoOperationAttention?

    init(
        actionName: String, itemTransitions: [TodoItemTransition] = [], daySectionTransitions: [TodoDaySectionTransition] = [],
        selectionTransitions: [TodoSelectionTransition] = [], attention: TodoOperationAttention? = nil
    ) {
        self.actionName = actionName
        self.itemTransitions = itemTransitions.filter(\.changesUserState)
        self.daySectionTransitions = daySectionTransitions
        self.selectionTransitions = selectionTransitions
        self.attention = attention
    }

    var isEmpty: Bool { itemTransitions.isEmpty }

    var isValid: Bool {
        if itemTransitions.count == 1 && daySectionTransitions.isEmpty { return itemTransitions[0].isValid }
        let ids = itemTransitions.compactMap(\.itemId)
        let dates = daySectionTransitions.map { Calendar.current.startOfDay(for: $0.date) }
        return itemTransitions.allSatisfy(\.isValid) && Set(ids).count == ids.count && Set(dates).count == dates.count
            && daySectionTransitions.allSatisfy(\.isValid)
    }

    func snapshots(for target: TodoOperationValueTarget) -> [TodoItemSnapshot] {
        itemTransitions.compactMap { $0.snapshot(for: target) }
    }

    func recordingDaySections(_ transitions: [TodoDaySectionTransition]) -> TodoOperationUnit {
        TodoOperationUnit(
            actionName: actionName, itemTransitions: itemTransitions, daySectionTransitions: transitions,
            selectionTransitions: selectionTransitions, attention: attention)
    }
}

struct TodoItemSnapshot {
    let id: UUID
    let createdAt: Date
    let title: String
    let isCompleted: Bool
    let indentLevel: Int
    let sortOrder: Double
    let containerKindRaw: String
    let dayDate, updatedAt: Date

    init(from item: TodoItem) {
        id = item.id
        title = item.title
        isCompleted = item.isCompleted
        indentLevel = item.indentLevel
        sortOrder = item.sortOrder
        containerKindRaw = item.containerKindRaw
        dayDate = item.dayDate
        createdAt = item.createdAt
        updatedAt = item.updatedAt
    }

    init(
        id: UUID = UUID(), title: String, isCompleted: Bool = false, indentLevel: Int, sortOrder: Double,
        containerKindRaw: String, dayDate: Date, createdAt: Date = .now, updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.indentLevel = indentLevel
        self.sortOrder = sortOrder
        self.containerKindRaw = containerKindRaw
        self.dayDate = Calendar.current.startOfDay(for: dayDate)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var kind: TodoContainerKind { TodoContainerKind(rawValue: containerKindRaw) ?? .scheduled }
    var scheduledDate: Date? { kind == .scheduled ? Calendar.current.startOfDay(for: dayDate) : nil }

    func matchesUserState(of item: TodoItem) -> Bool { matchesUserState(of: TodoItemSnapshot(from: item)) }

    func matchesUserState(of snapshot: TodoItemSnapshot) -> Bool {
        snapshot.id == id && snapshot.title == title && snapshot.isCompleted == isCompleted && snapshot.indentLevel == indentLevel
            && snapshot.sortOrder == sortOrder && snapshot.containerKindRaw == containerKindRaw && snapshot.dayDate == dayDate
            && snapshot.createdAt == createdAt
    }

    func replacing(
        title: String? = nil, isCompleted: Bool? = nil, indentLevel: Int? = nil, sortOrder: Double? = nil,
        containerKindRaw: String? = nil, dayDate: Date? = nil
    ) -> TodoItemSnapshot {
        TodoItemSnapshot(
            copying: self, title: title ?? self.title, isCompleted: isCompleted ?? self.isCompleted,
            indentLevel: indentLevel ?? self.indentLevel, sortOrder: sortOrder ?? self.sortOrder,
            containerKindRaw: containerKindRaw ?? self.containerKindRaw,
            dayDate: dayDate.map { Calendar.current.startOfDay(for: $0) } ?? self.dayDate)
    }

    private init(
        copying original: Self, title: String, isCompleted: Bool, indentLevel: Int, sortOrder: Double,
        containerKindRaw: String, dayDate: Date
    ) {
        id = original.id
        createdAt = original.createdAt
        updatedAt = .now
        self.title = title
        self.isCompleted = isCompleted
        self.indentLevel = indentLevel
        self.sortOrder = sortOrder
        self.containerKindRaw = containerKindRaw
        self.dayDate = dayDate
    }
}

@MainActor @Observable final class TodoUndoManager {
    private let maxUndoSteps = 50
    private var undoHistory: [TodoOperationUnit] = []
    private var redoHistory: [TodoOperationUnit] = []

    var canUndo: Bool { return undoHistory.isEmpty == false }

    var canRedo: Bool { return redoHistory.isEmpty == false }

    func canUndo(displayScope: TodoHistoryDisplayScope) -> Bool {
        guard let unit = undoHistory.last else { return false }
        return displayScope.canDisplay(unit)
    }

    func canRedo(displayScope: TodoHistoryDisplayScope) -> Bool {
        guard let unit = redoHistory.last else { return false }
        return displayScope.canDisplay(unit)
    }

    var undoActionName: String { return undoHistory.last?.actionName ?? "" }

    @discardableResult func perform(_ unit: TodoOperationUnit, store: TodoStore) -> Bool {
        store.flushPendingTextEdit()
        guard unit.isEmpty == false, unit.isValid else { return false }
        guard canApply(unit, target: .after, store: store) else { return false }
        let affectedDates = unit.daySectionTransitions.isEmpty ? changedScheduledDates(in: unit) : []
        let previous = affectedDates.compactMap { date -> (Date, TodoDaySectionSnapshot?, Bool)? in
            let empty = !store.hasItems(on: date)
            if !empty && unit.itemTransitions.allSatisfy({ $0.before == nil }) { return nil }
            return (date, store.daySection(on: date).map(TodoDaySectionSnapshot.init), empty)
        }
        guard apply(unit, target: .after, store: store) else { return false }
        let sectionChanges = previous.compactMap { date, before, wasEmpty -> TodoDaySectionTransition? in
            let after = store.daySection(on: date).map(TodoDaySectionSnapshot.init)
            guard (wasEmpty && after != nil) || (before != nil && after == nil) else { return nil }
            return TodoDaySectionTransition(date: date, before: before, after: after)
        }
        appendNewHistory(sectionChanges.isEmpty ? unit : unit.recordingDaySections(sectionChanges))
        store.scheduleSave()
        return true
    }

    func applyTextEdit(
        _ event: TodoTextEditEvent, to item: TodoItem, selection: SelectionManager, startingSegment: Bool, store: TodoStore
    ) -> Bool {
        guard store.todoItemsCache[item.id] === item, item.title == event.beforeText, event.beforeText != event.afterText else {
            return false
        }
        if startingSegment { store.flushPendingTextEdit() }
        item.title = event.afterText
        item.updatedAt = .now
        selection.recordTextEdit(itemId: item.id, selection: event.afterSelection)
        store.scheduleSave()
        return true
    }

    @discardableResult func recordApplied(_ unit: TodoOperationUnit, store: TodoStore) -> Bool {
        guard unit.isEmpty == false, unit.isValid else { return false }
        guard canApply(unit, target: .before, store: store) else { return false }
        appendNewHistory(unit)
        store.scheduleSave()
        return true
    }

    @discardableResult func undo() -> Bool { undo(displayScope: .all, store: .shared) != nil }

    @discardableResult func undo(displayScope: TodoHistoryDisplayScope, store: TodoStore) -> TodoHistoryExecutionResult? {
        traverse(.before, scope: displayScope, store: store)
    }

    @discardableResult func redo() -> Bool { redo(displayScope: .all, store: .shared) != nil }

    @discardableResult func redo(displayScope: TodoHistoryDisplayScope, store: TodoStore) -> TodoHistoryExecutionResult? {
        traverse(.after, scope: displayScope, store: store)
    }

    private func traverse(_ target: TodoOperationValueTarget, scope: TodoHistoryDisplayScope, store: TodoStore)
        -> TodoHistoryExecutionResult?
    {
        while let unit = target == .before ? undoHistory.last : redoHistory.last {
            guard scope.canDisplay(unit) else { return nil }
            if target == .before { undoHistory.removeLast() } else { redoHistory.removeLast() }
            guard canApply(unit, target: target, store: store), apply(unit, target: target, store: store) else { continue }
            if target == .before { redoHistory.append(unit) } else { undoHistory.append(unit) }
            store.scheduleSave()
            return TodoHistoryExecutionResult(presentationResult: applicationResult(of: unit, target: target, store: store))
        }
        return nil
    }

    func clear() {
        undoHistory.removeAll()
        redoHistory.removeAll()
        SelectionManager.clearDeferredHistoryStates()
    }

    private func appendNewHistory(_ unit: TodoOperationUnit) {
        undoHistory.append(unit)
        if undoHistory.count > maxUndoSteps { undoHistory.removeFirst(undoHistory.count - maxUndoSteps) }
        redoHistory.removeAll()
    }

    private func changedScheduledDates(in unit: TodoOperationUnit) -> Set<Date> {
        var dates = Set<Date>()
        for transition in unit.itemTransitions {
            if let a = transition.before, let b = transition.after, a.dayDate == b.dayDate,
                a.containerKindRaw == b.containerKindRaw
            {
                continue
            }
            let before = transition.before?.scheduledDate
            let after = transition.after?.scheduledDate
            guard before != after else { continue }
            if let before { dates.insert(before) }
            if let after { dates.insert(after) }
        }
        return dates
    }

    private func canApply(_ unit: TodoOperationUnit, target: TodoOperationValueTarget, store: TodoStore) -> Bool {
        let sourceTarget: TodoOperationValueTarget = target == .before ? .after : .before
        if !unit.daySectionTransitions.isEmpty {
            let itemIds = Set(unit.itemTransitions.compactMap(\.itemId))
            guard
                unit.daySectionTransitions.allSatisfy({ transition in
                    let current = store.daySection(on: transition.date).map(TodoDaySectionSnapshot.init)
                    let expected = transition.snapshot(for: sourceTarget)
                    let items = store.items(for: transition.date)
                    if expected == nil, items.isEmpty { return true }
                    return current == expected && items.allSatisfy { itemIds.contains($0.id) }
                })
            else { return false }
        }
        return unit.itemTransitions.allSatisfy { transition in
            switch transition.snapshot(for: sourceTarget) {
            case let snapshot?:
                guard let item = store.todoItemsCache[snapshot.id] else { return false }
                return snapshot.matchesUserState(of: item)
            case nil:
                guard let itemId = transition.itemId else { return false }
                return store.todoItemsCache[itemId] == nil
            }
        }
    }

    private func apply(_ unit: TodoOperationUnit, target: TodoOperationValueTarget, store: TodoStore) -> Bool {
        let sourceTarget: TodoOperationValueTarget = target == .before ? .after : .before
        var createSnapshots: [TodoItemSnapshot] = []
        var updates: [(before: TodoItemSnapshot, after: TodoItemSnapshot)] = []
        var deleted: [TodoItem] = []
        for change in unit.itemTransitions {
            switch (change.snapshot(for: sourceTarget), change.snapshot(for: target)) {
            case (nil, let after?): createSnapshots.append(after)
            case let (before?, after?): updates.append((before, after))
            case (let before?, nil):
                guard let item = store.todoItemsCache[before.id] else { return false }
                deleted.append(item)
            case (nil, nil): return false
            }
        }

        guard
            store.restoreItems(
                from: createSnapshots, restoring: unit.daySectionTransitions.compactMap { $0.snapshot(for: target) })
        else { return false }
        guard
            store.applyExistingItemSnapshots(
                updates, explicitlyManagedDates: Set(unit.daySectionTransitions.map { Calendar.current.startOfDay(for: $0.date) })
            )
        else { return false }
        store.deleteItemsForOperationApplication(deleted)
        store.applyDaySectionTransitions(unit.daySectionTransitions, target: target)
        store.refreshTrigger += 1
        unit.selectionTransitions.forEach { $0.apply(for: target) }
        return true
    }

    private func applicationResult(of unit: TodoOperationUnit, target: TodoOperationValueTarget, store: TodoStore)
        -> TodoHistoryApplicationResult?
    {
        let source = unit.selectionTransitions.last
        let state = source?.state(for: target)
        @MainActor func result(_ destination: TodoDropDestination, _ id: UUID? = nil) -> TodoHistoryApplicationResult {
            .init(destination: destination, itemId: id, sourceHistoryContext: source?.historyContext, sourceSelectionState: state)
        }
        if let id = state?.focusedItemId, let item = store.todoItemsCache[id] { return result(store.destination(for: item), id) }
        let other: TodoOperationValueTarget = target == .before ? .after : .before
        switch unit.attention {
        case .destination(let destination): return result(destination.normalized)
        case .item(let id):
            if let item = store.todoItemsCache[id] { return result(store.destination(for: item), id) }
            if let change = unit.itemTransitions.first(where: { $0.itemId == id }),
                let snapshot = change.snapshot(for: target) ?? change.snapshot(for: other)
            {
                return result(destination(for: snapshot))
            }
        case nil: break
        }
        var snapshots = unit.snapshots(for: target)
        if snapshots.isEmpty { snapshots = unit.snapshots(for: other) }
        guard let first = snapshots.first else { return nil }
        let list = destination(for: first)
        return snapshots.dropFirst().allSatisfy { destination(for: $0) == list } ? result(list) : nil
    }

    private func destination(for snapshot: TodoItemSnapshot) -> TodoDropDestination {
        TodoDropDestination(kind: snapshot.kind, date: snapshot.dayDate)
    }
}

private extension TodoHistoryDisplayScope {
    func canDisplay(_ unit: TodoOperationUnit) -> Bool {
        switch self {
        case .all: true
        case .today(let date):
            unit.itemTransitions.contains { transition in
                [transition.before, transition.after].contains(where: { snapshot in
                    guard let snapshot, (snapshot.kind) == .scheduled else { return false }
                    return Calendar.current.isDate(snapshot.dayDate, inSameDayAs: date)
                })
            }
        }
    }
}
