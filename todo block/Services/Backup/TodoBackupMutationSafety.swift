import Foundation
import SwiftData

nonisolated enum BackupOperation: String { case importBackup = "导入", exactRestore = "恢复" }

nonisolated enum TodoBackupImportError: LocalizedError {
    case unsavedChanges(BackupOperation), unableToFlushLocalChanges(BackupOperation)
    case stalePreview, missingModelContext(BackupOperation)
    case invalidCalendarDate(BackupOperation, TodoBackupCalendarDate)
    case recoveryPointCreationFailed(String), persistenceFailed(BackupOperation)

    var errorDescription: String? {
        switch self {
        case .unsavedChanges(let op): "当前有尚未可靠保存的修改。请等待保存恢复正常后再\(op == .importBackup ? "导入备份" : "执行恢复")。"
        case .unableToFlushLocalChanges(let op): "无法先保存当前修改，因此没有开始\(op.rawValue)。"
        case .stalePreview: "本地数据在预览后已经发生变化。请重新选择备份并确认新的导入预览。"
        case .missingModelContext(let op): "本地数据存储尚未准备好，无法\(op == .importBackup ? "导入备份" : "恢复")。"
        case let .invalidCalendarDate(op, date): "\(op == .importBackup ? "备份" : "恢复点")包含无法恢复的所属日期：\(date.canonicalString)"
        case .recoveryPointCreationFailed(let reason): "无法创建导入恢复点，因此没有开始导入。\n\(reason)"
        case .persistenceFailed(let op): "\(op.rawValue)结果无法写入本地存储，已撤回本次\(op.rawValue)。"
        }
    }
}

/// 两种写入共用日期转换、对象写入和保存边界。恢复点的晋升与消费分别由调用者决定。
@MainActor struct TodoBackupMutationSafety {
    typealias Failure = TodoBackupImportError
    let store: TodoStore
    let calendar: Calendar
    let operation: BackupOperation

    func prepare() throws {
        guard !store.hasUnsavedChanges else { throw Failure.unsavedChanges(operation) }
        store.flushPendingTextEdit()
        guard store.flushPendingChangesSync() else { throw Failure.unableToFlushLocalChanges(operation) }
    }

    func withContext<T>(_ body: (ModelContext) throws -> T) throws -> T {
        guard let context = store.modelContext else { throw Failure.missingModelContext(operation) }
        let autosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        return try body(context)
    }

    func commit(in context: ModelContext, cleanup: () -> Void = {}, changes: () throws -> Void) throws {
        do {
            try changes()
            store.bumpRefreshTrigger()
            guard store.flushPendingChangesSync() else { throw Failure.persistenceFailed(operation) }
        } catch {
            context.rollback()
            cleanup()
            store.initialize(with: context)
            throw error
        }
    }

    private func date(_ value: TodoBackupCalendarDate) throws -> Date {
        guard let date = value.date(in: calendar) else { throw Failure.invalidCalendarDate(operation, value) }
        return date
    }

    // 合并按本地身份更新，恢复按备份身份补建。新对象在所有字段就绪后才加入索引。
    func apply(_ source: TodoBackupItem, to localID: UUID?, in context: ModelContext) throws {
        let day = try date(source.dayDate)
        let existing = localID.flatMap { store.todoItemsCache[$0] }.flatMap { store.isValid(model: $0) ? $0 : nil }
        if localID != nil && existing == nil && operation == .importBackup { throw Failure.stalePreview }
        let item = existing ?? TodoItem(id: source.id, dayDate: day)
        item.title = source.title
        item.isCompleted = source.isCompleted
        item.indentLevel = source.indentLevel
        item.sortOrder = source.sortOrder
        item.containerKindRaw = source.containerKind.rawValue
        item.dayDate = day
        item.createdAt = source.createdAt
        item.updatedAt = source.updatedAt
        if existing == nil {
            context.insert(item)
            store.cache(item)
        }
    }

    func apply(_ source: TodoBackupDaySection, to localID: UUID?, in context: ModelContext) throws {
        let day = try date(source.date)
        let existing = localID.flatMap { store.daySectionsCache[$0] }.flatMap { store.isValid(model: $0) ? $0 : nil }
        if localID != nil && existing == nil && operation == .importBackup { throw Failure.stalePreview }
        let section = existing ?? DaySection(id: source.id, date: day, title: source.title)
        section.date = day
        section.title = source.title
        section.sortOrder = source.sortOrder
        section.createdAt = source.createdAt
        section.updatedAt = source.updatedAt
        if existing == nil {
            context.insert(section)
            store.daySectionsCache[section.id] = section
        }
    }
}
