import Foundation
import OSLog
import SwiftData

extension TodoStore {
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
            let continuesEmptyLine = replacingTitle == nil && parent.title.isEmpty
            let shouldInsertAsChild =
                !continuesEmptyLine && index < rows.count && rows[index].indentLevel > 0
                && TodoHierarchyBlockEngine.normalizedIndentLevels(rows.map(\.indentLevel), baseIndentLevel: 0)[anchorIndex]
                    < rows[index].indentLevel
            depth = min(parent.indentLevel + (shouldInsertAsChild ? 1 : 0), TodoItem.maxIndentLevel)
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
            let previous = selection.map(manager.state.editing) ?? manager.state
            var next = TodoSelectionState(focusing: last.id)
            if items.count > 1 { next.selectedItemIds = Set(items.map(\.id)) }
            selections.append(.init(historyContext: manager.historyContext, before: previous, after: next))
        }
        return undoManager.perform(
            .init(
                actionName: action, itemTransitions: adjustments + items.map { .init(before: nil, after: $0) },
                selectionTransitions: selections, attention: attention), store: self)
    }

    func deleteItem(_ item: TodoItem) { deleteItemsAsBatch([item]) }

    func deleteItemsForOperationApplication(_ items: [TodoItem]) {
        var dates = Set<Date>()
        for item in items {
            if item.containerKind == .scheduled { dates.insert(item.dayDate) }
            uncache(item)
            modelContext?.delete(item)
        }
        for date in dates { cleanupSectionIfEmpty(scheduledDate: date) }
    }

    @discardableResult func deleteItemsAsBatch(
        _ items: [TodoItem], selection: (Set<UUID>) -> TodoSelectionTransition? = { _ in nil }
    ) -> Bool {
        guard !items.isEmpty, items.allSatisfy({ todoItemsCache[$0.id] === $0 }) else { return false }
        let groups = Dictionary(grouping: items, by: destination(for:))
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

    func restoreItems(
        from snapshots: [TodoItemSnapshot], restoring sections: @autoclosure () -> [TodoDaySectionSnapshot]
    ) -> Bool {
        guard snapshots.isEmpty == false else { return true }
        // 只有同一身份的待删除记录会和 SwiftData 唯一键冲突。新行沿用合并保存。
        if snapshots.contains(where: { pendingDeletionIDs.contains($0.id) }), !flushPendingChangesSync() {
            return restoreItemsAfterFailedSave(snapshots, restoring: sections())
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

    private func restoreItemsAfterFailedSave(
        _ restored: [TodoItemSnapshot], restoring targetSections: [TodoDaySectionSnapshot]
    ) -> Bool {
        guard let modelContext else { return false }
        var desiredItems = todoItemsCache.mapValues(TodoItemSnapshot.init(from:))
        var sections = daySectionsCache.mapValues(TodoDaySectionSnapshot.init)
        for snapshot in restored { desiredItems[snapshot.id] = snapshot }
        for snapshot in targetSections {
            if let current = daySection(on: snapshot.date) { sections.removeValue(forKey: current.id) }
            sections[snapshot.id] = snapshot
        }

        // rollback 后，属性读取可能仍命中旧缓存。记录待写对象，恢复时完整重放其快照。
        let changed = Set(modelContext.changedModelsArray.map { ObjectIdentifier($0) })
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

        modelContext.rollback()

        var rebuiltItems: [UUID: TodoItem] = [:]
        for (id, snapshot) in desiredItems {
            let stamp = todoItemsCache[id] == nil ? Date.now : snapshot.updatedAt
            if let item = persistedItems.removeValue(forKey: id) {
                if todoItemsCache[id] == nil || changed.contains(ObjectIdentifier(item)) {
                    snapshot.apply(to: item, updatedAt: stamp)
                }
                rebuiltItems[id] = item
            } else {
                let item = snapshot.makeItem(updatedAt: stamp)
                modelContext.insert(item)
                rebuiltItems[id] = item
            }
        }
        for item in persistedItems.values { modelContext.delete(item) }

        var rebuiltSections: [UUID: DaySection] = [:]
        for section in persistedSections {
            guard let snapshot = sections.removeValue(forKey: section.id) else {
                modelContext.delete(section)
                continue
            }
            if daySectionsCache[section.id] == nil || changed.contains(ObjectIdentifier(section)) {
                snapshot.apply(to: section)
            }
            rebuiltSections[section.id] = section
        }
        for snapshot in sections.values {
            let section = snapshot.makeSection()
            modelContext.insert(section)
            rebuiltSections[section.id] = section
        }
        replaceItems(rebuiltItems)
        daySectionsCache = rebuiltSections
        for date in Set(restored.compactMap(\.scheduledDate)) { ensureSectionMaterialized(for: date) }
        return true
    }

    @discardableResult func applyExistingItemSnapshots(
        _ updates: [(before: TodoItemSnapshot, after: TodoItemSnapshot)], explicitlyManagedDates: Set<Date>
    ) -> Bool {
        guard !updates.isEmpty else { return true }
        let items = updates.compactMap { todoItemsCache[$0.before.id] }
        guard items.count == updates.count else { return false }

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

    func toggleComplete(_ item: TodoItem) {
        setCompletion(of: [item.id], isCompleted: !item.isCompleted)
    }

    func setCompletion(of itemIds: Set<UUID>, isCompleted: Bool) {
        let destinations = Set(itemIds.compactMap { todoItemsCache[$0].map { destination(for: $0) } })
        let transitions = destinations.flatMap {
            TodoCompletionRule.transitions(in: snapshots(in: $0), for: itemIds, isCompleted: isCompleted)
        }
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

private extension TodoDaySectionSnapshot {
    func apply(to section: DaySection) {
        section.date = date
        section.title = title
        section.sortOrder = sortOrder
        section.createdAt = createdAt
        section.updatedAt = updatedAt
    }
}

private extension TodoItemSnapshot {
    func makeItem(updatedAt: Date = .now) -> TodoItem {
        let item = TodoItem(
            id: id, title: title, isCompleted: isCompleted, indentLevel: indentLevel, sortOrder: sortOrder,
            containerKindRaw: containerKindRaw, dayDate: dayDate, createdAt: createdAt, updatedAt: updatedAt)
        if item.dayDate != dayDate { apply(to: item, from: TodoItemSnapshot(from: item), updatedAt: updatedAt) }
        return item
    }

    func apply(to item: TodoItem, from previous: TodoItemSnapshot? = nil, updatedAt: Date = .now) {
        if previous?.title != title { item.title = title }
        if previous?.isCompleted != isCompleted { item.isCompleted = isCompleted }
        if previous?.indentLevel != indentLevel { item.indentLevel = indentLevel }
        if previous?.sortOrder != sortOrder { item.sortOrder = sortOrder }
        if previous?.containerKindRaw != containerKindRaw { item.containerKindRaw = containerKindRaw }
        if previous?.dayDate != dayDate { item.dayDate = dayDate }
        item.updatedAt = updatedAt
    }
}
