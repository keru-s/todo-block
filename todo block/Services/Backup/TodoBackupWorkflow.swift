import Foundation
import SwiftData

enum TodoBackupImportApplyResult: Equatable, Sendable { case noChanges, applied }

@MainActor enum TodoBackupWorkflow {
    static func reconcileRecoveryPoint(in store: TodoStore, recoveryStore: TodoBackupRecoveryStore, calendar: Calendar = .current)
        -> Bool
    {
        let document = makeExportDocument(from: store, calendar: calendar)
        if let context = store.modelContext, (try? recoveryStore.reconcileInterruptedConsumption(modelContext: context)) == nil {
            return recoveryStore.hasRecoveryPoint
        }
        try? recoveryStore.reconcileInterruptedImport(currentDocument: document)
        return recoveryStore.hasRecoveryPoint
    }

    static func exportData(from store: TodoStore, exportedAt: Date = .now, calendar: Calendar = .current) throws -> Data {
        try TodoBackupCodec.encode(makeExportDocument(from: store, exportedAt: exportedAt, calendar: calendar))
    }

    static func makeExportDocument(from store: TodoStore, exportedAt: Date = .now, calendar: Calendar = .current)
        -> TodoBackupDocument
    {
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
                try TodoBackupImportPlanner.validate(checkpoint)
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
            @MainActor func restoreOriginalAfterFailedConsumption() -> Bool {
                do {
                    try write.commit(in: context) {
                        try replace(with: original)
                        try recoveryStore.clearConsumptionState(in: context)
                    }
                    recoveryStore.discardConsumptionStage()
                    store.initialize(with: context)
                    return true
                } catch { return false }
            }
            do { try recoveryStore.consumeRecoveryPoint() } catch {
                if restoreOriginalAfterFailedConsumption() { throw error }
                store.undoManager.clear()
                return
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
