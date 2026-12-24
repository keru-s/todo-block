//
//  TodoBackupImportApplyTests.swift
//  todo blockTests
//
//  Created by Codex on 2026/8/26.
//

import SwiftData
import XCTest
@testable import todo_block

@MainActor
final class TodoBackupImportApplyTests: XCTestCase {
    private enum SimulatedSaveFailure: Error {
        case unavailable
    }

    private var modelContainer: ModelContainer?
    private var temporaryDirectory: URL?

    override func setUp() async throws {
        let container = try TestStore.memory()
        modelContainer = container
        TodoStore.shared.reset()
        TodoStore.shared.initialize(with: container.mainContext)

        let directory = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        temporaryDirectory = directory
    }

    override func tearDown() async throws {
        TodoStore.shared.reset()
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
        modelContainer = nil
    }

    func testConfirmedImportAppliesPlanPreservesTimestampsAndCreatesRecoveryPoint() throws {
        let store = TodoStore.shared
        let recoveryStore = try makeRecoveryStore()
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)

        let existing = store.createItem(title: "local", dayDate: localDate)
        existing.createdAt = baseTime.addingTimeInterval(-100)
        existing.updatedAt = baseTime
        XCTAssertTrue(store.flushPendingChangesSync())
        XCTAssertTrue(store.canUndo)

        let importedCreatedAt = baseTime.addingTimeInterval(-200)
        let importedUpdatedAt = baseTime.addingTimeInterval(100)
        let addedID = UUID()
        let localSection = try XCTUnwrap(store.validDaySections.first)
        let document = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(200),
            items: [
                TodoBackupItem(
                    id: existing.id,
                    title: "imported newer",
                    isCompleted: true,
                    indentLevel: 1,
                    sortOrder: 20,
                    containerKind: .scheduled,
                    dayDate: date,
                    createdAt: importedCreatedAt,
                    updatedAt: importedUpdatedAt
                ),
                TodoBackupItem(
                    id: addedID,
                    title: "added",
                    isCompleted: false,
                    indentLevel: 0,
                    sortOrder: 30,
                    containerKind: .scheduled,
                    dayDate: date,
                    createdAt: importedCreatedAt.addingTimeInterval(10),
                    updatedAt: importedUpdatedAt.addingTimeInterval(10)
                )
            ],
            daySections: [
                TodoBackupDaySection(
                    id: UUID(),
                    date: date,
                    title: "Imported day",
                    sortOrder: localSection.sortOrder,
                    createdAt: localSection.createdAt,
                    updatedAt: importedUpdatedAt
                )
            ]
        )
        let plan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )

        let result = try TodoBackupWorkflow.applyImport(
            plan: plan,
            into: store,
            recoveryStore: recoveryStore
        )

        XCTAssertEqual(result, .applied)
        let updated = try XCTUnwrap(store.todoItemsCache[existing.id])
        XCTAssertEqual(updated.title, "imported newer")
        XCTAssertTrue(updated.isCompleted)
        XCTAssertEqual(updated.indentLevel, 1)
        XCTAssertEqual(updated.sortOrder, 20)
        XCTAssertEqual(updated.createdAt, importedCreatedAt)
        XCTAssertEqual(updated.updatedAt, importedUpdatedAt)

        let added = try XCTUnwrap(store.todoItemsCache[addedID])
        XCTAssertEqual(added.id, addedID)
        XCTAssertEqual(added.createdAt, importedCreatedAt.addingTimeInterval(10))
        XCTAssertEqual(added.updatedAt, importedUpdatedAt.addingTimeInterval(10))
        XCTAssertFalse(store.canUndo)
        XCTAssertFalse(store.canRedo)
        XCTAssertTrue(recoveryStore.hasRecoveryPoint)

        let checkpoint = try recoveryStore.loadRecoveryPoint()
        let checkpointExisting = try XCTUnwrap(checkpoint.items.first { $0.id == existing.id })
        XCTAssertEqual(checkpointExisting.title, "local")
        XCTAssertNil(checkpoint.items.first { $0.id == addedID })
    }

    func testConfirmedImportCreatesRestorableRecoveryPointWhenDirectoryContainsSpaces() throws {
        let store = TodoStore.shared
        let root = try XCTUnwrap(temporaryDirectory)
        let recoveryStore = TodoBackupRecoveryStore(
            directoryURL: root.appending(
                path: "Application Support/BackupRecovery",
                directoryHint: .isDirectory
            )
        )
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)
        let local = store.createItem(title: "before import", dayDate: localDate)
        local.updatedAt = baseTime
        XCTAssertTrue(store.flushPendingChangesSync())

        let document = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(200),
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "after import",
                    isCompleted: false,
                    indentLevel: local.indentLevel,
                    sortOrder: local.sortOrder,
                    containerKind: local.containerKind,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(100)
                )
            ],
            daySections: store.validDaySections.map { TodoBackupWorkflow.snapshot(section: $0) }
        )
        let plan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )

        XCTAssertEqual(
            try TodoBackupWorkflow.applyImport(
                plan: plan,
                into: store,
                recoveryStore: recoveryStore
            ),
            .applied
        )
        XCTAssertTrue(recoveryStore.hasRecoveryPoint)
        XCTAssertEqual(try recoveryStore.loadRecoveryPoint().items.first?.title, "before import")
    }

    func testUnsavedPersistenceFailureBlocksImportBeforeCreatingRecoveryPoint() throws {
        let store = TodoStore.shared
        let recoveryStore = try makeRecoveryStore()
        store.saveStatus = .unsaved
        let plan = try emptyPlan(store: store)

        XCTAssertThrowsError(
            try TodoBackupWorkflow.applyImport(
                plan: plan,
                into: store,
                recoveryStore: recoveryStore
            )
        )
        XCTAssertFalse(recoveryStore.hasRecoveryPoint)
        XCTAssertEqual(store.saveStatus, .unsaved)
    }

    func testQueuedLocalSaveIsFlushedBeforeImportCreatesRecoveryPoint() throws {
        let store = TodoStore.shared
        let recoveryStore = try makeRecoveryStore()
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)
        let local = store.createItem(title: "queued local", dayDate: localDate)
        local.updatedAt = baseTime
        XCTAssertEqual(store.saveStatus, .queued)

        var saveCount = 0
        store.saveAction = { context in
            saveCount += 1
            try context.save()
        }
        let document = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(200),
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "imported after flush",
                    isCompleted: false,
                    indentLevel: 0,
                    sortOrder: local.sortOrder,
                    containerKind: .scheduled,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(100)
                )
            ],
            daySections: store.validDaySections.map { TodoBackupWorkflow.snapshot(section: $0) }
        )
        let plan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )

        XCTAssertEqual(
            try TodoBackupWorkflow.applyImport(
                plan: plan,
                into: store,
                recoveryStore: recoveryStore
            ),
            .applied
        )

        XCTAssertEqual(saveCount, 2)
        XCTAssertEqual(store.todoItemsCache[local.id]?.title, "imported after flush")
        XCTAssertEqual(try recoveryStore.loadRecoveryPoint().items.first?.title, "queued local")
    }

    func testRecoveryPointCreationFailureBlocksImportBeforeMutation() throws {
        let store = TodoStore.shared
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)
        let local = store.createItem(title: "local", dayDate: localDate)
        local.updatedAt = baseTime
        XCTAssertTrue(store.flushPendingChangesSync())

        let blockedDirectory = try XCTUnwrap(temporaryDirectory)
        try Data("not a directory".utf8).write(to: blockedDirectory)
        let recoveryStore = TodoBackupRecoveryStore(directoryURL: blockedDirectory)
        let document = TodoBackupDocument(
            exportedAt: baseTime,
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "should not apply",
                    isCompleted: false,
                    indentLevel: 0,
                    sortOrder: local.sortOrder,
                    containerKind: .scheduled,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(100)
                )
            ],
            daySections: store.validDaySections.map { TodoBackupWorkflow.snapshot(section: $0) }
        )
        let plan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )

        XCTAssertThrowsError(
            try TodoBackupWorkflow.applyImport(
                plan: plan,
                into: store,
                recoveryStore: recoveryStore
            )
        )
        XCTAssertEqual(local.title, "local")
    }

    func testSaveFailureRollsBackAllImportedChangesAndPreservesPreviousRecoveryPoint() throws {
        let store = TodoStore.shared
        let recoveryStore = try makeRecoveryStore()
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)
        let local = store.createItem(title: "before", dayDate: localDate)
        local.updatedAt = baseTime
        XCTAssertTrue(store.flushPendingChangesSync())

        let olderCheckpoint = TodoBackupWorkflow.makeExportDocument(
            from: store,
            exportedAt: baseTime.addingTimeInterval(-100)
        )
        try recoveryStore.stage(olderCheckpoint)
        try recoveryStore.promoteStaged()

        let addedID = UUID()
        let document = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(200),
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "after",
                    isCompleted: false,
                    indentLevel: 0,
                    sortOrder: local.sortOrder,
                    containerKind: .scheduled,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(100)
                ),
                TodoBackupItem(
                    id: addedID,
                    title: "new",
                    isCompleted: false,
                    indentLevel: 0,
                    sortOrder: local.sortOrder + 1,
                    containerKind: .scheduled,
                    dayDate: date,
                    createdAt: baseTime,
                    updatedAt: baseTime.addingTimeInterval(100)
                )
            ],
            daySections: store.validDaySections.map { TodoBackupWorkflow.snapshot(section: $0) }
        )
        let plan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )

        store.saveAction = { _ in throw SimulatedSaveFailure.unavailable }

        XCTAssertThrowsError(
            try TodoBackupWorkflow.applyImport(
                plan: plan,
                into: store,
                recoveryStore: recoveryStore
            )
        )
        XCTAssertEqual(store.todoItemsCache[local.id]?.title, "before")
        XCTAssertNil(store.todoItemsCache[addedID])
        XCTAssertEqual(store.saveStatus, .saved)

        let retainedCheckpoint = try recoveryStore.loadRecoveryPoint()
        XCTAssertEqual(retainedCheckpoint, olderCheckpoint)
    }

    func testFailedImportWithCleanupFailureThenOrdinaryEditAndRestartPreservesPreviousRecoveryPoint() throws {
        let store = TodoStore.shared
        let recoveryDirectory = try XCTUnwrap(temporaryDirectory).appending(
            path: "recovery",
            directoryHint: .isDirectory
        )
        let recoveryStore = TodoBackupRecoveryStore(
            directoryURL: recoveryDirectory,
            discardStagedOverride: {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o500],
                    ofItemAtPath: recoveryDirectory.path()
                )
                return false
            }
        )
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)
        let local = store.createItem(title: "before", dayDate: localDate)
        local.updatedAt = baseTime
        XCTAssertTrue(store.flushPendingChangesSync())

        let previousCheckpoint = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(-100),
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "older recovery",
                    isCompleted: false,
                    indentLevel: local.indentLevel,
                    sortOrder: local.sortOrder,
                    containerKind: local.containerKind,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(-100)
                )
            ],
            daySections: []
        )
        try recoveryStore.stage(previousCheckpoint)
        try recoveryStore.promoteStaged()

        let document = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(200),
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "imported",
                    isCompleted: false,
                    indentLevel: local.indentLevel,
                    sortOrder: local.sortOrder,
                    containerKind: local.containerKind,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(100)
                )
            ],
            daySections: store.validDaySections.map { TodoBackupWorkflow.snapshot(section: $0) }
        )
        let plan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )

        store.saveAction = { _ in throw SimulatedSaveFailure.unavailable }

        XCTAssertThrowsError(
            try TodoBackupWorkflow.applyImport(
                plan: plan,
                into: store,
                recoveryStore: recoveryStore
            )
        )

        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: recoveryDirectory.path()
        )
        store.saveAction = nil

        let ordinary = store.createItem(title: "ordinary edit", dayDate: localDate)
        XCTAssertTrue(store.flushPendingChangesSync())
        XCTAssertEqual(ordinary.title, "ordinary edit")

        let restartedRecoveryStore = TodoBackupRecoveryStore(directoryURL: recoveryDirectory)
        XCTAssertTrue(TodoBackupWorkflow.reconcileRecoveryPoint(
            in: store, recoveryStore: restartedRecoveryStore
        ))

        XCTAssertEqual(
            try restartedRecoveryStore.loadRecoveryPoint(),
            previousCheckpoint,
            "失败导入遗留的 pending 不得在重启时覆盖旧恢复点"
        )
    }

    func testFailedImportCannotResurrectCheckpointFromCompletedRestore() throws {
        let store = TodoStore.shared
        let recoveryStore = try makeRecoveryStore()
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)
        let local = store.createItem(title: "restored data", dayDate: localDate)
        local.updatedAt = baseTime
        XCTAssertTrue(store.flushPendingChangesSync())

        let consumedCheckpoint = TodoBackupWorkflow.makeExportDocument(from: store)
        try recoveryStore.stage(consumedCheckpoint)
        try recoveryStore.promoteStaged()
        let token = try recoveryStore.stageConsumption()
        let modelContext = try XCTUnwrap(store.modelContext)
        modelContext.autosaveEnabled = false
        try recoveryStore.stageConsumptionState(token: token, in: modelContext)
        try modelContext.save()
        modelContext.autosaveEnabled = true
        XCTAssertFalse(recoveryStore.hasRecoveryPoint)

        let document = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(200),
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "failed import",
                    isCompleted: false,
                    indentLevel: local.indentLevel,
                    sortOrder: local.sortOrder,
                    containerKind: local.containerKind,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(100)
                )
            ],
            daySections: store.validDaySections.map { TodoBackupWorkflow.snapshot(section: $0) }
        )
        let plan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )
        store.saveAction = { _ in throw SimulatedSaveFailure.unavailable }

        XCTAssertThrowsError(
            try TodoBackupWorkflow.applyImport(
                plan: plan,
                into: store,
                recoveryStore: recoveryStore
            )
        )

        XCTAssertEqual(store.todoItemsCache[local.id]?.title, "restored data")
        XCTAssertFalse(recoveryStore.hasRecoveryPoint)
        XCTAssertThrowsError(
            try TodoBackupWorkflow.restoreLatestImportCheckpoint(
                into: store,
                recoveryStore: recoveryStore
            )
        )
    }

    func testSecondIdenticalImportIsNoOpAndDoesNotReplaceRecoveryPoint() throws {
        let store = TodoStore.shared
        let recoveryStore = try makeRecoveryStore()
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)
        let local = store.createItem(title: "before", dayDate: localDate)
        local.updatedAt = baseTime
        XCTAssertTrue(store.flushPendingChangesSync())

        let document = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(100),
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "after",
                    isCompleted: false,
                    indentLevel: 0,
                    sortOrder: local.sortOrder,
                    containerKind: .scheduled,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(50)
                )
            ],
            daySections: store.validDaySections.map { TodoBackupWorkflow.snapshot(section: $0) }
        )

        let firstPlan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )
        XCTAssertEqual(
            try TodoBackupWorkflow.applyImport(
                plan: firstPlan,
                into: store,
                recoveryStore: recoveryStore
            ),
            .applied
        )
        let firstCheckpoint = try recoveryStore.loadRecoveryPoint()
        XCTAssertEqual(firstCheckpoint.items.first?.title, "before")

        let secondPlan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )
        XCTAssertEqual(
            try TodoBackupWorkflow.applyImport(
                plan: secondPlan,
                into: store,
                recoveryStore: recoveryStore
            ),
            .noChanges
        )
        XCTAssertEqual(try recoveryStore.loadRecoveryPoint(), firstCheckpoint)
    }

    func testEmptyBackupApplyIsNoOpAndPreservesLocalOnlyData() throws {
        let store = TodoStore.shared
        let recoveryStore = try makeRecoveryStore()
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let local = store.createItem(title: "keep local", dayDate: localDate)
        let localSection = try XCTUnwrap(store.validDaySections.first)
        XCTAssertTrue(store.flushPendingChangesSync())

        let document = TodoBackupDocument(
            exportedAt: Date(timeIntervalSince1970: 1_787_000_000),
            items: [],
            daySections: []
        )
        let plan = try TodoBackupWorkflow.previewImport(
            data: TodoBackupCodec.encode(document),
            into: store
        )
        XCTAssertEqual(plan.localOnlyItemIDs, [local.id])
        XCTAssertEqual(plan.localOnlyDaySectionDates, [date])

        XCTAssertEqual(
            try TodoBackupWorkflow.applyImport(
                plan: plan,
                into: store,
                recoveryStore: recoveryStore
            ),
            .noChanges
        )
        XCTAssertEqual(store.validTodoItems.map(\.id), [local.id])
        XCTAssertEqual(store.validDaySections.map(\.id), [localSection.id])
        XCTAssertEqual(local.title, "keep local")
        XCTAssertFalse(recoveryStore.hasRecoveryPoint)
    }

    func testWorkflowPreviewAdaptsCurrentStoreSnapshot() throws {
        let store = TodoStore.shared
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)
        let local = store.createItem(title: "local", dayDate: localDate)
        local.createdAt = baseTime.addingTimeInterval(-100)
        local.updatedAt = baseTime
        XCTAssertTrue(store.flushPendingChangesSync())

        let document = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(200),
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "imported newer",
                    isCompleted: false,
                    indentLevel: local.indentLevel,
                    sortOrder: local.sortOrder,
                    containerKind: .scheduled,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(100)
                )
            ],
            daySections: store.validDaySections.map { TodoBackupWorkflow.snapshot(section: $0) }
        )

        let plan = try TodoBackupWorkflow.previewImport(
            data: TodoBackupCodec.encode(document),
            into: store
        )

        XCTAssertEqual(plan.updates.map(\.id), [local.id])
        XCTAssertEqual(plan.updates.first?.local.title, "local")
        XCTAssertEqual(plan.unchangedDaySectionDates, [date])
        XCTAssertEqual(local.title, "local")
    }

    func testApplyReplansAgainstCurrentStoreAndRejectsStalePreview() throws {
        let store = TodoStore.shared
        let recoveryStore = try makeRecoveryStore()
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let baseTime = Date(timeIntervalSince1970: 1_787_000_000)
        let local = store.createItem(title: "local", dayDate: localDate)
        local.createdAt = baseTime.addingTimeInterval(-100)
        local.updatedAt = baseTime
        XCTAssertTrue(store.flushPendingChangesSync())

        let document = TodoBackupDocument(
            exportedAt: baseTime.addingTimeInterval(200),
            items: [
                TodoBackupItem(
                    id: local.id,
                    title: "imported",
                    isCompleted: false,
                    indentLevel: local.indentLevel,
                    sortOrder: local.sortOrder,
                    containerKind: .scheduled,
                    dayDate: date,
                    createdAt: local.createdAt,
                    updatedAt: baseTime.addingTimeInterval(100)
                )
            ],
            daySections: store.validDaySections.map { TodoBackupWorkflow.snapshot(section: $0) }
        )
        let plan = try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )
        XCTAssertEqual(plan.updates.map(\.id), [local.id])

        local.title = "changed after preview"
        local.updatedAt = baseTime.addingTimeInterval(300)

        XCTAssertThrowsError(
            try TodoBackupWorkflow.applyImport(
                plan: plan,
                into: store,
                recoveryStore: recoveryStore
            )
        ) { error in
            guard let importError = error as? TodoBackupImportError else {
                XCTFail("Unexpected error: \(error)")
                return
            }
            guard case .stalePreview = importError else {
                XCTFail("Unexpected import error: \(importError)")
                return
            }
        }
        XCTAssertEqual(local.title, "changed after preview")
        XCTAssertFalse(recoveryStore.hasRecoveryPoint)
    }

    func testMalformedFileIsRejectedWithoutMutation() throws {
        let store = TodoStore.shared
        let date = TodoBackupCalendarDate(year: 2026, month: 8, day: 26)
        let localDate = try XCTUnwrap(date.date())
        let local = store.createItem(title: "keep local", dayDate: localDate)
        XCTAssertTrue(store.flushPendingChangesSync())

        XCTAssertThrowsError(
            try TodoBackupWorkflow.previewImport(
                data: Data(#"{"format":"todo-block-backup","version":1,"items":["#.utf8),
                into: store
            )
        )
        XCTAssertEqual(store.validTodoItems.map(\.id), [local.id])
        XCTAssertEqual(local.title, "keep local")
    }

    private func makeRecoveryStore() throws -> TodoBackupRecoveryStore {
        let root = try XCTUnwrap(temporaryDirectory)
        return TodoBackupRecoveryStore(
            directoryURL: root.appending(path: "recovery", directoryHint: .isDirectory)
        )
    }

    private func emptyPlan(store: TodoStore) throws -> TodoBackupMergePlan {
        let document = TodoBackupWorkflow.makeExportDocument(from: store)
        return try TodoBackupImportPlanner.makePlan(
            document: document,
            localSnapshot: TodoBackupWorkflow.makeLocalSnapshot(from: store)
        )
    }
}

extension TodoBackupImportApplyTests {
    func testImportRejectsReusingLocalGroupIDForDifferentDate() throws {
        let store = TodoStore.shared
        let first = store.createItem(title: "original", dayDate: .now)
        let section = try XCTUnwrap(store.daySection(on: first.dayDate))
        let next = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: first.dayDate))
        let incoming = TodoItem(title: "incoming", dayDate: next)
        let group = DaySection(id: section.id, date: next, title: "incoming")
        let doc = TodoBackupDocument(
            exportedAt: .now, items: [TodoBackupWorkflow.snapshot(item: incoming)],
            daySections: [TodoBackupWorkflow.snapshot(section: group)])
        let data = try TodoBackupCodec.encode(doc)
        XCTAssertThrowsError(try TodoBackupWorkflow.previewImport(data: data, into: store))
        XCTAssertEqual(store.items(for: first.dayDate).map(\.id), [first.id])
        XCTAssertNil(store.daySection(on: next))
    }

    func testInvalidLocalCheckpointBlocksOverwriteAndPreservesPreviousRecoveryPoint() throws {
        let store = TodoStore.shared
        let recovery = try makeRecoveryStore()
        let item = store.createItem(title: "local", dayDate: .now)
        let previous = TodoBackupWorkflow.makeExportDocument(from: store)
        try recovery.stage(previous)
        try recovery.promoteStaged()
        let group = try XCTUnwrap(store.daySection(on: item.dayDate))
        store.daySectionsCache.removeValue(forKey: group.id)
        modelContainer?.mainContext.delete(group)
        XCTAssertTrue(store.flushPendingChangesSync())

        let incoming = TodoItem(id: item.id, title: "overwrite", dayDate: item.dayDate,
                                updatedAt: item.updatedAt.addingTimeInterval(60))
        let doc = TodoBackupDocument(
            exportedAt: .now, items: [TodoBackupWorkflow.snapshot(item: incoming)], daySections: previous.daySections)
        let plan = try TodoBackupWorkflow.previewImport(data: TodoBackupCodec.encode(doc), into: store)
        XCTAssertThrowsError(try TodoBackupWorkflow.applyImport(plan: plan, into: store, recoveryStore: recovery)) {
            guard case TodoBackupImportError.recoveryPointCreationFailed = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual(item.title, "local")
        XCTAssertNil(store.daySection(on: item.dayDate))
        XCTAssertEqual(try recovery.loadRecoveryPoint(), previous)
    }

    func testImportWithoutScheduledItemsDoesNotCreateOrCleanUpEmptyDays() throws {
        let store = TodoStore.shared
        let recovery = try makeRecoveryStore()
        let existing = store.getOrCreateTodaySection()
        let empty = TodoBackupDaySection(
            id: UUID(), date: .init(year: 2022, month: 1, day: 2), title: "empty", sortOrder: 0,
            createdAt: .now, updatedAt: .now)
        let doc = TodoBackupDocument(exportedAt: .now, items: [], daySections: [empty])
        let plan = try TodoBackupWorkflow.previewImport(data: TodoBackupCodec.encode(doc), into: store)
        XCTAssertFalse(plan.hasDataChanges)
        XCTAssertTrue(plan.previewContent.removedDates.isEmpty)
        XCTAssertEqual(plan.previewKeptLocalCount, 1)
        XCTAssertEqual(try TodoBackupWorkflow.applyImport(plan: plan, into: store, recoveryStore: recovery), .noChanges)
        XCTAssertEqual(store.validDaySections.map(\.id), [existing.id])
        XCTAssertFalse(recovery.hasRecoveryPoint)
    }

    func testPreviewMatchesFinalSectionsAfterMovingLastScheduledItem() throws {
        let store = TodoStore.shared
        let recovery = try makeRecoveryStore()
        let first = TodoBackupCalendarDate(year: 2026, month: 12, day: 31)
        let next = TodoBackupCalendarDate(year: 2027, month: 1, day: 1)
        let day = try XCTUnwrap(first.date())
        for keepSibling in [false, true] {
            for importOldSection in [false, true] {
                store.reset()
                let container = try TestStore.memory()
                store.initialize(with: container.mainContext)
                let item = store.createItem(title: "moving", dayDate: day)
                if keepSibling { _ = store.createItem(title: "stays", dayDate: day) }
                XCTAssertTrue(store.flushPendingChangesSync())
                let stamp = item.updatedAt.addingTimeInterval(60)
                let incoming = TodoBackupItem(
                    id: item.id, title: item.title, isCompleted: false, indentLevel: 0, sortOrder: item.sortOrder,
                    containerKind: .scheduled, dayDate: next, createdAt: item.createdAt, updatedAt: stamp)
                let dates = importOldSection ? [first, next] : [next]
                let document = TodoBackupDocument(exportedAt: stamp, items: [incoming], daySections: dates.map {
                    TodoBackupDaySection(id: UUID(), date: $0, title: "imported", sortOrder: 1,
                                         createdAt: stamp, updatedAt: stamp)
                })
                let plan = try TodoBackupWorkflow.previewImport(data: TodoBackupCodec.encode(document), into: store)
                XCTAssertEqual(plan.previewContent.removedDates, keepSibling ? [] : [first])
                XCTAssertEqual(plan.previewKeptLocalCount, keepSibling ? (importOldSection ? 1 : 2) : 0)
                XCTAssertEqual(plan.previewUpdateCount, keepSibling && importOldSection ? 2 : 1)
                XCTAssertEqual(plan.previewContent.daySectionUpdates.count, keepSibling && importOldSection ? 1 : 0)
                XCTAssertEqual(try TodoBackupWorkflow.applyImport(plan: plan, into: store, recoveryStore: recovery), .applied)
                XCTAssertEqual(store.items(for: try XCTUnwrap(next.date())).count, 1)
                XCTAssertEqual(store.daySection(on: day) != nil, keepSibling)
                try TodoBackupWorkflow.restoreLatestImportCheckpoint(into: store, recoveryStore: recovery)
                XCTAssertEqual(store.items(for: day).count, keepSibling ? 2 : 1)
            }
        }
    }
}
