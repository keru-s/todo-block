import Foundation
import SwiftData

@MainActor
struct Samples {
    let model: ModelContainer
    let initialDay: Date
    let nextDayZone: TimeZone

    init() throws {
        precondition(Bundle.main.bundleIdentifier == "com.insight.todo-block.ui-harness")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let now = Date.now
        let hour = utc.component(.hour, from: now)
        let offset = (hour < 12 ? -hour - 2 : 22 - hour) * 3600
        guard let evening = TimeZone(secondsFromGMT: offset),
              let midnight = TimeZone(secondsFromGMT: offset + 7200) else {
            throw SampleError.invalidDate
        }
        NSTimeZone.default = evening
        nextDayZone = midnight
        initialDay = Calendar.current.startOfDay(for: now)
        model = try TodoModelContainerFactory.makeContainer(inMemory: true)
        precondition(model.configurations.allSatisfy(\.isStoredInMemoryOnly))
        let context = model.mainContext
        context.autosaveEnabled = false
        try seed(in: context)
        try context.save()
        TodoStore.shared.initialize(with: context)
    }

    private func seed(in context: ModelContext) throws {
        let calendar = Calendar.current
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: initialDay),
              let start = calendar.dateInterval(of: .month, for: initialDay)?.start else {
            throw SampleError.invalidDate
        }

        func group(
            _ date: Date, title: String? = nil, kind: TodoContainerKind = .scheduled,
            _ rows: [(title: String, indent: Int, done: Bool)]
        ) {
            if kind == .scheduled {
                context.insert(DaySection(date: date, title: title))
            }
            for (index, row) in rows.enumerated() {
                context.insert(TodoItem(
                    title: row.title, isCompleted: row.done, indentLevel: row.indent,
                    sortOrder: Double(index + 1) * 1000, containerKindRaw: kind.rawValue, dayDate: date
                ))
            }
        }

        group(initialDay, [
            ("图册校样", 0, false), ("整理第一卷", 1, false),
            ("寄出第二卷", 1, true), ("联系书店", 0, false)
        ])
        group(yesterday, title: "往期记录 · 核对图册样张、扉页和版权页的文字，确认出版社与印厂的修改意见", [
            ("核对设计稿", 0, false), ("复核字距", 1, true), ("预约会议室", 0, true)
        ])
        for offset in 1...16 {
            guard let month = calendar.date(byAdding: .month, value: -offset, to: start),
                  let early = calendar.date(byAdding: .day, value: 6, to: month),
                  let late = calendar.date(byAdding: .day, value: 18, to: month) else {
                throw SampleError.invalidDate
            }
            group(early, [("每月上旬记录", 0, false)])
            group(late, [("每月下旬记录", 0, false), ("检查装订", 1, false)])
        }
        group(initialDay, kind: .longTermUrgent, [
            ("核实送印日期", 0, false), ("通知编辑部", 1, true)
        ])
        group(initialDay, kind: .longTermImportant, [
            ("整理摄影档案", 0, false), ("海岸篇", 1, false), ("胶片扫描", 2, false),
            ("校色", 3, false), ("对比水面反光与阴影\n核对同一张照片的两种纸样", 4, false)
        ])
    }
}

enum SampleError: Error {
    case invalidDate
    case simulatedSaveFailure
}

/// 两份合成快照只交给预览规划器，不读写备份文件和恢复点。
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
