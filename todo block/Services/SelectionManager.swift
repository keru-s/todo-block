//
//  SelectionManager.swift
//  todo block
//
//  Created by Claude on 2026/1/17.
//

import SwiftData
import SwiftUI

enum VerticalMoveDirection: Equatable {
    case up
    case down
}

enum TodoSelectionHistoryContext: Hashable {
    case mainWindow
    case longTerm
    case menuBar
    case ephemeral(UUID)
}

private final class WeakSelectionManager {
    weak var value: SelectionManager?

    init(_ value: SelectionManager) {
        self.value = value
    }
}

/// 集中管理多选、焦点移动、删除等逻辑
@MainActor
@Observable
final class SelectionManager {
    private static var historyManagers: [TodoSelectionHistoryContext: WeakSelectionManager] = [:]
    private static var deferredHistoryStates: [TodoSelectionHistoryContext: TodoSelectionState] = [:]

    let historyContext: TodoSelectionHistoryContext

    // MARK: - 状态属性

    /// 当前列表的导航范围。菜单栏始终显示全部，主窗口按偏好更新，不随撤销回滚。
    var hidesCompletedItems = false

    func visibleItems(in items: [TodoItem]) -> [TodoItem] {
        guard hidesCompletedItems else { return items }
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(in: items)
        let hidden = TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: levels) { items[$0].isCompleted }
        return items.indices.compactMap { hidden.contains($0) ? nil : items[$0] }
    }

    private(set) var focusedItemId: UUID?
    private(set) var selectedItemIds: Set<UUID> = []

    // Shift多选时的锚点
    private(set) var lastSelectedId: UUID?
    private var dragAnchorId: UUID?
    private var dragSelectionBefore: TodoSelectionState?
    private(set) var isDragSelecting: Bool = false

    // 光标位置
    private(set) var cursorPosition: Int = 0
    private(set) var textSelectionLength: Int = 0
    private(set) var preferredHorizontalOffset: CGFloat?
    private(set) var verticalMoveDirection: VerticalMoveDirection?

    /// 焦点是否为文字编辑焦点。条目级操作（如多选删除）的承接态置为
    /// false：焦点行持有行级焦点、不进入文字编辑（见 CONTEXT.md
    /// 「文字编辑状态」）。任何文字编辑意图（点击标题、键盘移动焦点、
    /// 撤销恢复到文字状态）都会将其置回 true。
    private(set) var focusesText: Bool = true

    init(historyContext: TodoSelectionHistoryContext = .ephemeral(UUID())) {
        self.historyContext = historyContext
    }

    func activateHistoryContext() {
        Self.historyManagers = Self.historyManagers.filter { $0.value.value != nil }
        Self.historyManagers[historyContext] = WeakSelectionManager(self)
        if let deferredState = Self.deferredHistoryStates.removeValue(forKey: historyContext) {
            restore(deferredState)
        }
    }

    static func activeManager(for context: TodoSelectionHistoryContext) -> SelectionManager? {
        historyManagers[context]?.value
    }

    static func applyHistoryState(
        _ state: TodoSelectionState,
        for context: TodoSelectionHistoryContext
    ) {
        if let selectionManager = activeManager(for: context) {
            selectionManager.restore(state)
        } else if context.canRestoreDeferredState {
            deferredHistoryStates[context] = state
        }
    }

    static func clearDeferredHistoryStates() {
        deferredHistoryStates.removeAll()
    }

    /// 历史与规则结果交付完整状态；不归一化合法的多选/文字焦点组合。
    func restore(_ state: TodoSelectionState) {
        focusedItemId = state.focusedItemId
        selectedItemIds = state.selectedItemIds
        lastSelectedId = state.lastSelectedId
        cursorPosition = state.cursorPosition
        textSelectionLength = state.textSelectionLength
        focusesText = state.focusesText
        preferredHorizontalOffset = nil
        verticalMoveDirection = nil
    }

    func selectAll(orderedItemIds: [UUID]) {
        guard let first = orderedItemIds.first else { return }
        selectedItemIds = Set(orderedItemIds)
        if focusedItemId.map(selectedItemIds.contains) != true {
            focusedItemId = first
        }
        lastSelectedId = first
        textSelectionLength = 0
    }

    func recordTextEdit(itemId: UUID, selection: TodoTextSelection) {
        focusedItemId = itemId
        selectedItemIds = [itemId]
        lastSelectedId = itemId
        updateTextSelection(selection)
    }

    /// 被动选区变化不接管列表，也不改变选择的待办或焦点模式。
    func updateTextSelection(_ selection: TodoTextSelection) {
        cursorPosition = selection.location
        textSelectionLength = selection.length
    }

    // MARK: - 选择逻辑

    /// 处理点击选择
    /// - Parameters:
    ///   - item: 被点击的待办事项
    ///   - allItems: 当前视图上下文中展示的所有待办事项（有序）
    ///   - shiftPressed: 是否按下了 Shift 键
    ///   - isCommandPressed: 是否按下了 Command 键 (预留)
    func handleSelect(
        item: TodoItem, allItems: [TodoItem], shiftPressed: Bool, cursorPosition: Int? = nil
    ) {
        isDragSelecting = false
        dragAnchorId = nil
        preferredHorizontalOffset = nil
        verticalMoveDirection = nil
        focusesText = true

        if let pos = cursorPosition {
            self.cursorPosition = pos
            textSelectionLength = 0
        }

        if shiftPressed, let lastId = lastSelectedId {
            // Shift 范围选择
            if let startIndex = allItems.firstIndex(where: { $0.id == lastId }),
                let endIndex = allItems.firstIndex(where: { $0.id == item.id })
            {
                let range = min(startIndex, endIndex)...max(startIndex, endIndex)
                for i in range {
                    selectedItemIds.insert(allItems[i].id)
                }
            }
        } else {
            // 单选
            selectedItemIds = [item.id]
            lastSelectedId = item.id
        }

        // 无论如何，焦点跟随点击
        focusedItemId = item.id
    }

    /// 长按开始：以当前 item 为锚点开始连续多选
    func beginDragSelection(item: TodoItem, allItems: [TodoItem], cursorPosition: Int? = nil) {
        if dragSelectionBefore == nil {
            dragSelectionBefore = TodoSelectionState(selectionManager: self)
        }
        preferredHorizontalOffset = nil
        verticalMoveDirection = nil

        if let pos = cursorPosition {
            self.cursorPosition = pos
            textSelectionLength = 0
        }

        isDragSelecting = true
        dragAnchorId = item.id
        lastSelectedId = item.id
        focusedItemId = item.id
        selectedItemIds = [item.id]
        textSelectionLength = 0
    }

    /// 长按拖拽更新：按锚点与当前命中项形成连续范围
    func updateDragSelection(to item: TodoItem, allItems: [TodoItem]) {
        guard isDragSelecting, let anchorId = dragAnchorId else { return }
        guard
            let anchorIndex = allItems.firstIndex(where: { $0.id == anchorId }),
            let targetIndex = allItems.firstIndex(where: { $0.id == item.id })
        else { return }

        let range = min(anchorIndex, targetIndex)...max(anchorIndex, targetIndex)
        selectedItemIds = Set(range.map { allItems[$0].id })
        focusedItemId = item.id
    }

    /// 长按拖拽结束
    func endDragSelection() {
        isDragSelecting = false
        dragAnchorId = nil
        dragSelectionBefore = nil
    }

    func captureDragSelectionBefore() {
        guard isDragSelecting == false, dragSelectionBefore == nil else { return }
        dragSelectionBefore = TodoSelectionState(selectionManager: self)
    }

    func discardPreparedDragSelection() {
        guard isDragSelecting == false else { return }
        dragSelectionBefore = nil
    }

    func cancelDragSelection() {
        if let dragSelectionBefore {
            restore(dragSelectionBefore)
        }
        isDragSelecting = false
        dragAnchorId = nil
        self.dragSelectionBefore = nil
    }

    /// 清除所有选择
    func clearSelection() {
        if selectedItemIds.count > 1 {
            selectedItemIds.removeAll()
        }
    }

    func clearAllSelection() {
        selectedItemIds.removeAll()
        focusedItemId = nil
        lastSelectedId = nil
        textSelectionLength = 0
        preferredHorizontalOffset = nil
        verticalMoveDirection = nil
        focusesText = true
    }

    // MARK: - 焦点移动

    /// 移动焦点到上一项
    /// - Parameters:
    ///   - item: 当前 item
    ///   - allItems: 所有 items
    ///   - cursorPosition: 光标位置（可选，不传则使用当前保存的位置）
    func moveFocusUp(
        from item: TodoItem,
        allItems: [TodoItem],
        cursorPosition: Int? = nil,
        preferredHorizontalOffset: CGFloat? = nil
    ) {
        guard let currentIndex = allItems.firstIndex(where: { $0.id == item.id }),
            currentIndex > 0
        else { return }

        let targetItem = allItems[currentIndex - 1]
        if let pos = cursorPosition {
            self.cursorPosition = pos
            textSelectionLength = 0
        }
        setFocusAndSelect(
            targetItem,
            verticalMoveDirection: .up,
            preferredHorizontalOffset: preferredHorizontalOffset
        )
    }

    /// 移动焦点到下一项
    /// - Parameters:
    ///   - item: 当前 item
    ///   - allItems: 所有 items
    ///   - cursorPosition: 光标位置（可选，不传则使用当前保存的位置）
    func moveFocusDown(
        from item: TodoItem,
        allItems: [TodoItem],
        cursorPosition: Int? = nil,
        preferredHorizontalOffset: CGFloat? = nil
    ) {
        guard let currentIndex = allItems.firstIndex(where: { $0.id == item.id }),
            currentIndex + 1 < allItems.count
        else { return }

        let targetItem = allItems[currentIndex + 1]
        if let pos = cursorPosition {
            self.cursorPosition = pos
            textSelectionLength = 0
        }
        setFocusAndSelect(
            targetItem,
            verticalMoveDirection: .down,
            preferredHorizontalOffset: preferredHorizontalOffset
        )
    }

    /// 直接设置焦点并选中
    private func setFocusAndSelect(
        _ item: TodoItem,
        verticalMoveDirection: VerticalMoveDirection? = nil,
        preferredHorizontalOffset: CGFloat? = nil
    ) {
        focusedItemId = item.id
        selectedItemIds = [item.id]
        lastSelectedId = item.id
        focusesText = true
        self.verticalMoveDirection = verticalMoveDirection
        self.preferredHorizontalOffset = preferredHorizontalOffset
    }

    /// 从外部（如撤销/重做）恢复焦点
    func restoreFocus(to itemId: UUID?) {
        focusedItemId = itemId
        textSelectionLength = 0
        preferredHorizontalOffset = nil
        verticalMoveDirection = nil
        focusesText = true
        if let itemId {
            selectedItemIds = [itemId]
            lastSelectedId = itemId
        } else {
            selectedItemIds.removeAll()
            lastSelectedId = nil
        }
    }

    // MARK: - 删除逻辑

    /// 删除当前选中的项目，并自动计算下一个焦点
    /// - Parameters:
    ///   - store: TodoStore 实例
    ///   - allItemsLookup: 一个闭包，用于获取某一天的所有 items（用于计算上下文）
    @discardableResult
    func deleteSelectedItems(store: TodoStore, allItemsLookup: (Date) -> [TodoItem]) -> Bool {
        deleteItems(
            selectedItemIds,
            store: store,
            allItemsLookup: { item in allItemsLookup(item.dayDate) }
        )
    }

    @discardableResult
    func deleteItems(_ itemIds: Set<UUID>, store: TodoStore) -> Bool {
        deleteItems(
            itemIds,
            store: store,
            allItemsLookup: { item in store.items(in: store.destination(for: item)) }
        )
    }

    private func deleteItems(
        _ itemIds: Set<UUID>,
        store: TodoStore,
        allItemsLookup: (TodoItem) -> [TodoItem]
    ) -> Bool {
        guard itemIds.isEmpty == false else { return false }

        let itemsToDelete = itemIds.compactMap { id in store.todoItemsCache[id] }
        guard itemsToDelete.count == itemIds.count else { return false }
        let selectionBefore = TodoSelectionState(selectionManager: self)
        var deletedItemIds = Set<UUID>()
        let selectedByDestination = Dictionary(grouping: itemsToDelete) {
            store.destination(for: $0).normalized
        }
        for selectedItems in selectedByDestination.values {
            guard let representative = selectedItems.first else { continue }
            deletedItemIds.formUnion(
                TodoHierarchyBlockEngine.itemIdsCoveredByBlocks(
                    rootedAt: Set(selectedItems.map(\.id)),
                    in: allItemsLookup(representative)
                )
            )
        }
        // 优先以当前焦点作为删除锚点；否则使用选中项中排序最靠前的项
        let firstSelectedId: UUID? =
            if let focusedItemId, itemIds.contains(focusedItemId) {
                focusedItemId
            } else {
                itemsToDelete
                    .sorted {
                        if Calendar.current.isDate($0.dayDate, inSameDayAs: $1.dayDate) {
                            return $0.sortOrder < $1.sortOrder
                        }
                        return $0.dayDate < $1.dayDate
                    }
                    .first?.id
            }

        // 计算下一个焦点
        // 我们只需要根据第一个被删除的项目来决定焦点去向即可
        var nextFocusId: UUID? = nil

        if let firstSelectedId,
            let firstItemToDelete = store.todoItemsCache[firstSelectedId]
        {
            let allItems = allItemsLookup(firstItemToDelete)

            if let firstIndex = allItems.firstIndex(where: { $0.id == firstItemToDelete.id }) {
                // 1. 尝试向上找最近未被删除的
                for i in stride(from: firstIndex - 1, through: 0, by: -1) {
                    if !deletedItemIds.contains(allItems[i].id) {
                        nextFocusId = allItems[i].id
                        break
                    }
                }

                // 2. 如果上面没了，尝试向下找
                if nextFocusId == nil {
                    for i in (firstIndex + 1)..<allItems.count {
                        if !deletedItemIds.contains(allItems[i].id) {
                            nextFocusId = allItems[i].id
                            break
                        }
                    }
                }
            }
        }

        let selectionTransition = TodoSelectionTransition(
            selectionManager: self,
            before: selectionBefore,
            after: TodoSelectionState(
                focusing: nextFocusId,
                // 多选删除是条目级操作：保留项以条目级焦点承接（行持焦、
                // 无文字光标）；单条删除保持文字编辑惯例。
                focusesText: selectionBefore.selectedItemIds.count <= 1
            )
        )
        return store.deleteItemsAsBatch(itemsToDelete, selectionTransition: selectionTransition)
    }
}

private extension TodoSelectionHistoryContext {
    var canRestoreDeferredState: Bool {
        switch self {
        case .ephemeral:
            false
        case .mainWindow, .longTerm, .menuBar:
            true
        }
    }
}
