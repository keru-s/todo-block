import Foundation
import SwiftData

@Model final class DaySection {
    @Attribute(.unique) var id: UUID = UUID()
    var date: Date = Date()
    var title: String = ""
    var sortOrder: Double = 0
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    init(
        id: UUID = UUID(), date: Date = Date(), title: String? = nil, sortOrder: Double = 0, createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        let startOfDay = Calendar.current.startOfDay(for: date)
        self.date = startOfDay
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        if let customTitle = title {
            self.title = customTitle
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd"
            self.title = formatter.string(from: startOfDay)
        }
    }
    var year: Int { Calendar.current.component(.year, from: date) }
    var month: Int { Calendar.current.component(.month, from: date) }
}
