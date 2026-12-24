//
//  TodoStore.swift
//  todo block
//
//  Created by Claude on 2026/1/17.
//

import Foundation
import OSLog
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
@MainActor
@Observable
final class TodoStore {
    static let shared = TodoStore()

    @ObservationIgnored
    static let logger = Logger(subsystem: "com.insight.to-do-block", category: "persistence")

    // MARK: - 内存缓存
    private(set) var todoItemsCache: [UUID: TodoItem] = [:]
    @ObservationIgnored var lastSectionID: UUID?
    var daySectionsCache: [UUID: DaySection] = [:]

    /// 刷新触发器：每次数据变化时递增，强制依赖它的视图刷新
    var refreshTrigger: Int = 0

    /// 最近一次持久化失败的错误。失败不会撤回已经应用的用户修改。
    var lastSaveError: Error?

    /// 当前保存状态。只有 `.unsaved` 需要向用户持续提示。
    var saveStatus: TodoSaveStatus = .saved

    var hasUnsavedChanges: Bool {
        saveStatus == .unsaved
    }

    // MARK: - 撤销管理

    let undoManager = TodoUndoManager()
    let textEditSession = TodoTextEditSession()

    // MARK: - 内部状态（@ObservationIgnored，extension 跨文件需要访问）

    @ObservationIgnored
    var modelContext: ModelContext?

    @ObservationIgnored
    var saveTask: Task<Void, Never>?

    @ObservationIgnored
    let saveDebounceInterval: TimeInterval = 0.3

    /// 保存失败后的自动重试间隔。测试可缩短该间隔以稳定验证重试行为。
    @ObservationIgnored
    var saveRetryInterval: Duration = .seconds(2)

    /// 本地可替换的写盘入口，生产环境默认直接使用 SwiftData。
    @ObservationIgnored
    var saveAction: (@MainActor (ModelContext) throws -> Void)?

    private init() {}

    // MARK: - 初始化

    /// 初始化并从数据库加载数据到缓存
    func initialize(with modelContext: ModelContext) {
        if self.modelContext === modelContext {
            // 备份流程回滚后也会重载同一上下文。只有确实没有待保存修改时才清除保存状态。
            if !modelContext.hasChanges {
                saveTask?.cancel()
                saveTask = nil
                lastSaveError = nil
                saveStatus = .saved
            }
            loadFromDatabase()
            return
        }
        if self.modelContext != nil {
            clearCachesAndState(clearUndo: true)
        }
        saveTask?.cancel()
        self.modelContext = modelContext
        lastSaveError = nil
        saveStatus = .saved
        loadFromDatabase()
        cleanupAllOrphanSections()
    }

    /// 用于测试：重置状态
    func reset() {
        textEditSession.reset()
        TodoHistoryPresentationCoordinator.shared.resetForTesting()
        ActiveListCommandCoordinator.shared.resetForTesting()
        saveTask?.cancel()
        saveTask = nil
        modelContext = nil
        lastSaveError = nil
        saveStatus = .saved
        saveAction = nil
        saveRetryInterval = .seconds(2)
        clearCachesAndState(clearUndo: true)
    }

    // MARK: - 撤销操作

    /// 执行撤销操作
    @discardableResult
    func undo() -> Bool {
        flushPendingTextEdit()
        return undoManager.undo(displayScope: .all, store: self) != nil
    }

    /// 由当前入口执行撤销；结果只描述发生了什么，展示由外层自行决定。
    @discardableResult
    func undo(
        displayScope: TodoHistoryDisplayScope
    ) -> TodoHistoryExecutionResult? {
        flushPendingTextEdit()
        return undoManager.undo(displayScope: displayScope, store: self)
    }

    /// 执行重做操作
    @discardableResult
    func redo() -> Bool {
        flushPendingTextEdit()
        return undoManager.redo(displayScope: .all, store: self) != nil
    }

    /// 由当前入口执行恢复；结果只描述发生了什么，展示由外层自行决定。
    @discardableResult
    func redo(
        displayScope: TodoHistoryDisplayScope
    ) -> TodoHistoryExecutionResult? {
        flushPendingTextEdit()
        return undoManager.redo(displayScope: displayScope, store: self)
    }

    /// 是否有可撤销的操作
    var canUndo: Bool {
        textEditSession.hasPendingSegment || undoManager.canUndo
    }

    /// 是否有可重做的操作
    var canRedo: Bool {
        undoManager.canRedo
    }

    @discardableResult
    func flushPendingTextEdit() -> Bool {
        textEditSession.flush(store: self)
    }

    /// 备份导入和恢复可批量修改日期或容器。
    func bumpRefreshTrigger() {
        rebuildIndex()
        refreshTrigger += 1
    }

    private func loadFromDatabase() {
        guard let modelContext = modelContext else { return }

        var loadedSections: [UUID: DaySection] = [:]
        var loadedItems: [UUID: TodoItem] = [:]

        // 加载所有 DaySection
        let sectionDescriptor = FetchDescriptor<DaySection>()
        if let sections = try? modelContext.fetch(sectionDescriptor) {
            for section in sections {
                loadedSections[section.id] = section
            }
        }

        // 加载所有 TodoItem
        let itemDescriptor = FetchDescriptor<TodoItem>()
        if let items = try? modelContext.fetch(itemDescriptor) {
            for item in items {
                loadedItems[item.id] = item
            }
        }

        // 全量替换缓存，避免残留已失效的 SwiftData 实例。
        // 同一 modelContext 内 fetch 返回的是 ID 稳定的同一组 @Model 实例，
        // 所以即便整张表重新赋值，view 层已有的 @Bindable item 引用仍然有效，
        // 不会出现"绑定到旧实例 / 视觉断裂"的问题。
        daySectionsCache = loadedSections
        replaceItems(loadedItems)
        refreshTrigger += 1
    }

    private func clearCachesAndState(clearUndo: Bool) {
        textEditSession.reset()
        SelectionManager.clearDeferredHistoryStates()
        replaceItems([:])
        daySectionsCache.removeAll()
        if clearUndo {
            undoManager.clear()
        }
        refreshTrigger += 1
    }

    func isValid(model item: TodoItem) -> Bool {
        guard item.isDeleted == false else { return false }
        guard let modelContext else { return true }
        return item.modelContext === modelContext
    }

    func isValid(model section: DaySection) -> Bool {
        guard section.isDeleted == false else { return false }
        guard let modelContext else { return true }
        return section.modelContext === modelContext
    }

    var validTodoItems: [TodoItem] {
        todoItemsCache.values.filter { isValid(model: $0) }
    }

    var validDaySections: [DaySection] {
        daySectionsCache.values.filter { isValid(model: $0) }
    }

    // MARK: - 查询方法（从缓存）

    @ObservationIgnored private var members: [TodoDropDestination: Set<UUID>] = [:]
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
        for item in todoItemsCache.values {
            members[destination(for: item), default: []].insert(item.id)
        }
    }

    func cache(_ item: TodoItem) {
        todoItemsCache[item.id] = item
        members[destination(for: item), default: []].insert(item.id)
    }

    func uncache(_ item: TodoItem) {
        pendingDeletionIDs.insert(item.id)
        todoItemsCache.removeValue(forKey: item.id)
        removeFromIndex(item)
    }

    func removeFromIndex(_ item: TodoItem) {
        let key = destination(for: item)
        members[key]?.remove(item.id)
        if members[key]?.isEmpty == true { members[key] = nil }
    }

    func items(for date: Date) -> [TodoItem] {
        items(in: .scheduled(date: date))
    }

    /// 获取今日待办
    func todayItems() -> [TodoItem] {
        _ = refreshTrigger
        return items(for: Date())
    }

    /// 获取长期列表
    func longTermItems(isUrgent: Bool) -> [TodoItem] {
        items(in: .longTerm(isUrgent: isUrgent))
    }

    func destination(for item: TodoItem) -> TodoDropDestination {
        TodoDropDestination(kind: item.containerKind, date: item.dayDate)
    }

    private func memberIDs(in destination: TodoDropDestination) -> Set<UUID> {
        _ = refreshTrigger
        if Calendar.current != indexCalendar { rebuildIndex() }
        return members[destination.normalized] ?? []
    }

    func hasItems(on date: Date) -> Bool {
        memberIDs(in: .scheduled(date: date)).contains { id in
            guard let row = todoItemsCache[id] else { return false }
            return isValid(model: row)
        }
    }

    func orderedRows(in destination: TodoDropDestination) -> [(id: UUID, item: TodoItem, order: Double)] {
        let ids = memberIDs(in: destination)
        var rows: [(id: UUID, item: TodoItem, order: Double)] = []
        rows.reserveCapacity(ids.count)
        for id in ids {
            guard let item = todoItemsCache[id], isValid(model: item) else { continue }
            rows.append((id, item, item.sortOrder))
        }
        rows.sort { a, b in a.order == b.order ? a.id.uuidString < b.id.uuidString : a.order < b.order }
        return rows
    }

    func items(in destination: TodoDropDestination) -> [TodoItem] {
        orderedRows(in: destination).map(\.item)
    }

    /// 获取某月最新日期（仅 scheduled 容器）
    func latestScheduledDate(year: Int, month: Int) -> Date? {
        let calendar = Calendar.current
        return validTodoItems
            .filter {
                $0.containerKind == .scheduled
                    && calendar.component(.year, from: $0.dayDate) == year
                    && calendar.component(.month, from: $0.dayDate) == month
            }
            .map { calendar.startOfDay(for: $0.dayDate) }
            .max()
    }

    /// 目标月份为空时，用今天日号夹紧到目标月份天数
    func fallbackDateForEmptyMonth(year: Int, month: Int, today: Date = .now) -> Date {
        let calendar = Calendar.current
        let day = calendar.component(.day, from: today)

        var monthComponents = DateComponents()
        monthComponents.year = year
        monthComponents.month = month
        monthComponents.day = 1

        guard let monthStart = calendar.date(from: monthComponents) else {
            return calendar.startOfDay(for: today)
        }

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

        if let latestDate = latestScheduledDate(year: year, month: month) {
            return (latestDate, items(for: latestDate).last)
        }

        let fallbackDate = fallbackDateForEmptyMonth(year: year, month: month)
        return (fallbackDate, nil)
    }

    /// 获取某月的所有 DaySection
    func sections(year: Int, month: Int) -> [DaySection] {
        let calendar = Calendar.current
        return validDaySections
            .filter { section in
                let y = calendar.component(.year, from: section.date)
                let m = calendar.component(.month, from: section.date)
                return y == year && m == month
            }
            .sorted { $0.date > $1.date }
    }
}
