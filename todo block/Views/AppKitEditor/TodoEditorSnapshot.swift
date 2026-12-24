import CoreGraphics
import Foundation
import Observation

struct TodoEditorSectionSnapshot: Equatable, Identifiable {
    let id: UUID
    let title, subtitle: String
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

    init(
        id: UUID, title: String, subtitle: String = "", destination: TodoDropDestination, editableDate: Date? = nil,
        allowsAdding: Bool = true, items: [TodoEditorItemSnapshot]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.destination = destination.normalized
        self.editableDate = editableDate
        self.allowsAdding = allowsAdding
        self.items = items
    }

    func selecting(_ selection: SelectionManager) -> Self {
        var copy = self
        let focus = EditorFocus(selection)
        for i in copy.items.indices { copy.items[i].select(focus) }
        return copy
    }

    init(section: DaySection, items: [TodoItem], selectionManager: SelectionManager? = nil) {
        self.init(section: section, content: items.map { TodoEditorItemSnapshot(item: $0) })
        if let selectionManager { self = selecting(selectionManager) }
    }

    init(section: DaySection, content: [TodoEditorItemSnapshot]) {
        id = section.id
        title = section.title
        subtitle = section.date.formatted(.dateTime.year().month().day())
        destination = .scheduled(date: section.date)
        editableDate = section.date
        allowsAdding = true
        items = content
    }
}

extension Collection where Element == TodoEditorSectionSnapshot {
    var hiddenItemIDs: Set<UUID> {
        let filtered = filter { $0.allItems.count != $0.items.count }
        return Set(filtered.flatMap { $0.allItems.map(\.id) }).subtracting(filtered.flatMap { $0.items.map(\.id) })
    }
}

fileprivate struct EditorFocus {
    let state: TodoSelectionState
    let preferredHorizontalOffset: CGFloat?
    let verticalMoveDirection: VerticalMoveDirection?

    init(_ selection: SelectionManager) {
        state = selection.state
        preferredHorizontalOffset = selection.preferredHorizontalOffset
        verticalMoveDirection = selection.verticalMoveDirection
    }
}

struct TodoEditorItemSnapshot: Equatable, Identifiable {
    let id: UUID
    let title: String
    let isCompleted: Bool
    let indentLevel: Int
    private(set) var isSelected: Bool
    private(set) var isFocused: Bool
    private(set) var cursorPosition: Int
    private(set) var textSelectionLength: Int
    private(set) var focusesText: Bool
    private(set) var preferredHorizontalOffset: CGFloat?
    private(set) var verticalMoveDirection: VerticalMoveDirection?

    init(item: TodoItem, selectionManager: SelectionManager? = nil) {
        self.init(id: item.id, title: item.title, isCompleted: item.isCompleted, indentLevel: item.indentLevel)
        if let selectionManager { select(EditorFocus(selectionManager)) }
    }

    init(row: TodoItemSnapshot) {
        self.init(id: row.id, title: row.title, isCompleted: row.isCompleted, indentLevel: row.indentLevel)
    }

    private init(id: UUID, title: String, isCompleted: Bool, indentLevel: Int) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.indentLevel = indentLevel
        isSelected = false
        isFocused = false
        cursorPosition = 0
        textSelectionLength = 0
        focusesText = true
    }

    fileprivate mutating func select(_ focus: EditorFocus) {
        let selectionManager = focus.state
        isSelected = selectionManager.selectedItemIds.contains(id)
        isFocused = selectionManager.focusedItemId == id
        cursorPosition = selectionManager.cursorPosition
        textSelectionLength = selectionManager.textSelectionLength
        focusesText = selectionManager.focusesText
        preferredHorizontalOffset = focus.preferredHorizontalOffset
        verticalMoveDirection = focus.verticalMoveDirection
    }
}
