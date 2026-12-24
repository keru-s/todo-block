import Foundation
import OSLog
import SwiftData

extension TodoStore {
    /// 创建新的待办事项
    func createItem(
        title: String = "", isCompleted: Bool = false, dayDate: Date, afterItem: TodoItem? = nil, indentLevel: Int = 0,
        containerKind: TodoContainerKind = .scheduled, insertAtBeginning: Bool = false, selectionManager: SelectionManager? = nil
    ) -> TodoItem {
        guard
            let newItem = insert(
                title: title, completed: isCompleted, day: dayDate, kind: containerKind, indent: indentLevel, anchor: afterItem,
                atStart: insertAtBeginning, manager: selectionManager)
        else { preconditionFailure("创建待办的统一操作未能应用") }
        return newItem
    }

    @discardableResult func createItemBefore(_ item: TodoItem, selectionManager: SelectionManager? = nil) -> TodoItem {
        guard
            let newItem = insert(
                day: item.dayDate, kind: item.containerKind, indent: item.indentLevel, anchor: item, before: true, atStart: true,
                manager: selectionManager)
        else { preconditionFailure("向上插入待办失败") }
        return newItem
    }

    @discardableResult func insertBelow(
        _ item: TodoItem, replacingTitle: String? = nil, beforeSelection: TodoTextSelection? = nil,
        selectionManager: SelectionManager
    ) -> TodoItem? {
        guard replacingTitle != item.title else { return nil }
        return insert(
            day: item.dayDate, kind: item.containerKind, indent: nil, anchor: item, replacingTitle: replacingTitle,
            manager: selectionManager, selection: beforeSelection)
    }

    @discardableResult func splitItem(
        _ item: TodoItem, newCurrentTitle: String, childTitle: String, selectionManager: SelectionManager? = nil
    ) -> TodoItem? {
        insert(
            title: childTitle, day: item.dayDate, kind: item.containerKind,
            indent: min(item.indentLevel + 1, TodoItem.maxIndentLevel), anchor: item, replacingTitle: newCurrentTitle,
            manager: selectionManager, action: "拆分")
    }

    private func insert(
        title: String = "", completed: Bool = false, day: Date, kind: TodoContainerKind, indent: Int?, anchor: TodoItem?,
        before: Bool = false, atStart: Bool = false, replacingTitle: String? = nil, manager: SelectionManager?,
        selection: TodoTextSelection? = nil, action: String = "新建"
    ) -> TodoItem? {
        let rows = snapshots(in: .init(kind: kind, date: day))
        let anchorIndex = anchor.map(\.id).flatMap { id in rows.firstIndex { $0.id == id } }
        if replacingTitle != nil || indent == nil {
            guard let anchorIndex, todoItemsCache[rows[anchorIndex].id] === anchor else { return nil }
        }
        let index = anchorIndex.map { before ? $0 : $0 + 1 } ?? (atStart ? 0 : rows.count)
        let depth: Int
        if let indent {
            depth = indent
        } else {
            guard let anchorIndex else { return nil }
            let parent = rows[anchorIndex]
            // 回车紧邻父项插入时，跟随第一个子项。空行继续同级。
            let hasChildren =
                index < rows.count && rows[index].indentLevel > 0 && (replacingTitle != nil || !parent.title.isEmpty)
                && TodoHierarchyBlockEngine.normalizedIndentLevels(rows.map(\.indentLevel), baseIndentLevel: 0)[anchorIndex]
                    < rows[index].indentLevel
            depth = min(parent.indentLevel + (hasChildren ? 1 : 0), TodoItem.maxIndentLevel)
        }
        let order = TodoInsertionOrder(count: 1, at: index, in: rows, by: \.sortOrder)
        let snapshot = TodoItemSnapshot(
            title: title, isCompleted: completed, indentLevel: depth, sortOrder: order.inserted[0],
            containerKindRaw: kind.rawValue, dayDate: day)
        let adjustments = order.adjustments(in: rows, replacing: anchorIndex, title: replacingTitle)
        guard insertItems([snapshot], action: action, adjustments: adjustments, manager: manager, selection: selection) else {
            return nil
        }
        if manager?.isDragSelecting == true { manager?.endDragSelection() }
        return todoItemsCache[snapshot.id]
    }

    func insertItems(
        _ items: [TodoItemSnapshot], action: String, adjustments: [TodoItemTransition], manager: SelectionManager?,
        selection: TodoTextSelection? = nil, attention: TodoOperationAttention? = nil
    ) -> Bool {
        guard let last = items.last else { return false }
        var selections: [TodoSelectionTransition] = []
        if let manager {
            manager.activateHistoryContext()
            var previous = manager.state
            if let selection {
                previous.cursorPosition = selection.location
                previous.textSelectionLength = selection.length
                previous.focusesText = true
            }
            var next = TodoSelectionState(focusing: last.id)
            if items.count > 1 { next.selectedItemIds = Set(items.map(\.id)) }
            selections.append(.init(historyContext: manager.historyContext, before: previous, after: next))
        }
        return undoManager.perform(
            .init(
                actionName: action, itemTransitions: adjustments + items.map { .init(before: nil, after: $0) },
                selectionTransitions: selections, attention: attention), store: self)
    }

    /// 删除待办事项
    func deleteItem(_ item: TodoItem) {
        guard todoItemsCache[item.id] === item else { return }
        deleteItemsAsBatch([item])
    }

    func deleteItemsForOperationApplication(_ items: [TodoItem]) {
        var dates = Set<Date>()
        for item in items {
            if item.containerKind == .scheduled { dates.insert(item.dayDate) }
            uncache(item)
            modelContext?.delete(item)
        }
        for date in dates { cleanupSectionIfEmpty(scheduledDate: date) }
    }

    /// 批量删除若干 item，注册单步撤销（"批量删除"）。
    /// 与逐条 `deleteItem` 相比，撤销原子性更高：一次 Cmd+Z 即可恢复全部。
    /// SelectionManager.deleteSelectedItems 是主要调用方。
    @discardableResult func deleteItemsAsBatch(
        _ items: [TodoItem], selection: (Set<UUID>) -> TodoSelectionTransition? = { _ in nil }
    ) -> Bool {
        guard !items.isEmpty, items.allSatisfy({ todoItemsCache[$0.id] === $0 }) else { return false }
        let groups = Dictionary(grouping: items) { destination(for: $0).normalized }
        var removed = Set<UUID>()
        for (destination, roots) in groups {
            removed.formUnion(
                TodoHierarchyBlockEngine.itemIdsCoveredByBlocks(rootedAt: Set(roots.map(\.id)), in: self.items(in: destination)))
        }
        let snapshots = removed.compactMap { todoItemsCache[$0] }.map(TodoItemSnapshot.init)
        guard !snapshots.isEmpty, snapshots.count == removed.count else { return false }
        let operation = TodoOperationUnit(
            actionName: snapshots.count == 1 ? "删除" : "批量删除",
            itemTransitions: snapshots.map { TodoItemTransition(before: $0, after: nil) },
            selectionTransitions: selection(removed).map { [$0] } ?? [])
        return undoManager.perform(operation, store: self)
    }

    /// 一次恢复整组待办。写盘失败不会阻止已经完成的撤销；后续重试只保存最终状态。
    @discardableResult func restoreItems(from snapshots: [TodoItemSnapshot]) -> Bool {
        guard snapshots.isEmpty == false else { return true }
        // 只有同一身份的待删除记录会和 SwiftData 唯一键冲突。新行沿用合并保存。
        if snapshots.contains(where: { pendingDeletionIDs.contains($0.id) }), !flushPendingChangesSync() {
            return restoreItemsAfterFailedSave(
                existingSnapshots: todoItemsCache.values.map(TodoItemSnapshot.init(from:)), restoredSnapshots: snapshots)
        }
        guard snapshots.allSatisfy({ todoItemsCache[$0.id] == nil }) else { return false }

        for snapshot in snapshots {
            let restoredItem = snapshot.makeItem()

            if snapshot.kind == .scheduled { _ = ensureSectionMaterialized(for: snapshot.dayDate) }

            cache(restoredItem)
            modelContext?.insert(restoredItem)
        }
        return true
    }

    private func restoreItemsAfterFailedSave(existingSnapshots: [TodoItemSnapshot], restoredSnapshots: [TodoItemSnapshot]) -> Bool
    {
        guard let modelContext else { return false }

        var desiredSnapshots: [UUID: TodoItemSnapshot] = [:]
        for snapshot in existingSnapshots + restoredSnapshots { desiredSnapshots[snapshot.id] = snapshot }

        let insertedItemIds = Set(modelContext.insertedModelsArray.compactMap { ($0 as? TodoItem)?.id })
        let insertedSectionIds = Set(modelContext.insertedModelsArray.compactMap { ($0 as? DaySection)?.id })

        var persistedItems: [UUID: TodoItem]
        var persistedSections: [DaySection]
        do {
            persistedItems = Dictionary(
                uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<TodoItem>()).map { ($0.id, $0) })
            persistedSections = try modelContext.fetch(FetchDescriptor<DaySection>())
        } catch {
            Self.logger.error("restoreItemsAfterFailedSave preparation failed: \(error.localizedDescription, privacy: .public)")
            return false
        }

        // 尚未落盘的对象会被 rollback 移除，不能在之后复用；它们会根据上方快照重新插入。
        for itemId in insertedItemIds { persistedItems.removeValue(forKey: itemId) }
        persistedSections.removeAll { insertedSectionIds.contains($0.id) }

        // Fetch 会忽略待删除对象；把它们也带入重建清单，rollback 后复用原对象，
        // 从而既不会重复插入同一 UUID，也不会为同一天重复创建 DaySection。
        for item in modelContext.deletedModelsArray.compactMap({ $0 as? TodoItem })
        where insertedItemIds.contains(item.id) == false { persistedItems[item.id] = item }
        persistedSections.append(
            contentsOf: modelContext.deletedModelsArray.compactMap { section in
                guard let section = section as? DaySection, insertedSectionIds.contains(section.id) == false else { return nil }
                return section
            })

        // 先确认可以拿到重建所需的已确认对象，再回到已确认状态。这样读取失败时，
        // 用户眼前的内存修改完全不受影响；rollback 后也不再有任何可能失败的读取步骤。
        modelContext.rollback()

        var rebuiltItems: [UUID: TodoItem] = [:]
        for snapshot in desiredSnapshots.values {
            let item: TodoItem
            if let persistedItem = persistedItems[snapshot.id] {
                snapshot.apply(to: persistedItem)
                item = persistedItem
            } else {
                item = snapshot.makeItem()
                modelContext.insert(item)
            }
            rebuiltItems[item.id] = item
        }

        for item in persistedItems.values where desiredSnapshots[item.id] == nil { modelContext.delete(item) }

        let scheduledDates = Set(
            rebuiltItems.values.compactMap { item -> Date? in
                guard item.containerKind == .scheduled else { return nil }
                return Calendar.current.startOfDay(for: item.dayDate)
            })
        var rebuiltSections: [UUID: DaySection] = [:]
        var sectionDates = Set<Date>()
        for section in persistedSections {
            let date = Calendar.current.startOfDay(for: section.date)
            if scheduledDates.contains(date) {
                rebuiltSections[section.id] = section
                sectionDates.insert(date)
            } else {
                modelContext.delete(section)
            }
        }
        for date in scheduledDates where sectionDates.contains(date) == false {
            let section = DaySection(date: date, sortOrder: Double(Date().timeIntervalSince1970))
            rebuiltSections[section.id] = section
            modelContext.insert(section)
        }

        replaceItems(rebuiltItems)
        daySectionsCache = rebuiltSections
        return true
    }

    /// 把一组已有待办一次改到记录好的状态，并把日期维护并入同一步。
    @discardableResult func applyExistingItemSnapshots(
        _ updates: [(before: TodoItemSnapshot, after: TodoItemSnapshot)], explicitlyManagedDates: Set<Date>
    ) -> Bool {
        guard !updates.isEmpty else { return true }
        let items = updates.compactMap { todoItemsCache[$0.before.id] }
        guard items.count == updates.count else { return false }

        // canApply 已核对前态。原列表内的普通编辑无需重新索引或清理日期。
        var sourceScheduledDates = Set<Date>(), targetDates = Set<Date>()
        for (item, change) in zip(items, updates) {
            let (before, after) = change
            let moves = before.dayDate != after.dayDate || before.containerKindRaw != after.containerKindRaw
            if moves {
                if let day = before.scheduledDate { sourceScheduledDates.insert(day) }
                removeFromIndex(item)
            }
            if after.kind == .scheduled {
                if updates.count == 1 && !moves && explicitlyManagedDates.isEmpty {
                    ensureSectionMaterialized(for: after.dayDate)
                } else if let day = after.scheduledDate, !explicitlyManagedDates.contains(day), targetDates.insert(day).inserted {
                    ensureSectionMaterialized(for: day)
                }
            }
            after.apply(to: item, from: before)
            if moves { cache(item) }
        }

        for date in sourceScheduledDates.subtracting(explicitlyManagedDates).subtracting(targetDates) {
            cleanupSectionIfEmpty(scheduledDate: date)
        }
        return true
    }

    /// 标记完成（包括子任务）
    func toggleComplete(_ item: TodoItem) {
        setCompletion(of: [item.id], in: destination(for: item), isCompleted: !item.isCompleted)
    }

    func setCompletion(of itemIds: Set<UUID>, in destination: TodoDropDestination, isCompleted: Bool) {
        let transitions = TodoCompletionRule.transitions(in: snapshots(in: destination), for: itemIds, isCompleted: isCompleted)
        guard !transitions.isEmpty else { return }
        undoManager.perform(TodoOperationUnit(actionName: "勾选", itemTransitions: transitions), store: self)
    }

    func indentItem(_ item: TodoItem, hidingCompleted: Bool = false, selectionManager: SelectionManager? = nil) {
        changeIndent(of: item, requestedDelta: 1, hidingCompleted: hidingCompleted, selectionManager: selectionManager)
    }

    func outdentItem(_ item: TodoItem, selectionManager: SelectionManager? = nil) {
        changeIndent(
            of: item, requestedDelta: -1, hidingCompleted: selectionManager?.hidesCompletedItems ?? false,
            selectionManager: selectionManager)
    }

    private func changeIndent(
        of item: TodoItem, requestedDelta: Int, hidingCompleted: Bool = false, selectionManager: SelectionManager?
    ) {
        let snapshots = snapshots(in: destination(for: item))
        let transitions = TodoIndentRule.transitions(
            in: snapshots, for: item.id, requestedDelta: requestedDelta, hidingCompleted: hidingCompleted)
        guard !transitions.isEmpty else { return }

        let selectionTransitions: [TodoSelectionTransition] =
            selectionManager.map { manager in
                let state = manager.state
                return [TodoSelectionTransition(selectionManager: manager, before: state, after: state)]
            } ?? []
        undoManager.perform(
            TodoOperationUnit(
                actionName: requestedDelta > 0 ? "缩进" : "反缩进", itemTransitions: transitions,
                selectionTransitions: selectionTransitions), store: self)
    }
}

private extension TodoItemSnapshot {
    func makeItem() -> TodoItem {
        TodoItem(
            id: id, title: title, isCompleted: isCompleted, indentLevel: indentLevel, sortOrder: sortOrder,
            containerKindRaw: containerKindRaw, dayDate: dayDate, createdAt: createdAt, updatedAt: .now)
    }

    func apply(to item: TodoItem, from previous: TodoItemSnapshot? = nil) {
        let old = previous ?? TodoItemSnapshot(from: item)
        if old.title != title { item.title = title }
        if old.isCompleted != isCompleted { item.isCompleted = isCompleted }
        if old.indentLevel != indentLevel { item.indentLevel = indentLevel }
        if old.sortOrder != sortOrder { item.sortOrder = sortOrder }
        if old.containerKindRaw != containerKindRaw { item.containerKindRaw = containerKindRaw }
        if old.dayDate != dayDate { item.dayDate = dayDate }
        item.updatedAt = .now
    }
}
