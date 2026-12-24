import Foundation

struct TodoTextSelection: Equatable {
    let location, length: Int

    init(location: Int, length: Int) {
        self.location = max(0, location)
        self.length = max(0, length)
    }

    init(_ range: NSRange) { self.init(location: range.location, length: range.length) }

    var range: NSRange { NSRange(location: location, length: length) }
}

struct TodoSelectionState: Equatable {
    var focusedItemId: UUID?
    var selectedItemIds: Set<UUID>
    var lastSelectedId: UUID?
    var cursorPosition: Int
    var textSelectionLength = 0
    var focusesText = true
}

extension TodoSelectionState {
    func editing(_ range: TodoTextSelection) -> Self {
        var copy = self
        copy.cursorPosition = range.location
        copy.textSelectionLength = range.length
        copy.focusesText = true
        return copy
    }

    init(selectionManager: SelectionManager) { self = selectionManager.state }

    init(focusing itemId: UUID?, cursorPosition: Int = 0, focusesText: Bool = true) {
        self.init(
            focusedItemId: itemId, selectedItemIds: itemId.map { [$0] } ?? [], lastSelectedId: itemId,
            cursorPosition: cursorPosition, focusesText: focusesText)
    }
}
