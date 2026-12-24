import Foundation

extension TodoStore {
    func canCopy(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> Bool {
        copyCandidates(scope: scope, selection: selection).isEmpty == false
    }

    func clipboardItemIds(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> Set<UUID> {
        Set(copyCandidates(scope: scope, selection: selection).map(\.id))
    }

    func exportMarkdown(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> String? {
        let items = copyCandidates(scope: scope, selection: selection)
        guard items.isEmpty == false else { return nil }
        return MarkdownTodoCodec.encode(items: items, normalizeBaseIndent: true)
    }

    func importMarkdown(
        _ markdown: String, scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot,
        selectionManager: SelectionManager? = nil
    ) -> TodoClipboardImportResult? {
        let target = resolveImportTarget(scope: scope, selection: selection)
        let parsedEntries = normalizeClipboardEntries(
            MarkdownTodoCodec.decode(markdown, baseIndentLevel: target.baseIndentLevel, maxIndentLevel: TodoItem.maxIndentLevel),
            baseIndentLevel: target.baseIndentLevel)
        guard parsedEntries.isEmpty == false else { return nil }

        let rows = self.snapshots(in: .init(kind: target.containerKind, date: target.dayDate))
        let index = target.afterItem.flatMap { item in rows.firstIndex { $0.id == item.id } }
        let order = TodoInsertionOrder(
            count: parsedEntries.count, at: index.map { $0 + 1 } ?? (target.insertAtBeginning ? 0 : rows.count), in: rows,
            by: \.sortOrder)
        let snapshots = zip(parsedEntries, order.inserted).map { entry, sortOrder in
            TodoItemSnapshot(
                title: entry.title, isCompleted: entry.isCompleted, indentLevel: entry.indentLevel, sortOrder: sortOrder,
                containerKindRaw: target.containerKind.rawValue, dayDate: target.dayDate)
        }
        guard let last = snapshots.last,
            insertItems(
                snapshots, action: "粘贴", adjustments: order.adjustments(in: rows), manager: selectionManager,
                attention: .item(last.id))
        else { return nil }
        return TodoClipboardImportResult(createdItemIds: snapshots.map(\.id), focusedItemId: last.id)
    }

    func commandItems(in scope: TodoClipboardScope) -> [TodoItem] { clipboardGroups(scope).flatMap { $0 } }
}

private extension TodoStore {
    func normalizeClipboardEntries(_ entries: [MarkdownTodoEntry], baseIndentLevel: Int) -> [MarkdownTodoEntry] {
        let normalizedIndentLevels = TodoHierarchyBlockEngine.normalizedIndentLevels(
            entries.map(\.indentLevel), baseIndentLevel: baseIndentLevel)
        return entries.enumerated().map { index, entry in
            return MarkdownTodoEntry(
                title: entry.title, isCompleted: entry.isCompleted, indentLevel: normalizedIndentLevels[index])
        }
    }

    struct ClipboardPasteTarget {
        let dayDate: Date
        let containerKind: TodoContainerKind
        let afterItem: TodoItem?
        let baseIndentLevel: Int
        let insertAtBeginning: Bool
    }

    func copyCandidates(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> [TodoItem] {
        let groups = clipboardGroups(scope, copying: true)
        let scopeItems = groups.flatMap { $0 }
        let scopeItemIds = Set(scopeItems.map(\.id))
        var rootIds = selection.selectedItemIds.intersection(scopeItemIds)
        if rootIds.isEmpty, let focusedItemId = selection.focusedItemId, scopeItemIds.contains(focusedItemId) {
            rootIds = [focusedItemId]
        }
        guard rootIds.isEmpty == false else { return [] }

        return groups.flatMap { rows in
            let covered = TodoHierarchyBlockEngine.itemIdsCoveredByBlocks(rootedAt: rootIds, in: rows)
            return rows.filter { covered.contains($0.id) }
        }
    }

    func resolveImportTarget(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> ClipboardPasteTarget {
        let candidates = copyCandidates(scope: scope, selection: selection)
        let focused = selection.focusedItemId.flatMap { id in candidates.first { $0.id == id } }
        if let anchor = focused ?? candidates.last {
            return ClipboardPasteTarget(
                dayDate: anchor.dayDate, containerKind: anchor.containerKind, afterItem: anchor,
                baseIndentLevel: anchor.indentLevel, insertAtBeginning: false)
        }
        switch scope {
        case .scheduledMonth(let year, let month):
            let date = sections(year: year, month: month).first?.date ?? fallbackDateForEmptyMonth(year: year, month: month)
            return ClipboardPasteTarget(
                dayDate: date, containerKind: .scheduled, afterItem: nil, baseIndentLevel: 0, insertAtBeginning: true)
        case .longTerm:
            return ClipboardPasteTarget(
                dayDate: Date(), containerKind: .longTermImportant, afterItem: longTermItems(isUrgent: false).last,
                baseIndentLevel: 0, insertAtBeginning: false)
        case .day(let date):
            return ClipboardPasteTarget(
                dayDate: date, containerKind: .scheduled, afterItem: items(for: date).last, baseIndentLevel: 0,
                insertAtBeginning: false)
        }
    }

    func clipboardGroups(_ scope: TodoClipboardScope, copying: Bool = false) -> [[TodoItem]] {
        let calendar = Calendar.current
        switch scope {
        case .scheduledMonth(let year, let month):
            let sectionDates = sections(year: year, month: month).map { calendar.startOfDay(for: $0.date) }
            var uniqueDates = Set(sectionDates)
            if uniqueDates.isEmpty, let latestDate = latestScheduledDate(year: year, month: month) {
                uniqueDates.insert(latestDate)
            }
            return uniqueDates.sorted().map { items(for: $0) }

        case .longTerm:
            // Markdown 先列重要、再列紧急，和旧容器 rawValue 排序一致。全选遵循界面顺序。
            return [longTermItems(isUrgent: !copying), longTermItems(isUrgent: copying)]

        case .day(let date): return [items(for: date)]
        }
    }
}
