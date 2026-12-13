//
//  TodoEditorSnapshot.swift
//  todo block
//

import Foundation
import CoreGraphics

struct TodoEditorSectionSnapshot: Equatable, Identifiable {
    let id: UUID
    let title: String
    let subtitle: String
    let destination: TodoDropDestination
    let editableDate: Date?
    let allowsAdding: Bool
    private(set) var items: [TodoEditorItemSnapshot]
    private var unfiltered: [TodoEditorItemSnapshot]?

    /// 标题、进度、改期权限和拖放的插入位置始终以完整分组为准。
    var allItems: [TodoEditorItemSnapshot] { unfiltered ?? items }

    func hidingCompleted() -> Self {
        guard unfiltered == nil, items.contains(where: \.isCompleted) else { return self }
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(items.map(\.indentLevel), baseIndentLevel: 0)
        let hidden = TodoHierarchyBlockEngine.hiddenCompletedIndices(normalizedLevels: levels) { items[$0].isCompleted }
        guard !hidden.isEmpty else { return self }
        var result = self
        result.unfiltered = items
        result.items = items.indices.compactMap { hidden.contains($0) ? nil : items[$0] }
        return result
    }

    func sourceIndex(forVisibleIndex index: Int) -> Int {
        guard let unfiltered else { return index }
        guard items.indices.contains(index) else { return unfiltered.count }
        return unfiltered.firstIndex { $0.id == items[index].id } ?? unfiltered.count
    }

    /// 丢到可见父项下时，在下一个同级分支之前插入，避免把已隐藏的行变成新父项。
    func insertionIndex(forVisibleIndex index: Int, indentLevel: Int) -> Int {
        let end = sourceIndex(forVisibleIndex: index)
        guard let unfiltered, indentLevel > 0, index > 0 else { return end }
        let start = sourceIndex(forVisibleIndex: index - 1) + 1
        guard start < end else { return end }
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(unfiltered.map(\.indentLevel), baseIndentLevel: 0)
        return (start..<end).first { levels[$0] < indentLevel } ?? end
    }

    init(
        id: UUID,
        title: String,
        subtitle: String = "",
        destination: TodoDropDestination,
        editableDate: Date? = nil,
        allowsAdding: Bool = true,
        items: [TodoEditorItemSnapshot]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.destination = destination.normalized
        self.editableDate = editableDate
        self.allowsAdding = allowsAdding
        self.items = items
    }

    init(section: DaySection, items: [TodoItem], selectionManager: SelectionManager) {
        id = section.id
        title = section.title
        subtitle = section.date.formatted(.dateTime.year().month().day())
        destination = .scheduled(date: section.date)
        editableDate = section.date
        allowsAdding = true
        self.items = items.map { TodoEditorItemSnapshot(item: $0, selectionManager: selectionManager) }
    }
}

extension Collection where Element == TodoEditorSectionSnapshot {
    var hiddenItemIDs: Set<UUID> {
        let filtered = filter { $0.allItems.count != $0.items.count }
        return Set(filtered.flatMap { $0.allItems.map(\.id) })
            .subtracting(filtered.flatMap { $0.items.map(\.id) })
    }
}

struct TodoEditorItemSnapshot: Equatable, Identifiable {
    let id: UUID
    let title: String
    let isCompleted: Bool
    let indentLevel: Int
    let isSelected: Bool
    let isFocused: Bool
    let cursorPosition: Int
    let textSelectionLength: Int
    let focusesText: Bool
    let preferredHorizontalOffset: CGFloat?
    let verticalMoveDirection: VerticalMoveDirection?

    init(item: TodoItem, selectionManager: SelectionManager) {
        id = item.id
        title = item.title
        isCompleted = item.isCompleted
        indentLevel = item.indentLevel
        isSelected = selectionManager.selectedItemIds.contains(item.id)
        isFocused = selectionManager.focusedItemId == item.id
        cursorPosition = selectionManager.cursorPosition
        textSelectionLength = selectionManager.textSelectionLength
        focusesText = selectionManager.focusesText
        preferredHorizontalOffset = selectionManager.preferredHorizontalOffset
        verticalMoveDirection = selectionManager.verticalMoveDirection
    }
}
