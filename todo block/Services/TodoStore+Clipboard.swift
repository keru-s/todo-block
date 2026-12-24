//
//  TodoStore+Clipboard.swift
//  todo block
//
//  Created by Codex on 2026/2/16.
//

import Foundation

extension TodoStore {
    func canCopy(scope: TodoClipboardScope, selection: TodoClipboardSelectionSnapshot) -> Bool {
        copyCandidates(scope: scope, selection: selection).isEmpty == false
    }

    func clipboardItemIds(
        scope: TodoClipboardScope,
        selection: TodoClipboardSelectionSnapshot
    ) -> Set<UUID> {
        Set(copyCandidates(scope: scope, selection: selection).map(\.id))
    }

    func exportMarkdown(
        scope: TodoClipboardScope,
        selection: TodoClipboardSelectionSnapshot
    ) -> String? {
        let items = copyCandidates(scope: scope, selection: selection)
        guard items.isEmpty == false else { return nil }
        return MarkdownTodoCodec.encode(items: items, normalizeBaseIndent: true)
    }

    func importMarkdown(
        _ markdown: String,
        scope: TodoClipboardScope,
        selection: TodoClipboardSelectionSnapshot,
        selectionManager: SelectionManager? = nil
    ) -> TodoClipboardImportResult? {
        let target = resolveImportTarget(scope: scope, selection: selection)
        let parsedEntries = normalizeClipboardEntries(
            MarkdownTodoCodec.decode(
                markdown,
                baseIndentLevel: target.baseIndentLevel,
                maxIndentLevel: TodoItem.maxIndentLevel
            ),
            baseIndentLevel: target.baseIndentLevel
        )
        guard parsedEntries.isEmpty == false else { return nil }

        let rows = items(in: .init(kind: target.containerKind, date: target.dayDate))
        let index = target.afterItem.flatMap { item in rows.firstIndex { $0.id == item.id } }
        let order = TodoInsertionOrder(count: parsedEntries.count,
            at: index.map { $0 + 1 } ?? (target.insertAtBeginning ? 0 : rows.count), in: rows, by: \.sortOrder)
        let snapshots = zip(parsedEntries, order.inserted).map { entry, sortOrder in
            TodoItemSnapshot(
                title: entry.title,
                isCompleted: entry.isCompleted,
                indentLevel: entry.indentLevel,
                sortOrder: sortOrder,
                containerKindRaw: target.containerKind.rawValue,
                dayDate: target.dayDate
            )
        }
        guard let focusedSnapshot = snapshots.last else { return nil }
        let createdIds = snapshots.map(\.id)
        let selectionTransitions: [TodoSelectionTransition] = selectionManager.map { manager in
            manager.activateHistoryContext()
            return [
                TodoSelectionTransition(
                    historyContext: manager.historyContext,
                    before: TodoSelectionState(selectionManager: manager),
                    after: TodoSelectionState(
                        focusedItemId: focusedSnapshot.id,
                        selectedItemIds: Set(createdIds),
                        lastSelectedId: focusedSnapshot.id,
                        cursorPosition: 0
                    )
                )
            ]
        } ?? []
        let operation = TodoOperationUnit(
            actionName: "粘贴",
            itemTransitions: order.adjustments(in: rows) + snapshots.map { TodoItemTransition(before: nil, after: $0) },
            selectionTransitions: selectionTransitions,
            attention: .item(focusedSnapshot.id)
        )
        guard undoManager.perform(operation, store: self) else { return nil }
        return TodoClipboardImportResult(
            createdItemIds: createdIds,
            focusedItemId: focusedSnapshot.id
        )
    }

    func commandItems(in scope: TodoClipboardScope) -> [TodoItem] {
        items(inClipboardScope: scope)
    }

}

private extension TodoStore {
    func normalizeClipboardEntries(
        _ entries: [MarkdownTodoEntry],
        baseIndentLevel: Int
    ) -> [MarkdownTodoEntry] {
        let normalizedIndentLevels = TodoHierarchyBlockEngine.normalizedIndentLevels(
            entries.map(\.indentLevel),
            baseIndentLevel: baseIndentLevel
        )
        return entries.enumerated().map { index, entry in
            return MarkdownTodoEntry(
                title: entry.title,
                isCompleted: entry.isCompleted,
                indentLevel: normalizedIndentLevels[index]
            )
        }
    }

    struct ClipboardPasteTarget {
        let dayDate: Date
        let containerKind: TodoContainerKind
        let afterItem: TodoItem?
        let baseIndentLevel: Int
        let insertAtBeginning: Bool
    }

    func copyCandidates(
        scope: TodoClipboardScope,
        selection: TodoClipboardSelectionSnapshot
    ) -> [TodoItem] {
        let scopeItems = sortItemsForClipboard(items(inClipboardScope: scope), scope: scope)
        let scopeItemIds = Set(scopeItems.map(\.id))
        var rootIds = selection.selectedItemIds.intersection(scopeItemIds)
        if rootIds.isEmpty,
           let focusedItemId = selection.focusedItemId,
           scopeItemIds.contains(focusedItemId) {
            rootIds = [focusedItemId]
        }
        guard rootIds.isEmpty == false else { return [] }

        var coveredIds = Set<UUID>()
        let itemsByDestination = Dictionary(grouping: scopeItems) {
            destination(for: $0).normalized
        }
        for destinationItems in itemsByDestination.values {
            coveredIds.formUnion(
                TodoHierarchyBlockEngine.itemIdsCoveredByBlocks(
                    rootedAt: rootIds,
                    in: destinationItems
                )
            )
        }
        return scopeItems.filter { coveredIds.contains($0.id) }
    }

    func resolveImportTarget(
        scope: TodoClipboardScope,
        selection: TodoClipboardSelectionSnapshot
    ) -> ClipboardPasteTarget {
        let candidates = copyCandidates(scope: scope, selection: selection)
        let focused = selection.focusedItemId.flatMap { id in candidates.first { $0.id == id } }
        if let anchor = focused ?? candidates.last {
            return ClipboardPasteTarget(
                dayDate: anchor.dayDate, containerKind: anchor.containerKind, afterItem: anchor,
                baseIndentLevel: anchor.indentLevel, insertAtBeginning: false
            )
        }
        switch scope {
        case .scheduledMonth(let year, let month):
            let date = sections(year: year, month: month).first?.date
                ?? fallbackDateForEmptyMonth(year: year, month: month)
            return ClipboardPasteTarget(
                dayDate: date, containerKind: .scheduled, afterItem: nil, baseIndentLevel: 0,
                insertAtBeginning: true
            )
        case .longTerm:
            return ClipboardPasteTarget(
                dayDate: Date(), containerKind: .longTermImportant, afterItem: longTermItems(isUrgent: false).last,
                baseIndentLevel: 0, insertAtBeginning: false
            )
        case .day(let date):
            return ClipboardPasteTarget(
                dayDate: date, containerKind: .scheduled, afterItem: items(for: date).last,
                baseIndentLevel: 0, insertAtBeginning: false
            )
        }
    }

    func items(inClipboardScope scope: TodoClipboardScope) -> [TodoItem] {
        let calendar = Calendar.current
        switch scope {
        case .scheduledMonth(let year, let month):
            let sectionDates = sections(year: year, month: month)
                .map { calendar.startOfDay(for: $0.date) }
            var uniqueDates = Set(sectionDates)
            if uniqueDates.isEmpty, let latestDate = latestScheduledDate(year: year, month: month) {
                uniqueDates.insert(latestDate)
            }
            return uniqueDates
                .flatMap { items(for: $0) }
                .filter {
                    calendar.component(.year, from: $0.dayDate) == year
                        && calendar.component(.month, from: $0.dayDate) == month
                        && $0.containerKind == .scheduled
                }

        case .longTerm:
            return longTermItems(isUrgent: true) + longTermItems(isUrgent: false)

        case .day(let date):
            return items(for: date).filter { $0.containerKind == .scheduled }
        }
    }

    func sortItemsForClipboard(_ items: [TodoItem], scope: TodoClipboardScope) -> [TodoItem] {
        switch scope {
        case .scheduledMonth:
            return items.sorted { lhs, rhs in
                if Calendar.current.isDate(lhs.dayDate, inSameDayAs: rhs.dayDate) {
                    return lhs.sortOrder < rhs.sortOrder
                }
                return lhs.dayDate < rhs.dayDate
            }

        case .longTerm:
            return items.sorted { lhs, rhs in
                if lhs.containerKindRaw == rhs.containerKindRaw {
                    return lhs.sortOrder < rhs.sortOrder
                }
                return lhs.containerKindRaw < rhs.containerKindRaw
            }

        case .day:
            return items.sorted { $0.sortOrder < $1.sortOrder }
        }
    }

}
