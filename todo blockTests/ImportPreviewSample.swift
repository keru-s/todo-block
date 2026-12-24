import Foundation
#if canImport(todo_block)
@testable import todo_block
#endif

@MainActor
enum ImportPreviewSample: String, CaseIterable {
    case differences = "更新与冲突"
    case additions = "只有新增"
    case unchanged = "无变化"

    func plan() throws -> TodoBackupMergePlan {
        let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let day = TodoBackupCalendarDate(date: now)
        let earlier = now.addingTimeInterval(-3600)
        let first = UUID()
        let second = UUID()
        let third = UUID()

        func item(_ id: UUID, _ title: String, order: Double, updatedAt: Date) -> TodoBackupItem {
            TodoBackupItem(
                id: id, title: title, isCompleted: false, indentLevel: 0,
                sortOrder: order, containerKind: .scheduled, dayDate: day,
                createdAt: earlier, updatedAt: updatedAt
            )
        }

        func section(_ title: String, _ updatedAt: Date) -> TodoBackupDaySection {
            TodoBackupDaySection(
                id: UUID(), date: day, title: title, sortOrder: 1, createdAt: earlier, updatedAt: updatedAt
            )
        }

        let document = TodoBackupDocument(exportedAt: now, items: [
            item(first, "核对第二批冲印样张", order: 1, updatedAt: now),
            item(second, "联系展厅", order: 2, updatedAt: earlier),
            item(third, "准备展签", order: 3, updatedAt: now),
            item(UUID(), "打印开幕邀请函", order: 4, updatedAt: now)
        ], daySections: [section("布展日", now)])

        let local: TodoBackupLocalSnapshot
        switch self {
        case .differences:
            local = TodoBackupLocalSnapshot(items: [
                item(first, "核对冲印样张", order: 1, updatedAt: earlier),
                item(second, "确认开幕时间", order: 2, updatedAt: now),
                item(third, "准备展签和导览手册", order: 5, updatedAt: now)
            ], daySections: [section("展览筹备", earlier)])
        case .additions:
            local = TodoBackupLocalSnapshot(items: [], daySections: [])
        case .unchanged:
            local = TodoBackupLocalSnapshot(items: document.items, daySections: document.daySections)
        }
        return try TodoBackupImportPlanner.makePlan(document: document, localSnapshot: local)
    }
}
