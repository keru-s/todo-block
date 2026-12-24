//
//  TodoStore+ItemMutations.swift
//  todo block
//
//  TodoItem CRUD：创建 / 删除 / 批量删 / 恢复 / 更新 / 勾选 / 移动。
//  从 TodoStore.swift 抽出，主文件仅保留状态、初始化、查询、撤销 facade。
//

import Foundation
import OSLog
import SwiftData

extension TodoStore {
    /// 创建新的待办事项
    func createItem(
        title: String = "",
        isCompleted: Bool = false,
        dayDate: Date,
        afterItem: TodoItem? = nil,
        indentLevel: Int = 0,
        containerKind: TodoContainerKind = .scheduled,
        insertAtBeginning: Bool = false,
        selectionManager: SelectionManager? = nil
    ) -> TodoItem {
        guard let newItem = insert(
            title: title, completed: isCompleted, day: dayDate, kind: containerKind, indent: indentLevel,
            anchor: afterItem, atStart: insertAtBeginning, manager: selectionManager
        ) else { preconditionFailure("创建待办的统一操作未能应用") }
        return newItem
    }

    @discardableResult
    func createItemBefore(_ item: TodoItem, selectionManager: SelectionManager? = nil) -> TodoItem {
        guard let newItem = insert(
            day: item.dayDate, kind: item.containerKind, indent: item.indentLevel,
            anchor: item, before: true, atStart: true, manager: selectionManager
        ) else { preconditionFailure("向上插入待办失败") }
        return newItem
    }

    @discardableResult
    func insertBelow(
        _ item: TodoItem, replacingTitle: String? = nil, beforeSelection: TodoTextSelection? = nil,
        selectionManager: SelectionManager
    ) -> TodoItem? {
        guard replacingTitle != item.title else { return nil }
        return insert(day: item.dayDate, kind: item.containerKind, indent: nil, anchor: item,
                      replacingTitle: replacingTitle, manager: selectionManager, selection: beforeSelection)
    }

    @discardableResult
    func splitItem(
        _ item: TodoItem, newCurrentTitle: String, childTitle: String,
        selectionManager: SelectionManager? = nil
    ) -> TodoItem? {
        insert(
            title: childTitle, day: item.dayDate, kind: item.containerKind,
            indent: min(item.indentLevel + 1, TodoItem.maxIndentLevel), anchor: item,
            replacingTitle: newCurrentTitle, manager: selectionManager, action: "拆分"
        )
    }

    private func insert(
        title: String = "", completed: Bool = false, day: Date, kind: TodoContainerKind,
        indent: Int?, anchor: TodoItem?, before: Bool = false, atStart: Bool = false,
        replacingTitle: String? = nil, manager: SelectionManager?,
        selection: TodoTextSelection? = nil, action: String = "新建"
    ) -> TodoItem? {
        let ordered = orderedRows(in: .init(kind: kind, date: day))
        let rows = ordered.map(\.item)
        let anchorIndex = anchor.map(\.id).flatMap { id in ordered.firstIndex { $0.id == id } }
        if replacingTitle != nil || indent == nil {
            guard let anchorIndex, rows[anchorIndex] === anchor else { return nil }
        }
        let index = anchorIndex.map { before ? $0 : $0 + 1 } ?? (atStart ? 0 : rows.count)
        let depth: Int
        if let indent {
            depth = indent
        } else {
            guard let anchor else { return nil }
            // 回车紧邻父项插入时，跟随第一个子项。空行继续同级。
            let hasChildren = index < rows.count && rows[index].indentLevel > 0 && (replacingTitle != nil || !anchor.title.isEmpty)
                && TodoHierarchyBlockEngine.normalizedIndentLevels(in: rows)[index - 1] < rows[index].indentLevel
            depth = min(anchor.indentLevel + (hasChildren ? 1 : 0), TodoItem.maxIndentLevel)
        }
        let order = TodoInsertionOrder(count: 1, at: index, in: ordered, by: \.order)
        let snapshot = TodoItemSnapshot(
            title: title, isCompleted: completed, indentLevel: depth, sortOrder: order.inserted[0],
            containerKindRaw: kind.rawValue, dayDate: day
        )
        let selections: [TodoSelectionTransition] = manager.map { manager in
            let previous = selection.map {
                TodoSelectionState(
                    focusedItemId: manager.focusedItemId, selectedItemIds: manager.selectedItemIds,
                    lastSelectedId: manager.lastSelectedId, cursorPosition: $0.location, textSelectionLength: $0.length
                )
            } ?? TodoSelectionState(selectionManager: manager)
            return [.init(selectionManager: manager, before: previous, after: .init(focusing: snapshot.id))]
        } ?? []
        let operation = TodoOperationUnit(
            actionName: action,
            itemTransitions: order.adjustments(in: rows, replacing: anchor, title: replacingTitle)
                + [.init(before: nil, after: snapshot)],
            selectionTransitions: selections
        )
        guard undoManager.perform(operation, store: self) else { return nil }
        return todoItemsCache[snapshot.id]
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
    @discardableResult
    func deleteItemsAsBatch(
        _ items: [TodoItem],
        selectionTransition: TodoSelectionTransition? = nil
    ) -> Bool {
        guard items.isEmpty == false else { return false }
        guard items.allSatisfy({ todoItemsCache[$0.id] != nil }) else { return false }

        var expandedItems: [TodoItem] = []
        var expandedIds = Set<UUID>()
        let itemsByDestination = Dictionary(grouping: items) { destination(for: $0).normalized }
        for (destination, roots) in itemsByDestination {
            let destinationItems = self.items(in: destination)
            let coveredIds = TodoHierarchyBlockEngine.itemIdsCoveredByBlocks(
                rootedAt: Set(roots.map(\.id)),
                in: destinationItems
            )
            for itemId in coveredIds {
                guard
                    expandedIds.insert(itemId).inserted,
                    let item = todoItemsCache[itemId]
                else { continue }
                expandedItems.append(item)
            }
        }
        guard expandedItems.isEmpty == false else { return false }

        let snapshots = expandedItems.map { TodoItemSnapshot(from: $0) }
        let operation = TodoOperationUnit(
            actionName: snapshots.count == 1 ? "删除" : "批量删除",
            itemTransitions: snapshots.map { TodoItemTransition(before: $0, after: nil) },
            selectionTransitions: selectionTransition.map { [$0] } ?? []
        )
        return undoManager.perform(operation, store: self)
    }

    /// 一次恢复整组待办。写盘失败不会阻止已经完成的撤销；后续重试只保存最终状态。
    @discardableResult
    func restoreItems(from snapshots: [TodoItemSnapshot]) -> Bool {
        guard snapshots.isEmpty == false else { return true }
        // 只有同一身份的待删除记录会和 SwiftData 唯一键冲突。新行沿用合并保存。
        if snapshots.contains(where: { pendingDeletionIDs.contains($0.id) }), !flushPendingChangesSync() {
            return restoreItemsAfterFailedSave(
                existingSnapshots: todoItemsCache.values.map(TodoItemSnapshot.init(from:)),
                restoredSnapshots: snapshots
            )
        }
        guard snapshots.allSatisfy({ todoItemsCache[$0.id] == nil }) else { return false }

        for snapshot in snapshots {
            let restoredItem = snapshot.makeItem()

            if restoredItem.containerKind == .scheduled {
                _ = ensureSectionMaterialized(for: restoredItem.dayDate)
            }

            cache(restoredItem)
            modelContext?.insert(restoredItem)
        }
        return true
    }

    private func restoreItemsAfterFailedSave(
        existingSnapshots: [TodoItemSnapshot],
        restoredSnapshots: [TodoItemSnapshot]
    ) -> Bool {
        guard let modelContext else { return false }

        var desiredSnapshots: [UUID: TodoItemSnapshot] = [:]
        for snapshot in existingSnapshots + restoredSnapshots {
            desiredSnapshots[snapshot.id] = snapshot
        }

        let insertedItemIds = Set(
            modelContext.insertedModelsArray.compactMap { ($0 as? TodoItem)?.id }
        )
        let insertedSectionIds = Set(
            modelContext.insertedModelsArray.compactMap { ($0 as? DaySection)?.id }
        )

        var persistedItems: [UUID: TodoItem]
        var persistedSections: [DaySection]
        do {
            persistedItems = Dictionary(
                uniqueKeysWithValues: try modelContext.fetch(FetchDescriptor<TodoItem>()).map {
                    ($0.id, $0)
                }
            )
            persistedSections = try modelContext.fetch(FetchDescriptor<DaySection>())
        } catch {
            Self.logger.error(
                "restoreItemsAfterFailedSave preparation failed: \(error.localizedDescription, privacy: .public)"
            )
            return false
        }

        // 尚未落盘的对象会被 rollback 移除，不能在之后复用；它们会根据上方快照重新插入。
        for itemId in insertedItemIds {
            persistedItems.removeValue(forKey: itemId)
        }
        persistedSections.removeAll { insertedSectionIds.contains($0.id) }

        // Fetch 会忽略待删除对象；把它们也带入重建清单，rollback 后复用原对象，
        // 从而既不会重复插入同一 UUID，也不会为同一天重复创建 DaySection。
        for item in modelContext.deletedModelsArray.compactMap({ $0 as? TodoItem })
        where insertedItemIds.contains(item.id) == false {
            persistedItems[item.id] = item
        }
        persistedSections.append(
            contentsOf: modelContext.deletedModelsArray.compactMap { section in
                guard let section = section as? DaySection,
                      insertedSectionIds.contains(section.id) == false
                else {
                    return nil
                }
                return section
            }
        )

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

        for item in persistedItems.values where desiredSnapshots[item.id] == nil {
            modelContext.delete(item)
        }

        let scheduledDates = Set(rebuiltItems.values.compactMap { item -> Date? in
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
    @discardableResult
    func applyExistingItemSnapshots(
        _ snapshots: [TodoItemSnapshot],
        explicitlyManagedDates: Set<Date> = []
    ) -> Bool {
        guard snapshots.isEmpty == false else { return true }
        let items = snapshots.compactMap { todoItemsCache[$0.id] }
        guard items.count == snapshots.count else { return false }

        let sourceScheduledDates = Set(items.compactMap { item -> Date? in
            guard item.containerKind == .scheduled else { return nil }
            return Calendar.current.startOfDay(for: item.dayDate)
        })
        let targetDates = Set(snapshots.compactMap { snapshot -> Date? in
            guard (TodoContainerKind(rawValue: snapshot.containerKindRaw) ?? .scheduled) == .scheduled else { return nil }
            return Calendar.current.startOfDay(for: snapshot.dayDate)
        })
        for date in targetDates.subtracting(explicitlyManagedDates) {
            ensureSectionMaterialized(for: date)
        }

        for (item, snapshot) in zip(items, snapshots) {
            let changesList = item.dayDate != snapshot.dayDate || item.containerKindRaw != snapshot.containerKindRaw
            if changesList { removeFromIndex(item) }
            snapshot.apply(to: item)
            if changesList { cache(item) }
        }

        for date in sourceScheduledDates.subtracting(explicitlyManagedDates).subtracting(targetDates) {
            cleanupSectionIfEmpty(scheduledDate: date)
        }
        return true
    }

    /// 标记完成（包括子任务）
    func toggleComplete(_ item: TodoItem) {
        setCompletion(
            of: [item.id],
            in: destination(for: item),
            isCompleted: !item.isCompleted
        )
    }

    func setCompletion(
        of itemIds: Set<UUID>,
        in destination: TodoDropDestination,
        isCompleted: Bool
    ) {
        let rows = orderedRows(in: destination)
        let input = rows.map {
            TodoCompletionRule.Row(id: $0.id, indentLevel: $0.item.indentLevel,
                                   isCompleted: $0.item.isCompleted, sortOrder: $0.order)
        }
        let transitions = TodoCompletionRule.transitions(in: input, for: itemIds, isCompleted: isCompleted) {
            TodoItemSnapshot(from: rows[$0].item)
        }
        guard !transitions.isEmpty else { return }
        undoManager.perform(
            TodoOperationUnit(actionName: "勾选", itemTransitions: transitions),
            store: self
        )
    }

    func indentItem(
        _ item: TodoItem,
        hidingCompleted: Bool = false,
        selectionManager: SelectionManager? = nil
    ) {
        changeIndent(of: item, requestedDelta: 1, hidingCompleted: hidingCompleted, selectionManager: selectionManager)
    }

    func outdentItem(_ item: TodoItem, selectionManager: SelectionManager? = nil) {
        changeIndent(
            of: item, requestedDelta: -1, hidingCompleted: selectionManager?.hidesCompletedItems ?? false,
            selectionManager: selectionManager
        )
    }

    private func changeIndent(
        of item: TodoItem,
        requestedDelta: Int,
        hidingCompleted: Bool = false,
        selectionManager: SelectionManager?
    ) {
        let snapshots = items(in: destination(for: item)).map(TodoItemSnapshot.init)
        let transitions = TodoIndentRule.transitions(
            in: snapshots, for: item.id, requestedDelta: requestedDelta, hidingCompleted: hidingCompleted
        )
        guard !transitions.isEmpty else { return }

        let selectionTransitions: [TodoSelectionTransition] = selectionManager.map { manager in
            let state = TodoSelectionState(selectionManager: manager)
            return [TodoSelectionTransition(selectionManager: manager, before: state, after: state)]
        } ?? []
        undoManager.perform(
            TodoOperationUnit(
                actionName: requestedDelta > 0 ? "缩进" : "反缩进",
                itemTransitions: transitions,
                selectionTransitions: selectionTransitions
            ),
            store: self
        )
    }

}

private extension TodoItemSnapshot {
    func makeItem() -> TodoItem {
        TodoItem(id: id, title: title, isCompleted: isCompleted, indentLevel: indentLevel, sortOrder: sortOrder,
                 containerKindRaw: containerKindRaw, dayDate: dayDate, createdAt: createdAt, updatedAt: .now)
    }

    func apply(to item: TodoItem) {
        if item.title != title { item.title = title }
        if item.isCompleted != isCompleted { item.isCompleted = isCompleted }
        if item.indentLevel != indentLevel { item.indentLevel = indentLevel }
        if item.sortOrder != sortOrder { item.sortOrder = sortOrder }
        if item.containerKindRaw != containerKindRaw { item.containerKindRaw = containerKindRaw }
        if item.dayDate != dayDate { item.dayDate = dayDate }
        item.updatedAt = .now
    }
}
