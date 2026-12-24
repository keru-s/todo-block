import Foundation

enum TodoClipboardScope: Equatable {
    case scheduledMonth(year: Int, month: Int)
    case longTerm
    case day(Date)

    static var today: Self { .day(Calendar.current.startOfDay(for: .now)) }

    var isDaily: Bool {
        if case .day = self { return true }
        return false
    }
}

struct TodoClipboardSelectionSnapshot: Equatable {
    let focusedItemId: UUID?
    let selectedItemIds: Set<UUID>
}

struct TodoClipboardImportResult: Equatable {
    let createdItemIds: [UUID]
    let focusedItemId: UUID
}
