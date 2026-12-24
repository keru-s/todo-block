import Foundation

enum TodoBackupValidationError: LocalizedError {
    case unsupportedFormat(String)
    case unsupportedVersion(Int)
    case duplicateTodoID(UUID)
    case conflictingDaySectionID(UUID)
    case duplicateDaySectionID(UUID)
    case duplicateDaySectionDate(TodoBackupCalendarDate)
    case invalidIndentLevel(UUID, Int)
    case invalidSortOrder(String)
    case missingDaySection(UUID, TodoBackupCalendarDate)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let format): "这不是 Todo Block 全量备份：\(format)"
        case .unsupportedVersion(let version): "当前版本不支持备份格式版本 \(version)，请升级 Todo Block 后再导入。"
        case .duplicateTodoID(let id): "备份中存在重复待办身份：\(id.uuidString)"
        case .conflictingDaySectionID(let id): "备份的日期分组与本地分组使用同一身份，但日期不同：\(id.uuidString)"
        case .duplicateDaySectionID(let id): "备份中存在重复日期分组身份：\(id.uuidString)"
        case .duplicateDaySectionDate(let date): "备份中同一日期存在多个日期分组：\(date.canonicalString)"
        case .invalidIndentLevel(let id, let level): "待办 \(id.uuidString) 的层级 \(level) 超出允许范围。"
        case .invalidSortOrder(let description): "备份包含无效排序值：\(description)"
        case .missingDaySection(let id, let date): "计划待办 \(id.uuidString) 缺少对应日期分组：\(date.canonicalString)"
        }
    }
}

@MainActor enum TodoBackupImportPlanner {
    static func makePlan(document: TodoBackupDocument, localSnapshot: TodoBackupLocalSnapshot) throws -> TodoBackupMergePlan {
        try validate(document)

        let localItems = Dictionary(uniqueKeysWithValues: localSnapshot.items.map { ($0.id, $0) })

        var additions: [TodoBackupItem] = []
        var updates: [TodoBackupItemChange] = []
        var keptLocal: [TodoBackupItemChange] = []
        var unchangedItemIDs: [UUID] = []
        let importedItemIDs = Set(document.items.map(\.id))

        for imported in document.items {
            guard let local = localItems[imported.id] else {
                additions.append(imported)
                continue
            }

            guard local != imported else {
                unchangedItemIDs.append(imported.id)
                continue
            }

            let change = itemChange(local: local, imported: imported)
            if imported.updatedAt > local.updatedAt { updates.append(change) } else { keptLocal.append(change) }
        }

        let localOnlyItemIDs = localItems.keys.filter { importedItemIDs.contains($0) == false }.sorted {
            $0.uuidString < $1.uuidString
        }

        var localSectionsByDate: [TodoBackupCalendarDate: TodoBackupDaySection] = [:]
        for snapshot in localSnapshot.daySections {
            if let existing = localSectionsByDate[snapshot.date] {
                if snapshot.updatedAt > existing.updatedAt
                    || (snapshot.updatedAt == existing.updatedAt && snapshot.id.uuidString < existing.id.uuidString)
                {
                    localSectionsByDate[snapshot.date] = snapshot
                }
            } else {
                localSectionsByDate[snapshot.date] = snapshot
            }
        }

        var daySectionAdditions: [TodoBackupDaySection] = []
        var daySectionUpdates: [TodoBackupDaySectionChange] = []
        var daySectionsKeptLocal: [TodoBackupDaySectionChange] = []
        var unchangedDaySectionDates: [TodoBackupCalendarDate] = []
        var mergedItems = localItems
        for change in updates { mergedItems[change.id] = change.imported }
        for added in additions { mergedItems[added.id] = added }
        let occupied = Set(mergedItems.values.compactMap { $0.containerKind == .scheduled ? $0.dayDate : nil })
        let incoming = document.daySections.filter { occupied.contains($0.date) }
        let importedSectionDates = Set(incoming.map(\.date))

        let localSectionIDs = Set(localSnapshot.daySections.map(\.id))
        for imported in incoming {
            guard let local = localSectionsByDate[imported.date] else {
                guard !localSectionIDs.contains(imported.id) else {
                    throw TodoBackupValidationError.conflictingDaySectionID(imported.id)
                }
                daySectionAdditions.append(imported)
                continue
            }

            if daySectionsAreSemanticallyEqual(local, imported) {
                unchangedDaySectionDates.append(imported.date)
                continue
            }

            let reason = mergeReason(local: local.updatedAt, imported: imported.updatedAt)
            let change = TodoBackupDaySectionChange(
                local: local, imported: imported, reason: reason,
                differences: daySectionDifferences(local: local, imported: imported))
            if reason == .importedNewer { daySectionUpdates.append(change) } else { daySectionsKeptLocal.append(change) }
        }

        let willWrite = !additions.isEmpty || !updates.isEmpty || !daySectionAdditions.isEmpty || !daySectionUpdates.isEmpty
        var removed: [TodoBackupDaySection] = []
        var localOnlyDaySectionDates: [TodoBackupCalendarDate] = []
        for date in localSectionsByDate.keys.sorted(by: { $0.canonicalString < $1.canonicalString })
        where !importedSectionDates.contains(date) {
            if willWrite, !occupied.contains(date), let section = localSectionsByDate[date] {
                removed.append(section)
            } else {
                localOnlyDaySectionDates.append(date)
            }
        }

        return TodoBackupMergePlan(
            sourceDocument: document, additions: additions, updates: updates, keptLocal: keptLocal,
            localOnlyItemIDs: localOnlyItemIDs, unchangedItemIDs: unchangedItemIDs, daySectionAdditions: daySectionAdditions,
            daySectionUpdates: daySectionUpdates, daySectionsKeptLocal: daySectionsKeptLocal,
            localOnlyDaySectionDates: localOnlyDaySectionDates, unchangedDaySectionDates: unchangedDaySectionDates,
            removedDaySections: removed, hasDataChanges: willWrite)
    }

    static func validate(_ document: TodoBackupDocument) throws {
        guard document.format == TodoBackupDocument.formatIdentifier else {
            throw TodoBackupValidationError.unsupportedFormat(document.format)
        }
        guard document.version == TodoBackupDocument.currentVersion else {
            throw TodoBackupValidationError.unsupportedVersion(document.version)
        }

        var itemIDs = Set<UUID>()
        for item in document.items {
            guard itemIDs.insert(item.id).inserted else { throw TodoBackupValidationError.duplicateTodoID(item.id) }
            guard (0...TodoItem.maxIndentLevel).contains(item.indentLevel) else {
                throw TodoBackupValidationError.invalidIndentLevel(item.id, item.indentLevel)
            }
            guard item.sortOrder.isFinite else { throw TodoBackupValidationError.invalidSortOrder(item.id.uuidString) }
        }

        var sectionIDs = Set<UUID>()
        var sectionDates = Set<TodoBackupCalendarDate>()
        for section in document.daySections {
            guard sectionIDs.insert(section.id).inserted else {
                throw TodoBackupValidationError.duplicateDaySectionID(section.id)
            }
            guard sectionDates.insert(section.date).inserted else {
                throw TodoBackupValidationError.duplicateDaySectionDate(section.date)
            }
            guard section.sortOrder.isFinite else {
                throw TodoBackupValidationError.invalidSortOrder(section.date.canonicalString)
            }
        }

        for item in document.items where item.containerKind == .scheduled {
            guard sectionDates.contains(item.dayDate) else {
                throw TodoBackupValidationError.missingDaySection(item.id, item.dayDate)
            }
        }
    }

    private static func itemChange(local: TodoBackupItem, imported: TodoBackupItem) -> TodoBackupItemChange {
        let reason = mergeReason(local: local.updatedAt, imported: imported.updatedAt)

        return TodoBackupItemChange(
            local: local, imported: imported, reason: reason, differences: itemDifferences(local: local, imported: imported),
            hasStructuralDifference: local.indentLevel != imported.indentLevel || local.sortOrder != imported.sortOrder
                || local.containerKind != imported.containerKind || local.dayDate != imported.dayDate)
    }

    private static func mergeReason(local: Date, imported: Date) -> TodoBackupMergeReason {
        if imported > local {
            return .importedNewer
        } else if imported < local {
            return .localNewer
        } else {
            return .equalTimestampConflict
        }
    }

    private static func daySectionsAreSemanticallyEqual(_ lhs: TodoBackupDaySection, _ rhs: TodoBackupDaySection) -> Bool {
        lhs.date == rhs.date && lhs.title == rhs.title && lhs.sortOrder == rhs.sortOrder && lhs.createdAt == rhs.createdAt
            && lhs.updatedAt == rhs.updatedAt
    }

    private static func difference<T: Equatable>(_ name: TodoBackupFieldDifference.Field, _ old: T, _ new: T, display: (T) -> String)
        -> TodoBackupFieldDifference?
    {
        guard old != new else { return nil }
        return TodoBackupFieldDifference(field: name, localValue: display(old), importedValue: display(new))
    }

    private static func timestamp(_ name: TodoBackupFieldDifference.Field, _ old: Date, _ new: Date) -> TodoBackupFieldDifference? {
        guard old != new else { return nil }
        let sameSecond = old.formatted(.iso8601) == new.formatted(.iso8601)
        return difference(name, old, new) { date in
            guard sameSecond else { return date.formatted(.iso8601) }
            let seconds = date.timeIntervalSinceReferenceDate
            let whole = Date(timeIntervalSinceReferenceDate: seconds.rounded(.down))
            let millis = (seconds - seconds.rounded(.down)) * 1000
            return
                "\(whole.formatted(date: .numeric, time: .standard)) + \(millis.formatted(.number.precision(.fractionLength(0...6)))) 毫秒"
        }
    }

    private static func itemDifferences(local: TodoBackupItem, imported: TodoBackupItem) -> [TodoBackupFieldDifference] {
        [
            difference(.title, local.title, imported.title) { $0 },
            difference(.completion, local.isCompleted, imported.isCompleted) { $0 ? "已完成" : "未完成" },
            difference(.indent, local.indentLevel, imported.indentLevel) { $0.formatted() },
            difference(.order, local.sortOrder, imported.sortOrder) { String($0) },
            difference(.container, local.containerKind, imported.containerKind) { $0.rawValue },
            difference(.day, local.dayDate, imported.dayDate) { $0.canonicalString },
            timestamp(.created, local.createdAt, imported.createdAt), timestamp(.updated, local.updatedAt, imported.updatedAt)
        ].compactMap { $0 }
    }

    private static func daySectionDifferences(local: TodoBackupDaySection, imported: TodoBackupDaySection)
        -> [TodoBackupFieldDifference]
    {
        [
            difference(.title, local.title, imported.title) { $0 },
            difference(.order, local.sortOrder, imported.sortOrder) { String($0) },
            timestamp(.created, local.createdAt, imported.createdAt), timestamp(.updated, local.updatedAt, imported.updatedAt)
        ].compactMap { $0 }
    }
}
