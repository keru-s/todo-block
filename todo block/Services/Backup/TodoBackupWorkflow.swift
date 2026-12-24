import Foundation
import SwiftData

enum TodoBackupImportApplyResult: Equatable, Sendable { case noChanges, applied }

@MainActor enum TodoBackupWorkflow {
    /// 尽力完成上次中断的导入/消费，再判断恢复资格。这个入口可能整理文件，
    /// 不代表一次精确恢复；真正导入和恢复仍由各自严格的执行入口报告失败。
    static func reconcileRecoveryPoint(in store: TodoStore, recoveryStore: TodoBackupRecoveryStore, calendar: Calendar = .current)
        -> Bool
    {
        do {
            let currentDocument = makeExportDocument(from: store, calendar: calendar)
            if let modelContext = store.modelContext {
                try recoveryStore.reconcileInterruptedConsumption(modelContext: modelContext)
            }
            try recoveryStore.reconcileInterruptedImport(currentDocument: currentDocument)
        } catch {
            // 整理失败不等于恢复点不可用；未晋升但仍可读取的 pending 必须保留。
            // 消费及失败标记的保护规则仍由 recoveryStore 统一判断。
        }
        return recoveryStore.hasRecoveryPoint
    }

    static func exportData(from store: TodoStore, exportedAt: Date = .now, calendar: Calendar = .current) throws -> Data {
        try TodoBackupCodec.encode(makeExportDocument(from: store, exportedAt: exportedAt, calendar: calendar))
    }

    static func makeExportDocument(from store: TodoStore, exportedAt: Date = .now, calendar: Calendar = .current)
        -> TodoBackupDocument
    {
        // 与普通用户动作一样，先结束当前连续输入段，确保导出的就是界面此刻的最新状态。
        store.flushPendingTextEdit()

        let localSnapshot = makeLocalSnapshot(from: store, calendar: calendar)

        return TodoBackupDocument(
            exportedAt: exportedAt, items: localSnapshot.items.sorted(by: backupItemPrecedes),
            daySections: localSnapshot.daySections.sorted(by: backupSectionPrecedes))
    }

    static func previewImport(data: Data, into store: TodoStore, calendar: Calendar = .current) throws -> TodoBackupMergePlan {
        let document = try TodoBackupCodec.decode(data)
        return try TodoBackupImportPlanner.makePlan(
            document: document, localSnapshot: makeLocalSnapshot(from: store, calendar: calendar))
    }

    static func makeLocalSnapshot(from store: TodoStore, calendar: Calendar = .current) -> TodoBackupLocalSnapshot {
        TodoBackupLocalSnapshot(
            items: store.validTodoItems.map { snapshot(item: $0, calendar: calendar) },
            daySections: store.validDaySections.map { snapshot(section: $0, calendar: calendar) })
    }

    static func applyImport(
        plan: TodoBackupMergePlan, into store: TodoStore, recoveryStore: TodoBackupRecoveryStore, calendar: Calendar = .current
    ) throws -> TodoBackupImportApplyResult {
        let write = TodoBackupMutationSafety(store: store, calendar: calendar, operation: .importBackup)
        try write.prepare()
        let local = makeLocalSnapshot(from: store, calendar: calendar)
        guard try TodoBackupImportPlanner.makePlan(document: plan.sourceDocument, localSnapshot: local) == plan else {
            throw TodoBackupImportError.stalePreview
        }
        guard plan.hasDataChanges else { return .noChanges }

        return try write.withContext { context in
            let checkpoint = makeExportDocument(from: store, calendar: calendar)
            do {
                try recoveryStore.reconcileInterruptedConsumption(modelContext: context)
                try recoveryStore.stage(checkpoint)
            } catch { throw TodoBackupImportError.recoveryPointCreationFailed(error.localizedDescription) }
            try write.commit(in: context, cleanup: { recoveryStore.discardStaged() }) {
                for day in plan.daySectionAdditions { try write.apply(day, to: nil, in: context) }
                for day in plan.daySectionUpdates { try write.apply(day.imported, to: day.local.id, in: context) }
                for item in plan.additions { try write.apply(item, to: nil, in: context) }
                for item in plan.updates { try write.apply(item.imported, to: item.local.id, in: context) }
                store.cleanupAllOrphanSections()
            }
            store.undoManager.clear()
            // 写盘已成功。晋升失败时 loadRecoveryPoint 优先读取 pending。
            try? recoveryStore.promoteStaged()
            return .applied
        }
    }

    static func restoreLatestImportCheckpoint(
        into store: TodoStore, recoveryStore: TodoBackupRecoveryStore, calendar: Calendar = .current
    ) throws {
        let write = TodoBackupMutationSafety(store: store, calendar: calendar, operation: .exactRestore)
        try write.prepare()
        let original = makeExportDocument(from: store, calendar: calendar)
        let checkpoint = try recoveryStore.loadRecoveryPoint()
        try TodoBackupImportPlanner.validate(checkpoint)
        try write.withContext { context in
            @MainActor func replace(with document: TodoBackupDocument) throws {
                let ids = Set(document.items.map(\.id)), days = Set(document.daySections.map(\.id))
                for item in store.validTodoItems where !ids.contains(item.id) {
                    store.uncache(item)
                    context.delete(item)
                }
                for item in document.items { try write.apply(item, to: item.id, in: context) }
                for day in store.validDaySections where !days.contains(day.id) {
                    store.daySectionsCache.removeValue(forKey: day.id)
                    context.delete(day)
                }
                for day in document.daySections { try write.apply(day, to: day.id, in: context) }
            }

            do {
                let token = try recoveryStore.stageConsumption()
                try recoveryStore.stageConsumptionState(token: token, in: context)
            } catch {
                recoveryStore.discardConsumptionStage()
                throw error
            }
            try write.commit(in: context, cleanup: recoveryStore.discardConsumptionStage) { try replace(with: checkpoint) }
            do { try recoveryStore.consumeRecoveryPoint() } catch {
                // 消费标记未落盘，先尝试恢复操作前的内容。若补偿也失败，以最后成功提交的恢复结果为准。
                do {
                    try write.commit(in: context) {
                        try replace(with: original)
                        try recoveryStore.clearConsumptionState(in: context)
                    }
                    recoveryStore.discardConsumptionStage()
                    store.initialize(with: context)
                } catch {
                    store.undoManager.clear()
                    return
                }
                throw error
            }
            try? recoveryStore.clearConsumptionState(in: context)
            try? context.save()
            store.undoManager.clear()
        }
    }

    static func defaultExportFilename(exportedAt: Date = .now, calendar: Calendar = .current) -> String {
        let date = TodoBackupCalendarDate(date: exportedAt, calendar: calendar)
        return "TodoBlock-Backup-\(date.canonicalString).json"
    }

    static func snapshot(item: TodoItem, calendar: Calendar = .current) -> TodoBackupItem {
        TodoBackupItem(
            id: item.id, title: item.title, isCompleted: item.isCompleted, indentLevel: item.indentLevel,
            sortOrder: item.sortOrder, containerKind: item.containerKind,
            dayDate: TodoBackupCalendarDate(date: item.dayDate, calendar: calendar), createdAt: item.createdAt,
            updatedAt: item.updatedAt)
    }

    static func snapshot(section: DaySection, calendar: Calendar = .current) -> TodoBackupDaySection {
        TodoBackupDaySection(
            id: section.id, date: TodoBackupCalendarDate(date: section.date, calendar: calendar), title: section.title,
            sortOrder: section.sortOrder, createdAt: section.createdAt, updatedAt: section.updatedAt)
    }

    private static func backupItemPrecedes(_ lhs: TodoBackupItem, _ rhs: TodoBackupItem) -> Bool {
        if lhs.containerKind != rhs.containerKind { return lhs.containerKind.rawValue < rhs.containerKind.rawValue }
        if lhs.dayDate.canonicalString != rhs.dayDate.canonicalString {
            return lhs.dayDate.canonicalString < rhs.dayDate.canonicalString
        }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func backupSectionPrecedes(_ lhs: TodoBackupDaySection, _ rhs: TodoBackupDaySection) -> Bool {
        if lhs.date.canonicalString != rhs.date.canonicalString { return lhs.date.canonicalString < rhs.date.canonicalString }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
