import Foundation
import SwiftData

nonisolated enum TodoContainerKind: String, Codable, CaseIterable, Sendable {
    case scheduled, longTermUrgent
    case longTermImportant = "longTermNonUrgent"
}

@Model final class TodoItem {
    static let maxIndentLevel = 4

    @Attribute(.unique) var id: UUID = UUID()
    var title: String = ""
    var isCompleted: Bool = false
    var indentLevel: Int = 0
    var sortOrder: Double = 0
    var containerKindRaw: String = TodoContainerKind.scheduled.rawValue
    var dayDate: Date = Date()
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var containerKind: TodoContainerKind {
        get { TodoContainerKind(rawValue: containerKindRaw) ?? .scheduled }
        set { containerKindRaw = newValue.rawValue }
    }
    init(
        id: UUID = UUID(), title: String = "", isCompleted: Bool = false, indentLevel: Int = 0, sortOrder: Double = 0,
        containerKindRaw: String = TodoContainerKind.scheduled.rawValue, dayDate: Date = Date(), createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.indentLevel = min(max(indentLevel, 0), Self.maxIndentLevel)
        self.sortOrder = sortOrder
        self.containerKindRaw = containerKindRaw
        self.dayDate = Calendar.current.startOfDay(for: dayDate)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
    func indent() {
        if indentLevel < Self.maxIndentLevel {
            indentLevel += 1
            updatedAt = Date()
        }
    }
    func outdent() {
        if indentLevel > 0 {
            indentLevel -= 1
            updatedAt = Date()
        }
    }
}
