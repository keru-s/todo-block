import SwiftData
import SwiftUI

enum VerticalMoveDirection: Equatable { case up, down }

enum TodoSelectionHistoryContext: Hashable {
    case mainWindow, longTerm, menuBar
    case ephemeral(UUID)
}

private final class WeakSelectionManager {
    weak var value: SelectionManager?

    init(_ value: SelectionManager) { self.value = value }
}

/// 集中管理多选、焦点移动、删除等逻辑
@MainActor @Observable final class SelectionManager {
    private static var historyManagers: [TodoSelectionHistoryContext: WeakSelectionManager] = [:]
    private static var deferredHistoryStates: [TodoSelectionHistoryContext: TodoSelectionState] = [:]

    let historyContext: TodoSelectionHistoryContext

    /// 当前列表的导航范围。菜单栏始终显示全部，主窗口按偏好更新，不随撤销回滚。
    var hidesCompletedItems = false

    func visibleItems(in items: [TodoItem]) -> [TodoItem] {
        guard hidesCompletedItems else { return items }
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(in: items)
        let hidden = TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: levels) { items[$0].isCompleted }
        return items.indices.compactMap { hidden.contains($0) ? nil : items[$0] }
    }

    private(set) var state = TodoSelectionState(focusing: nil)
    var focusedItemId: UUID? { state.focusedItemId }
    var selectedItemIds: Set<UUID> { state.selectedItemIds }
    var lastSelectedId: UUID? { state.lastSelectedId }
    var cursorPosition: Int { state.cursorPosition }
    var textSelectionLength: Int { state.textSelectionLength }
    var focusesText: Bool { state.focusesText }
    private var dragAnchorId: UUID?
    private var dragSelectionBefore: TodoSelectionState?
    var isDragSelecting: Bool { dragAnchorId != nil }
    private(set) var preferredHorizontalOffset: CGFloat?
    private(set) var verticalMoveDirection: VerticalMoveDirection?

    init(historyContext: TodoSelectionHistoryContext = .ephemeral(UUID())) { self.historyContext = historyContext }

    func activateHistoryContext() {
        if Self.historyManagers[historyContext]?.value === self { return }
        Self.historyManagers = Self.historyManagers.filter { $0.value.value != nil }
        Self.historyManagers[historyContext] = WeakSelectionManager(self)
        if let deferredState = Self.deferredHistoryStates.removeValue(forKey: historyContext) { restore(deferredState) }
    }

    static func activeManager(for context: TodoSelectionHistoryContext) -> SelectionManager? { historyManagers[context]?.value }

    static func applyHistoryState(_ state: TodoSelectionState, for context: TodoSelectionHistoryContext) {
        if let selectionManager = activeManager(for: context) {
            selectionManager.restore(state)
        } else if context.canRestoreDeferredState {
            deferredHistoryStates[context] = state
        }
    }

    static func clearDeferredHistoryStates() { deferredHistoryStates.removeAll() }

    /// 历史与规则结果交付完整状态；不归一化合法的多选/文字焦点组合。
    func restore(_ state: TodoSelectionState) {
        self.state = state
        preferredHorizontalOffset = nil
        verticalMoveDirection = nil
    }

    func selectAll(orderedItemIds: [UUID]) {
        guard let first = orderedItemIds.first else { return }
        let ids = Set(orderedItemIds)
        state = .init(
            focusedItemId: focusedItemId.flatMap { ids.contains($0) ? $0 : nil } ?? first, selectedItemIds: ids,
            lastSelectedId: first, cursorPosition: cursorPosition, focusesText: focusesText)
    }

    func recordTextEdit(itemId: UUID, selection: TodoTextSelection) {
        state = .init(
            focusedItemId: itemId, selectedItemIds: [itemId], lastSelectedId: itemId, cursorPosition: selection.location,
            textSelectionLength: selection.length, focusesText: focusesText)
    }

    func updateTextSelection(_ selection: TodoTextSelection) {
        state.cursorPosition = selection.location
        state.textSelectionLength = selection.length
    }

    func handleSelect(item: TodoItem, extendingIn ids: [UUID]? = nil, cursorPosition position: Int? = nil) {
        let id = item.id
        dragAnchorId = nil
        var next = state
        next.focusedItemId = id
        next.focusesText = true
        if let position {
            next.cursorPosition = position
            next.textSelectionLength = 0
        }
        if let ids, let anchor = next.lastSelectedId, let start = ids.firstIndex(of: anchor), let end = ids.firstIndex(of: id) {
            next.selectedItemIds.formUnion(ids[min(start, end)...max(start, end)])
        } else {
            next.selectedItemIds = [id]
            next.lastSelectedId = id
        }
        restore(next)
    }

    func beginDragSelection(item: TodoItem, cursorPosition position: Int? = nil) {
        if dragSelectionBefore == nil { dragSelectionBefore = state }
        let id = item.id
        dragAnchorId = id
        restore(.init(focusing: id, cursorPosition: position ?? cursorPosition, focusesText: focusesText))
    }

    func updateDragSelection(to item: TodoItem, orderedIDs: [UUID]) {
        guard let anchor = dragAnchorId, let a = orderedIDs.firstIndex(of: anchor), let b = orderedIDs.firstIndex(of: item.id)
        else { return }
        state.selectedItemIds = Set(orderedIDs[min(a, b)...max(a, b)])
        state.focusedItemId = item.id
    }

    func endDragSelection() {
        dragAnchorId = nil
        dragSelectionBefore = nil
    }

    func captureDragSelectionBefore() { if !isDragSelecting && dragSelectionBefore == nil { dragSelectionBefore = state } }

    func discardPreparedDragSelection() { if !isDragSelecting { dragSelectionBefore = nil } }

    func cancelDragSelection() {
        if let dragSelectionBefore { restore(dragSelectionBefore) }
        endDragSelection()
    }

    func clearSelection() { if selectedItemIds.count > 1 { state.selectedItemIds.removeAll() } }

    func clearAllSelection() { restoreFocus(to: nil) }

    func moveFocus(
        _ direction: VerticalMoveDirection, from item: TodoItem, orderedIDs: [UUID], cursorPosition position: Int? = nil,
        preferredHorizontalOffset: CGFloat? = nil
    ) {
        guard let index = orderedIDs.firstIndex(of: item.id) else { return }
        let target = direction == .up ? index - 1 : index + 1
        guard orderedIDs.indices.contains(target) else { return }
        var next = TodoSelectionState(focusing: orderedIDs[target], cursorPosition: position ?? cursorPosition)
        if position == nil { next.textSelectionLength = textSelectionLength }
        state = next
        verticalMoveDirection = direction
        self.preferredHorizontalOffset = preferredHorizontalOffset
    }

    /// 从外部（如撤销/重做）恢复焦点
    func restoreFocus(to itemId: UUID?) { restore(.init(focusing: itemId, cursorPosition: cursorPosition)) }

    @discardableResult func deleteSelectedItems(store: TodoStore) -> Bool { deleteItems(selectedItemIds, store: store) }

    @discardableResult func deleteItems(_ itemIds: Set<UUID>, store: TodoStore) -> Bool {
        let roots = itemIds.compactMap { store.todoItemsCache[$0] }
        guard roots.count == itemIds.count else { return false }
        let anchor =
            roots.first { $0.id == focusedItemId }
            ?? roots.min { ($0.dayDate, $0.sortOrder, $0.id.uuidString) < ($1.dayDate, $1.sortOrder, $1.id.uuidString) }
        guard let anchor else { return false }
        let rows = store.items(in: store.destination(for: anchor))
        let previous = Set(rows.prefix { $0.id != anchor.id }.map(\.id))
        return store.deleteItemsAsBatch(roots) { removed in
            // 最后一个未完成子项消失后，已完成的父项也可能被隐藏。
            let visible = visibleItems(in: rows.filter { !removed.contains($0.id) })
            let next = visible.last { previous.contains($0.id) } ?? visible.first
            return .init(
                selectionManager: self, before: state, after: .init(focusing: next?.id, focusesText: selectedItemIds.count <= 1))
        }
    }
}

private extension TodoSelectionHistoryContext {
    var canRestoreDeferredState: Bool {
        switch self {
        case .ephemeral: false
        case .mainWindow, .longTerm, .menuBar: true
        }
    }
}
