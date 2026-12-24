import Foundation
import OSLog
import Observation
import SwiftData

enum TodoSaveStatus: Equatable {
    /// 当前没有待写入的用户修改。
    case saved
    /// 正常合并保存等待中；这是安静的后台状态，不向用户显示警告。
    case queued
    /// 最近一次实际写入失败，用户看到的最新状态仍在内存中等待重试。
    case unsaved
}

/// 单例数据存储，内存缓存 + 异步持久化
/// 主窗口和菜单栏共享此实例，实现数据同步
@MainActor @Observable final class TodoStore {
    static let shared = TodoStore()

    @ObservationIgnored static let logger = Logger(subsystem: "com.insight.to-do-block", category: "persistence")

    private(set) var todoItemsCache: [UUID: TodoItem] = [:]
    @ObservationIgnored var lastSectionID: UUID?
    var daySectionsCache: [UUID: DaySection] = [:]

    /// 刷新触发器：每次数据变化时递增，强制依赖它的视图刷新
    var refreshTrigger: Int = 0

    /// 最近一次持久化失败的错误。失败不会撤回已经应用的用户修改。
    var lastSaveError: Error?

    /// 当前保存状态。只有 `.unsaved` 需要向用户持续提示。
    var saveStatus: TodoSaveStatus = .saved

    var hasUnsavedChanges: Bool { saveStatus == .unsaved }

    let undoManager = TodoUndoManager()
    let textEditSession = TodoTextEditSession()

    @ObservationIgnored var modelContext: ModelContext?

    @ObservationIgnored var saveTask: Task<Void, Never>?

    @ObservationIgnored var saveDeadline = ContinuousClock.now

    /// 保存失败后的自动重试间隔。测试可缩短该间隔以稳定验证重试行为。
    @ObservationIgnored var saveRetryInterval: Duration = .seconds(2)

    /// 本地可替换的写盘入口，生产环境默认直接使用 SwiftData。
    @ObservationIgnored var saveAction: (@MainActor (ModelContext) throws -> Void)?

    private init() {}

    /// 初始化并从数据库加载数据到缓存
    func initialize(with modelContext: ModelContext) {
        let switching = self.modelContext !== modelContext
        if switching, self.modelContext != nil { clearCachesAndState() }
        // 同一上下文可能刚回滚，也可能还有未保存的修改。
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

    /// 用于测试：重置状态
    func reset() {
        TodoHistoryPresentationCoordinator.shared.resetForTesting()
        ActiveListCommandCoordinator.shared.resetForTesting()
        resetSaving()
        modelContext = nil
        saveAction = nil
        saveRetryInterval = .seconds(2)
        clearCachesAndState()
    }

    /// 执行撤销操作
    @discardableResult func undo() -> Bool {
        flushPendingTextEdit()
        return undoManager.undo(displayScope: .all, store: self) != nil
    }

    /// 由当前入口执行撤销；结果只描述发生了什么，展示由外层自行决定。
    @discardableResult func undo(displayScope: TodoHistoryDisplayScope) -> TodoHistoryExecutionResult? {
        flushPendingTextEdit()
        return undoManager.undo(displayScope: displayScope, store: self)
    }

    /// 执行重做操作
    @discardableResult func redo() -> Bool {
        flushPendingTextEdit()
        return undoManager.redo(displayScope: .all, store: self) != nil
    }

    /// 由当前入口执行恢复；结果只描述发生了什么，展示由外层自行决定。
    @discardableResult func redo(displayScope: TodoHistoryDisplayScope) -> TodoHistoryExecutionResult? {
        flushPendingTextEdit()
        return undoManager.redo(displayScope: displayScope, store: self)
    }

    /// 是否有可撤销的操作
    var canUndo: Bool { textEditSession.hasPendingSegment || undoManager.canUndo }

    /// 是否有可重做的操作
    var canRedo: Bool { undoManager.canRedo }

    @discardableResult func flushPendingTextEdit() -> Bool { textEditSession.flush(store: self) }

    /// 备份导入和恢复可批量修改日期或容器。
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

    /// 获取今日待办
    func todayItems() -> [TodoItem] {
        _ = refreshTrigger
        return items(for: Date())
    }

    /// 获取长期列表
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

    /// 获取某月最新日期（仅 scheduled 容器）
    func latestScheduledDate(year: Int, month: Int) -> Date? {
        let calendar = Calendar.current
        return validTodoItems.filter {
            $0.containerKind == .scheduled && calendar.component(.year, from: $0.dayDate) == year
                && calendar.component(.month, from: $0.dayDate) == month
        }.map { calendar.startOfDay(for: $0.dayDate) }.max()
    }

    /// 目标月份为空时，用今天日号夹紧到目标月份天数
    func fallbackDateForEmptyMonth(year: Int, month: Int, today: Date = .now) -> Date {
        let calendar = Calendar.current
        let day = calendar.component(.day, from: today)

        var monthComponents = DateComponents()
        monthComponents.year = year
        monthComponents.month = month
        monthComponents.day = 1

        guard let monthStart = calendar.date(from: monthComponents) else { return calendar.startOfDay(for: today) }

        let maxDay = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 28
        monthComponents.day = min(day, maxDay)
        let targetDate = calendar.date(from: monthComponents) ?? monthStart
        return calendar.startOfDay(for: targetDate)
    }

    /// 获取某月的最后一项（优先该月最新 DaySection 日期 -> 该日期最后一项）
    func tailItemForScheduledMonth(year: Int, month: Int) -> (date: Date, tailItem: TodoItem?) {
        if let latestSectionDate = sections(year: year, month: month).first?.date {
            let normalizedDate = Calendar.current.startOfDay(for: latestSectionDate)
            return (normalizedDate, items(for: normalizedDate).last)
        }

        if let latestDate = latestScheduledDate(year: year, month: month) { return (latestDate, items(for: latestDate).last) }

        let fallbackDate = fallbackDateForEmptyMonth(year: year, month: month)
        return (fallbackDate, nil)
    }

    /// 获取某月的所有 DaySection
    func sections(year: Int, month: Int) -> [DaySection] {
        let calendar = Calendar.current
        return validDaySections.filter { section in
            let y = calendar.component(.year, from: section.date)
            let m = calendar.component(.month, from: section.date)
            return y == year && m == month
        }.sorted { $0.date > $1.date }
    }
}
