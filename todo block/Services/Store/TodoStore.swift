import Foundation
import OSLog
import Observation
import SwiftData

enum TodoSaveStatus: Equatable { case saved, queued, unsaved }

@MainActor @Observable final class TodoStore {
    static let shared = TodoStore()

    @ObservationIgnored static let logger = Logger(subsystem: "com.insight.to-do-block", category: "persistence")

    private(set) var todoItemsCache: [UUID: TodoItem] = [:]
    @ObservationIgnored var lastSectionID: UUID?
    var daySectionsCache: [UUID: DaySection] = [:]
    var refreshTrigger: Int = 0

    var lastSaveError: Error?
    var saveStatus: TodoSaveStatus = .saved

    var hasUnsavedChanges: Bool { saveStatus == .unsaved }

    let undoManager = TodoUndoManager()
    let textEditSession = TodoTextEditSession()
    @ObservationIgnored var modelContext: ModelContext?

    @ObservationIgnored var saveTask: Task<Void, Never>?
    @ObservationIgnored var saveDeadline = ContinuousClock.now

    @ObservationIgnored var saveRetryInterval: Duration = .seconds(2)
    @ObservationIgnored var saveAction: (@MainActor (ModelContext) throws -> Void)?

    private init() {}

    func initialize(with modelContext: ModelContext) {
        let switching = self.modelContext !== modelContext
        if switching, self.modelContext != nil { clearCachesAndState() }
        if switching || !modelContext.hasChanges { resetSaving() }
        self.modelContext = modelContext
        let sections = (try? modelContext.fetch(FetchDescriptor<DaySection>())) ?? []
        let items = (try? modelContext.fetch(FetchDescriptor<TodoItem>())) ?? []
        daySectionsCache = Dictionary(sections.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        replaceItems(Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new }))
        refreshTrigger += 1
        if switching { cleanupAllOrphanSections() }
    }

    private func resetSaving() {
        saveTask?.cancel()
        saveTask = nil
        lastSaveError = nil
        saveStatus = .saved
    }

    func reset() {
        TodoHistoryPresentationCoordinator.shared.resetForTesting()
        ActiveListCommandCoordinator.shared.resetForTesting()
        resetSaving()
        modelContext = nil
        saveAction = nil
        saveRetryInterval = .seconds(2)
        clearCachesAndState()
    }

    @discardableResult func undo() -> Bool { undo(displayScope: .all) != nil }

    @discardableResult func undo(displayScope: TodoHistoryDisplayScope) -> TodoHistoryExecutionResult? {
        guard !textEditSession.hasPendingSegment || flushPendingTextEdit() else { return nil }
        return undoManager.undo(displayScope: displayScope, store: self)
    }

    @discardableResult func redo() -> Bool { redo(displayScope: .all) != nil }

    @discardableResult func redo(displayScope: TodoHistoryDisplayScope) -> TodoHistoryExecutionResult? {
        guard !textEditSession.hasPendingSegment || flushPendingTextEdit() else { return nil }
        return undoManager.redo(displayScope: displayScope, store: self)
    }

    var canUndo: Bool { textEditSession.hasPendingSegment || undoManager.canUndo }

    var canRedo: Bool { undoManager.canRedo }

    @discardableResult func flushPendingTextEdit() -> Bool { textEditSession.flush(store: self) }

    func bumpRefreshTrigger() {
        rebuildIndex()
        refreshTrigger += 1
    }

    private func clearCachesAndState() {
        textEditSession.reset()
        SelectionManager.clearDeferredHistoryStates()
        replaceItems([:])
        daySectionsCache.removeAll()
        undoManager.clear()
        refreshTrigger += 1
    }

    func isValid(model: some PersistentModel) -> Bool {
        !model.isDeleted && (modelContext == nil || model.modelContext === modelContext)
    }

    var validTodoItems: [TodoItem] { todoItemsCache.values.filter { isValid(model: $0) } }

    var validDaySections: [DaySection] { daySectionsCache.values.filter { isValid(model: $0) } }

    @ObservationIgnored private var members: [TodoDropDestination: ItemList] = [:]
    @ObservationIgnored private var indexCalendar = Calendar.current
    @ObservationIgnored var pendingDeletionIDs: Set<UUID> = []

    func replaceItems(_ rows: [UUID: TodoItem]) {
        todoItemsCache = rows
        pendingDeletionIDs = Set(modelContext?.deletedModelsArray.compactMap { ($0 as? TodoItem)?.id } ?? [])
        rebuildIndex()
    }

    private func rebuildIndex() {
        indexCalendar = Calendar.current
        members.removeAll(keepingCapacity: true)
        for item in todoItemsCache.values { index(item) }
    }

    private func index(_ item: TodoItem) {
        let key = destination(for: item)
        if members[key] == nil { members[key] = ItemList() }
        members[key]?.insert(item)
    }

    func cache(_ item: TodoItem) {
        todoItemsCache[item.id] = item
        index(item)
    }

    func uncache(_ item: TodoItem) {
        pendingDeletionIDs.insert(item.id)
        todoItemsCache.removeValue(forKey: item.id)
        removeFromIndex(item)
    }

    func removeFromIndex(_ item: TodoItem) {
        let key = destination(for: item)
        if members[key]?.remove(item.id) == true { members[key] = nil }
    }

    func items(for date: Date) -> [TodoItem] { items(in: .scheduled(date: date)) }

    func todayItems() -> [TodoItem] { items(for: .now) }

    func longTermItems(isUrgent: Bool) -> [TodoItem] { items(in: .longTerm(isUrgent: isUrgent)) }

    func destination(for item: TodoItem) -> TodoDropDestination {
        TodoDropDestination(kind: item.containerKind, date: item.dayDate)
    }

    private func list(_ destination: TodoDropDestination) -> ItemList? {
        _ = refreshTrigger
        if Calendar.current != indexCalendar { rebuildIndex() }
        return members[destination.normalized]
    }

    func hasItems(on date: Date) -> Bool { list(.scheduled(date: date))?.hasItems(in: modelContext) == true }

    func orderedRows(in destination: TodoDropDestination) -> [(item: TodoItem, row: TodoItemSnapshot)] {
        list(destination)?.ordered(in: modelContext) ?? []
    }

    func snapshots(in destination: TodoDropDestination) -> [TodoItemSnapshot] { orderedRows(in: destination).map(\.row) }

    func items(in destination: TodoDropDestination) -> [TodoItem] { orderedRows(in: destination).map(\.item) }

    func latestScheduledDate(year: Int, month: Int) -> Date? {
        let calendar = Calendar.current
        return validTodoItems.filter {
            $0.containerKind == .scheduled && calendar.component(.year, from: $0.dayDate) == year
                && calendar.component(.month, from: $0.dayDate) == month
        }.map { calendar.startOfDay(for: $0.dayDate) }.max()
    }

    func fallbackDateForEmptyMonth(year: Int, month: Int, today: Date = .now) -> Date {
        let calendar = Calendar.current
        let day = calendar.component(.day, from: today)

        var monthComponents = DateComponents(year: year, month: month, day: 1)
        guard let monthStart = calendar.date(from: monthComponents) else { return calendar.startOfDay(for: today) }

        let maxDay = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 28
        monthComponents.day = min(day, maxDay)
        let targetDate = calendar.date(from: monthComponents) ?? monthStart
        return calendar.startOfDay(for: targetDate)
    }

    func dropDate(year: Int, month: Int) -> Date {
        sections(year: year, month: month).first?.date ?? latestScheduledDate(year: year, month: month)
            ?? fallbackDateForEmptyMonth(year: year, month: month)
    }

    func sections(year: Int, month: Int) -> [DaySection] {
        let calendar = Calendar.current
        return validDaySections.filter { section in
            let y = calendar.component(.year, from: section.date)
            let m = calendar.component(.month, from: section.date)
            return y == year && m == month
        }.sorted { $0.date > $1.date }
    }
}
