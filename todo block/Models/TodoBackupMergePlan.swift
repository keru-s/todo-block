import Foundation

nonisolated struct TodoBackupLocalSnapshot: Equatable, Sendable {
    let items: [TodoBackupItem]
    let daySections: [TodoBackupDaySection]
}

enum TodoBackupMergeReason: Equatable, Sendable {
    case importedNewer, localNewer, equalTimestampConflict

    var displayText: String {
        switch self {
        case .importedNewer: "导入版本更新时间较新"
        case .localNewer: "本地版本更新时间较新"
        case .equalTimestampConflict: "更新时间相同但内容不同，保留本地"
        }
    }
}

struct TodoBackupFieldDifference: Equatable, Identifiable, Sendable {
    enum Field: String, Sendable {
        case title = "标题", completion = "完成状态", indent = "层级", order = "顺序"
        case container = "容器", day = "所属日期", created = "创建时间", updated = "更新时间"
    }
    let field: Field
    let localValue, importedValue: String

    var id: Field { field }
    var fieldName: String { field.rawValue }
}

struct TodoBackupItemChange: Equatable, Identifiable, Sendable {
    let local, imported: TodoBackupItem
    let reason: TodoBackupMergeReason
    let differences: [TodoBackupFieldDifference]
    let hasStructuralDifference: Bool

    var id: UUID { imported.id }
}

struct TodoBackupDaySectionChange: Equatable, Identifiable, Sendable {
    let local, imported: TodoBackupDaySection
    let reason: TodoBackupMergeReason
    let differences: [TodoBackupFieldDifference]

    var id: TodoBackupCalendarDate { imported.date }
}

struct TodoBackupMergePlan: Equatable, Sendable {
    let sourceDocument: TodoBackupDocument

    let additions: [TodoBackupItem]
    let updates: [TodoBackupItemChange]
    let keptLocal: [TodoBackupItemChange]
    let localOnlyItemIDs: [UUID]
    let unchangedItemIDs: [UUID]

    let daySectionAdditions: [TodoBackupDaySection]
    let daySectionUpdates: [TodoBackupDaySectionChange]
    let daySectionsKeptLocal: [TodoBackupDaySectionChange]
    let localOnlyDaySectionDates: [TodoBackupCalendarDate]
    let unchangedDaySectionDates: [TodoBackupCalendarDate]
    let removedDaySections: [TodoBackupDaySection]
    let hasDataChanges: Bool

    var additionCount: Int { additions.count }
    var updateCount: Int { updates.count }

    var previewAdditionCount: Int { additions.count + daySectionAdditions.count }
    var previewUpdateCount: Int { updates.count + daySectionUpdates.count }
    var previewKeptLocalCount: Int {
        keptLocal.count + localOnlyItemIDs.count + daySectionsKeptLocal.count + localOnlyDaySectionDates.count
    }
    var previewUnchangedCount: Int { unchangedItemIDs.count + unchangedDaySectionDates.count }

    var previewContent: TodoBackupImportPreviewContent {
        TodoBackupImportPreviewContent(
            additionCount: previewAdditionCount, keptLocalCount: previewKeptLocalCount, unchangedCount: previewUnchangedCount,
            itemUpdates: updates, itemsKeptLocal: keptLocal, daySectionUpdates: daySectionUpdates,
            daySectionsKeptLocal: daySectionsKeptLocal, removedDates: removedDaySections.map(\.date))
    }
}

struct TodoBackupImportPreviewContent: Equatable, Sendable {
    let additionCount, keptLocalCount, unchangedCount: Int
    let itemUpdates: [TodoBackupItemChange]
    let itemsKeptLocal: [TodoBackupItemChange]
    let daySectionUpdates: [TodoBackupDaySectionChange]
    let daySectionsKeptLocal: [TodoBackupDaySectionChange]
    let removedDates: [TodoBackupCalendarDate]

    var updateCount: Int { itemUpdates.count + daySectionUpdates.count }

    var hasTodoDetails: Bool { itemUpdates.isEmpty == false || itemsKeptLocal.isEmpty == false }

    var hasDaySectionDetails: Bool { daySectionUpdates.isEmpty == false || daySectionsKeptLocal.isEmpty == false }

    var hasReviewDetails: Bool { hasTodoDetails || hasDaySectionDetails || !removedDates.isEmpty }
}
