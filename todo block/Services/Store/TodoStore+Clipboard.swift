import Foundation

extension TodoStore {
    func canCopy(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> Bool {
        clipboardGroups(scope).contains { rows in
            rows.contains { $0.id == selection.focusedItemId || selection.selectedItemIds.contains($0.id) }
        }
    }

    func exportMarkdown(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> (
        markdown: String, ids: Set<UUID>
    )? {
        let items = copyCandidates(scope: scope, selection: selection)
        guard !items.isEmpty else { return nil }
        return (MarkdownTodoCodec.encode(items: items), Set(items.map(\.id)))
    }

    func importMarkdown(
        _ markdown: String, scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot,
        selectionManager: SelectionManager? = nil
    ) -> TodoClipboardImportResult? {
        let (day, kind, anchor, base) = resolveImportTarget(scope: scope, selection: selection)
        let entries = MarkdownTodoCodec.decode(markdown, baseIndentLevel: base)
        guard !entries.isEmpty else { return nil }
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(entries.map(\.indentLevel), baseIndentLevel: base)
        let rows = self.snapshots(in: .init(kind: kind, date: day))
        let index = anchor.flatMap { id in rows.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        let order = TodoInsertionOrder(count: entries.count, at: index, in: rows, by: \.sortOrder)
        let snapshots = entries.enumerated().map { i, entry in
            TodoItemSnapshot(
                title: entry.title, isCompleted: entry.isCompleted, indentLevel: levels[i], sortOrder: order.inserted[i],
                containerKindRaw: kind.rawValue, dayDate: day)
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
    func copyCandidates(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> [TodoItem] {
        let groups = clipboardGroups(scope)
        let markdownOrder = scope == .longTerm ? Array(groups.reversed()) : groups
        let scopeItemIds = Set(groups.joined().map(\.id))
        var rootIds = selection.selectedItemIds.intersection(scopeItemIds)
        if rootIds.isEmpty, let focusedItemId = selection.focusedItemId, scopeItemIds.contains(focusedItemId) {
            rootIds = [focusedItemId]
        }
        guard rootIds.isEmpty == false else { return [] }

        return markdownOrder.flatMap { rows in
            let covered = TodoHierarchyBlockEngine.itemIdsCoveredByBlocks(rootedAt: rootIds, in: rows)
            return rows.filter { covered.contains($0.id) }
        }
    }

    func resolveImportTarget(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> (
        day: Date, kind: TodoContainerKind, after: UUID?, baseIndent: Int
    ) {
        let candidates = copyCandidates(scope: scope, selection: selection)
        if let anchor = candidates.first(where: { $0.id == selection.focusedItemId }) ?? candidates.last {
            return (anchor.dayDate, anchor.containerKind, anchor.id, anchor.indentLevel)
        }
        switch scope {
        case .scheduledMonth(let year, let month):
            let date = sections(year: year, month: month).first?.date ?? fallbackDateForEmptyMonth(year: year, month: month)
            return (date, .scheduled, nil, 0)
        case .longTerm: return (.now, .longTermImportant, longTermItems(isUrgent: false).last?.id, 0)
        case .day(let date): return (date, .scheduled, items(for: date).last?.id, 0)
        }
    }

    func clipboardGroups(_ scope: TodoClipboardScope) -> [[TodoItem]] {
        let calendar = Calendar.current
        switch scope {
        case .scheduledMonth(let year, let month):
            let sectionDates = sections(year: year, month: month).map { calendar.startOfDay(for: $0.date) }
            var uniqueDates = Set(sectionDates)
            if uniqueDates.isEmpty, let latestDate = latestScheduledDate(year: year, month: month) {
                uniqueDates.insert(latestDate)
            }
            return uniqueDates.sorted().map { items(for: $0) }

        case .longTerm: return [longTermItems(isUrgent: true), longTermItems(isUrgent: false)]

        case .day(let date): return [items(for: date)]
        }
    }
}
