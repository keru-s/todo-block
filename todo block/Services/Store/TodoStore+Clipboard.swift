import Foundation

extension TodoStore {
    func canCopy(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> Bool {
        clipboardDestinations(scope).contains { destination in
            orderedRows(in: destination).contains {
                $0.row.id == selection.focusedItemId || selection.selectedItemIds.contains($0.row.id)
            }
        }
    }

    func exportMarkdown(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> (
        markdown: String, ids: Set<UUID>, entries: [MarkdownTodoEntry]
    )? {
        let items = copyCandidates(scope: scope, selection: selection)
        guard !items.isEmpty else { return nil }
        let entries = MarkdownTodoCodec.entries(for: items)
        return (MarkdownTodoCodec.encode(entries), Set(items.map(\.id)), entries)
    }

    func importMarkdown(
        _ markdown: String, scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot,
        selectionManager: SelectionManager? = nil, original: Data? = nil
    ) -> TodoClipboardImportResult? {
        let (day, kind, anchor, base) = resolveImportTarget(scope: scope, selection: selection)
        let entries = MarkdownTodoCodec.decode(markdown, baseIndentLevel: base, original: original)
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

    func commandItems(in scope: TodoClipboardScope) -> [TodoItem] { clipboardDestinations(scope).flatMap { items(in: $0) } }
}

private extension TodoStore {
    func copyCandidates(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> [TodoItemSnapshot] {
        var destinations = clipboardDestinations(scope)
        if scope == .longTerm { destinations.reverse() }
        let groups = destinations.map { snapshots(in: $0) }
        var roots = selection.selectedItemIds
        if !groups.joined().contains(where: { roots.contains($0.id) }) {
            guard let focus = selection.focusedItemId else { return [] }
            roots = [focus]
        }
        return groups.flatMap { rows -> [TodoItemSnapshot] in
            if rows.allSatisfy({ roots.contains($0.id) }) { return rows }
            let selected = TodoHierarchyBlockEngine.selectedBlocks(
                rootedAt: roots, rows: rows.map { ($0.id, $0.indentLevel) })
            return selected.blocks.flatMap { rows[$0.range] }
        }
    }

    func resolveImportTarget(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> (
        day: Date, kind: TodoContainerKind, after: UUID?, baseIndent: Int
    ) {
        let candidates = copyCandidates(scope: scope, selection: selection)
        if let anchor = candidates.first(where: { $0.id == selection.focusedItemId }) ?? candidates.last {
            return (anchor.dayDate, anchor.kind, anchor.id, anchor.indentLevel)
        }
        switch scope {
        case .scheduledMonth(let year, let month):
            let date = sections(year: year, month: month).first?.date ?? fallbackDateForEmptyMonth(year: year, month: month)
            return (date, .scheduled, nil, 0)
        case .longTerm: return (.now, .longTermImportant, longTermItems(isUrgent: false).last?.id, 0)
        case .day(let date): return (date, .scheduled, items(for: date).last?.id, 0)
        }
    }

    func clipboardDestinations(_ scope: TodoClipboardScope) -> [TodoDropDestination] {
        let calendar = Calendar.current
        switch scope {
        case .scheduledMonth(let year, let month):
            let sectionDates = sections(year: year, month: month).map { calendar.startOfDay(for: $0.date) }
            var uniqueDates = Set(sectionDates)
            if uniqueDates.isEmpty, let latestDate = latestScheduledDate(year: year, month: month) {
                uniqueDates.insert(latestDate)
            }
            return uniqueDates.sorted().map { .scheduled(date: $0) }

        case .longTerm: return [.longTerm(isUrgent: true), .longTerm(isUrgent: false)]

        case .day(let date): return [.scheduled(date: date)]
        }
    }
}
