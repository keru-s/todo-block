//
//  TodoUndoManager.swift
//  todo block
//

import Foundation

enum TodoOperationValueTarget {
    case before
    case after
}

/// 当前入口能直接展示的历史结果范围。主窗口可以承接任意结果，菜单栏只承接今天。
enum TodoHistoryDisplayScope {
    case all
    case today(on: Date)
}

/// 历史已经完整应用后交给外层界面的事实描述。它不携带任何窗口、导航或滚动命令。
struct TodoHistoryApplicationResult {
    let destination: TodoDropDestination
    let itemId: UUID?
    let sourceHistoryContext: TodoSelectionHistoryContext?
    let sourceSelectionState: TodoSelectionState?
}

/// 历史应用是否成功与界面是否有明确定位目标是两件事：没有定位目标时仍不能把成功操作报成失败。
struct TodoHistoryExecutionResult {
    let presentationResult: TodoHistoryApplicationResult?
}

/// 一次完整操作希望用户在撤销或恢复后看到的主对象或列表。
enum TodoOperationAttention {
    case item(UUID)
    case destination(TodoDropDestination)
}

// MARK: - 操作单元

/// 一个待办在一个操作单元两端的完整用户状态。`nil` 表示该待办在该端不存在。
struct TodoItemTransition {
    let before: TodoItemSnapshot?
    let after: TodoItemSnapshot?

    var itemId: UUID? {
        before?.id ?? after?.id
    }

    var isValid: Bool {
        if let before, let after { return before.id == after.id }
        return itemId != nil
    }

    var changesUserState: Bool {
        switch (before, after) {
        case (nil, nil):
            false
        case let (before?, after?):
            before.matchesUserState(of: after) == false
        default:
            true
        }
    }

    func snapshot(for target: TodoOperationValueTarget) -> TodoItemSnapshot? {
        target == .before ? before : after
    }
}

/// 历史只记录可移植的选择值及其所属列表，不保留活的界面对象。
struct TodoSelectionTransition {
    let historyContext: TodoSelectionHistoryContext
    let before: TodoSelectionState
    let after: TodoSelectionState

    init(
        historyContext: TodoSelectionHistoryContext,
        before: TodoSelectionState,
        after: TodoSelectionState
    ) {
        self.historyContext = historyContext
        self.before = before
        self.after = after
    }

    init(
        selectionManager: SelectionManager,
        before: TodoSelectionState,
        after: TodoSelectionState
    ) {
        selectionManager.activateHistoryContext()
        self.init(
            historyContext: selectionManager.historyContext,
            before: before,
            after: after
        )
    }

    func state(for target: TodoOperationValueTarget) -> TodoSelectionState {
        target == .before ? before : after
    }

    func apply(for target: TodoOperationValueTarget) {
        SelectionManager.applyHistoryState(state(for: target), for: historyContext)
    }
}

/// 唯一进入正式历史的记录。规则模块只应计算这个单元，应用和登记由 `TodoUndoManager` 负责。
struct TodoOperationUnit {
    let actionName: String
    let itemTransitions: [TodoItemTransition]
    let daySectionTransitions: [TodoDaySectionTransition]
    let selectionTransitions: [TodoSelectionTransition]
    let attention: TodoOperationAttention?

    init(
        actionName: String,
        itemTransitions: [TodoItemTransition] = [],
        daySectionTransitions: [TodoDaySectionTransition] = [],
        selectionTransitions: [TodoSelectionTransition] = [],
        attention: TodoOperationAttention? = nil
    ) {
        self.actionName = actionName
        self.itemTransitions = itemTransitions.filter(\.changesUserState)
        self.daySectionTransitions = daySectionTransitions
        self.selectionTransitions = selectionTransitions
        self.attention = attention
    }

    var isEmpty: Bool {
        itemTransitions.isEmpty
    }

    var isValid: Bool {
        let ids = itemTransitions.compactMap(\.itemId)
        let dates = daySectionTransitions.map { Calendar.current.startOfDay(for: $0.date) }
        return itemTransitions.allSatisfy(\.isValid) && Set(ids).count == ids.count
            && Set(dates).count == dates.count
            && daySectionTransitions.allSatisfy(\.isValid)
    }

    func snapshots(for target: TodoOperationValueTarget) -> [TodoItemSnapshot] {
        itemTransitions.compactMap { $0.snapshot(for: target) }
    }

    func recordingDaySections(_ transitions: [TodoDaySectionTransition]) -> TodoOperationUnit {
        TodoOperationUnit(
            actionName: actionName,
            itemTransitions: itemTransitions,
            daySectionTransitions: transitions,
            selectionTransitions: selectionTransitions,
            attention: attention
        )
    }
}

// MARK: - TodoItem 快照

struct TodoItemSnapshot {
    let id: UUID
    let title: String
    let isCompleted: Bool
    let indentLevel: Int
    let sortOrder: Double
    let containerKindRaw: String
    let dayDate: Date
    let createdAt: Date
    let updatedAt: Date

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
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        indentLevel: Int,
        sortOrder: Double,
        containerKindRaw: String,
        dayDate: Date,
        createdAt: Date = .now,
        updatedAt: Date = .now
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

    func matchesUserState(of item: TodoItem) -> Bool {
        item.id == id
            && item.title == title
            && item.isCompleted == isCompleted
            && item.indentLevel == indentLevel
            && item.sortOrder == sortOrder
            && item.containerKindRaw == containerKindRaw
            && item.dayDate == dayDate
            && item.createdAt == createdAt
    }

    func matchesUserState(of snapshot: TodoItemSnapshot) -> Bool {
        snapshot.id == id
            && snapshot.title == title
            && snapshot.isCompleted == isCompleted
            && snapshot.indentLevel == indentLevel
            && snapshot.sortOrder == sortOrder
            && snapshot.containerKindRaw == containerKindRaw
            && snapshot.dayDate == dayDate
            && snapshot.createdAt == createdAt
    }

    func replacing(
        title: String? = nil,
        isCompleted: Bool? = nil,
        indentLevel: Int? = nil,
        sortOrder: Double? = nil,
        containerKindRaw: String? = nil,
        dayDate: Date? = nil
    ) -> TodoItemSnapshot {
        TodoItemSnapshot(
            id: id,
            title: title ?? self.title,
            isCompleted: isCompleted ?? self.isCompleted,
            indentLevel: indentLevel ?? self.indentLevel,
            sortOrder: sortOrder ?? self.sortOrder,
            containerKindRaw: containerKindRaw ?? self.containerKindRaw,
            dayDate: dayDate ?? self.dayDate,
            createdAt: createdAt,
            updatedAt: .now
        )
    }
}

// MARK: - 统一操作历史

@MainActor
@Observable
final class TodoUndoManager {
    private let maxUndoSteps = 50
    private var undoHistory: [TodoOperationUnit] = []
    private var redoHistory: [TodoOperationUnit] = []

    var canUndo: Bool {
        return undoHistory.isEmpty == false
    }

    var canRedo: Bool {
        return redoHistory.isEmpty == false
    }

    func canUndo(displayScope: TodoHistoryDisplayScope) -> Bool {
        guard let unit = undoHistory.last else { return false }
        return displayScope.canDisplay(unit)
    }

    func canRedo(displayScope: TodoHistoryDisplayScope) -> Bool {
        guard let unit = redoHistory.last else { return false }
        return displayScope.canDisplay(unit)
    }

    var undoActionName: String {
        return undoHistory.last?.actionName ?? ""
    }

    @discardableResult
    func perform(_ unit: TodoOperationUnit, store: TodoStore) -> Bool {
        store.flushPendingTextEdit()
        guard unit.isEmpty == false, unit.isValid else { return false }
        guard canApply(unit, target: .after, store: store) else { return false }
        let affectedDates = unit.daySectionTransitions.isEmpty ? changedScheduledDates(in: unit) : []
        let previous = affectedDates.compactMap { date -> (Date, TodoDaySectionSnapshot?, Bool)? in
            let empty = !store.hasItems(on: date)
            // 仅向非空分组添加时，分组不能消失，补建的旧分组也不应随新行撤销。
            if !empty && unit.itemTransitions.allSatisfy({ $0.before == nil }) { return nil }
            return (date, store.daySection(on: date).map(TodoDaySectionSnapshot.init), empty)
        }
        guard apply(unit, target: .after, store: store) else { return false }
        let sectionChanges = previous.compactMap { date, before, wasEmpty -> TodoDaySectionTransition? in
            let after = store.daySection(on: date).map(TodoDaySectionSnapshot.init)
            // 旧库可能先有待办、后补分组。撤销插入时仍需保留其他待办的分组。
            guard (wasEmpty && after != nil) || (before != nil && after == nil)
            else { return nil }
            return TodoDaySectionTransition(date: date, before: before, after: after)
        }
        appendNewHistory(sectionChanges.isEmpty ? unit : unit.recordingDaySections(sectionChanges))
        store.scheduleSave()
        return true
    }

    func applyTextEdit(
        _ event: TodoTextEditEvent, to item: TodoItem, selection: SelectionManager,
        startingSegment: Bool, store: TodoStore
    ) -> Bool {
        guard store.todoItemsCache[item.id] === item,
              item.title == event.beforeText, event.beforeText != event.afterText else { return false }
        if startingSegment { store.flushPendingTextEdit() }
        item.title = event.afterText
        item.updatedAt = .now
        selection.recordTextEdit(itemId: item.id, selection: event.afterSelection)
        store.scheduleSave()
        return true
    }

    /// 仅用于连续文字输入这类已即时呈现的变化：当前状态必须已经等于 `after`。
    @discardableResult
    func recordApplied(_ unit: TodoOperationUnit, store: TodoStore) -> Bool {
        guard unit.isEmpty == false, unit.isValid else { return false }
        guard canApply(unit, target: .before, store: store) else { return false }
        appendNewHistory(unit)
        store.scheduleSave()
        return true
    }

    @discardableResult
    func undo() -> Bool {
        undo(displayScope: .all, store: .shared) != nil
    }

    /// 在同一次历史栈检查和应用中确认当前入口能展示下一步，不能展示时绝不越过它。
    @discardableResult
    func undo(
        displayScope: TodoHistoryDisplayScope,
        store: TodoStore
    ) -> TodoHistoryExecutionResult? {
        traverse(.before, scope: displayScope, store: store)
    }

    @discardableResult
    func redo() -> Bool {
        redo(displayScope: .all, store: .shared) != nil
    }

    /// 与撤销使用完全相同的展示范围规则，避免菜单栏恢复时跳过中间步骤。
    @discardableResult
    func redo(
        displayScope: TodoHistoryDisplayScope,
        store: TodoStore
    ) -> TodoHistoryExecutionResult? {
        traverse(.after, scope: displayScope, store: store)
    }

    private func traverse(
        _ target: TodoOperationValueTarget, scope: TodoHistoryDisplayScope, store: TodoStore
    ) -> TodoHistoryExecutionResult? {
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
        if undoHistory.count > maxUndoSteps {
            undoHistory.removeFirst(undoHistory.count - maxUndoSteps)
        }
        redoHistory.removeAll()
    }

    private func changedScheduledDates(in unit: TodoOperationUnit) -> Set<Date> {
        func scheduledDate(_ snapshot: TodoItemSnapshot?) -> Date? {
            guard let snapshot,
                  (TodoContainerKind(rawValue: snapshot.containerKindRaw) ?? .scheduled) == .scheduled
            else { return nil }
            return Calendar.current.startOfDay(for: snapshot.dayDate)
        }
        var dates = Set<Date>()
        for transition in unit.itemTransitions {
            if let a = transition.before, let b = transition.after,
               a.dayDate == b.dayDate, a.containerKindRaw == b.containerKindRaw { continue }
            let before = scheduledDate(transition.before)
            let after = scheduledDate(transition.after)
            guard before != after else { continue }
            if let before { dates.insert(before) }
            if let after { dates.insert(after) }
        }
        return dates
    }

    private func canApply(
        _ unit: TodoOperationUnit,
        target: TodoOperationValueTarget,
        store: TodoStore
    ) -> Bool {
        let sourceTarget: TodoOperationValueTarget = target == .before ? .after : .before
        if !unit.daySectionTransitions.isEmpty {
            let itemIds = Set(unit.itemTransitions.compactMap(\.itemId))
            guard unit.daySectionTransitions.allSatisfy({ transition in
                let current = store.daySection(on: transition.date).map(TodoDaySectionSnapshot.init)
                let expected = transition.snapshot(for: sourceTarget)
                let items = store.items(for: transition.date)
                // 添加今日待办可在历史之外建立空白分组，它不会占用待恢复的日期。
                if expected == nil, items.isEmpty { return true }
                return current == expected && items.allSatisfy { itemIds.contains($0.id) }
            }) else { return false }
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

    private func apply(
        _ unit: TodoOperationUnit,
        target: TodoOperationValueTarget,
        store: TodoStore
    ) -> Bool {
        let sourceTarget: TodoOperationValueTarget = target == .before ? .after : .before
        var createSnapshots: [TodoItemSnapshot] = []
        var updateSnapshots: [TodoItemSnapshot] = []
        var deleted: [TodoItem] = []
        for change in unit.itemTransitions {
            switch (change.snapshot(for: sourceTarget), change.snapshot(for: target)) {
            case (nil, let after?): createSnapshots.append(after)
            case (_?, let after?): updateSnapshots.append(after)
            case (let before?, nil):
                guard let item = store.todoItemsCache[before.id] else { return false }
                deleted.append(item)
            case (nil, nil): return false
            }
        }

        // `canApply` 已完整验证全部前态；以下三个存储调用在此前提下不会留下半个操作。
        guard store.restoreItems(from: createSnapshots) else { return false }
        guard store.applyExistingItemSnapshots(
            updateSnapshots, explicitlyManagedDates: Set(unit.daySectionTransitions.map { Calendar.current.startOfDay(for: $0.date) })
        ) else { return false }
        store.deleteItemsForOperationApplication(deleted)
        store.applyDaySectionTransitions(unit.daySectionTransitions, target: target)
        store.refreshTrigger += 1
        unit.selectionTransitions.forEach { $0.apply(for: target) }
        return true
    }

    private func applicationResult(
        of unit: TodoOperationUnit,
        target: TodoOperationValueTarget,
        store: TodoStore
    ) -> TodoHistoryApplicationResult? {
        let sourceTransition = unit.selectionTransitions.last
        let sourceSelectionState = sourceTransition?.state(for: target)

        if let focusedItemId = sourceSelectionState?.focusedItemId,
           let focusedItem = store.todoItemsCache[focusedItemId] {
            return TodoHistoryApplicationResult(
                destination: store.destination(for: focusedItem),
                itemId: focusedItem.id,
                sourceHistoryContext: sourceTransition?.historyContext,
                sourceSelectionState: sourceSelectionState
            )
        }

        if let attentionResult = applicationResult(
            for: unit.attention,
            in: unit,
            target: target,
            store: store
        ) {
            return TodoHistoryApplicationResult(
                destination: attentionResult.destination,
                itemId: attentionResult.itemId,
                sourceHistoryContext: sourceTransition?.historyContext,
                sourceSelectionState: sourceSelectionState
            )
        }

        let targetSnapshots = unit.snapshots(for: target)
        let fallbackSnapshots = unit.snapshots(
            for: target == .before ? .after : .before
        )
        let resultDestination = uniqueDestination(
            for: targetSnapshots.isEmpty ? fallbackSnapshots : targetSnapshots
        )
        guard let resultDestination else { return nil }
        return TodoHistoryApplicationResult(
            destination: resultDestination,
            itemId: nil,
            sourceHistoryContext: sourceTransition?.historyContext,
            sourceSelectionState: sourceSelectionState
        )
    }

    private func uniqueDestination(
        for snapshots: [TodoItemSnapshot]
    ) -> TodoDropDestination? {
        guard let firstSnapshot = snapshots.first else { return nil }
        let firstDestination = destination(for: firstSnapshot)
        guard snapshots.dropFirst().allSatisfy({
            destination(for: $0).normalized == firstDestination.normalized
        }) else { return nil }
        return firstDestination
    }

    private func applicationResult(
        for attention: TodoOperationAttention?,
        in unit: TodoOperationUnit,
        target: TodoOperationValueTarget,
        store: TodoStore
    ) -> (destination: TodoDropDestination, itemId: UUID?)? {
        guard let attention else { return nil }
        switch attention {
        case .destination(let destination):
            return (destination.normalized, nil)
        case .item(let itemId):
            if let item = store.todoItemsCache[itemId] {
                return (store.destination(for: item), item.id)
            }
            let preferred = unit.snapshots(for: target).filter { $0.id == itemId }
            let oppositeTarget: TodoOperationValueTarget = target == .before ? .after : .before
            let snapshots = preferred.isEmpty
                ? unit.snapshots(for: oppositeTarget).filter { $0.id == itemId }
                : preferred
            guard let snapshot = snapshots.first else { return nil }
            return (destination(for: snapshot), nil)
        }
    }

    private func destination(for snapshot: TodoItemSnapshot) -> TodoDropDestination {
        TodoDropDestination(kind: TodoContainerKind(rawValue: snapshot.containerKindRaw) ?? .scheduled,
                            date: snapshot.dayDate)
    }
}

private extension TodoHistoryDisplayScope {
    func canDisplay(_ unit: TodoOperationUnit) -> Bool {
        switch self {
        case .all:
            true
        case .today(let date):
            unit.itemTransitions.contains { transition in
                [transition.before, transition.after].contains(where: { snapshot in
                    guard let snapshot,
                          (TodoContainerKind(rawValue: snapshot.containerKindRaw) ?? .scheduled) == .scheduled
                    else { return false }
                    return Calendar.current.isDate(snapshot.dayDate, inSameDayAs: date)
                })
            }
        }
    }
}
