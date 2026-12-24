import Foundation

struct TodoSelectionState: Equatable {
    var focusedItemId: UUID?
    var selectedItemIds: Set<UUID>
    var lastSelectedId: UUID?
    var cursorPosition: Int
    var textSelectionLength = 0
    var focusesText = true
}

extension TodoSelectionState {
    init(selectionManager: SelectionManager) { self = selectionManager.state }

    init(focusing itemId: UUID?, cursorPosition: Int = 0, focusesText: Bool = true) {
        self.init(
            focusedItemId: itemId, selectedItemIds: itemId.map { [$0] } ?? [], lastSelectedId: itemId,
            cursorPosition: cursorPosition, focusesText: focusesText)
    }
}
