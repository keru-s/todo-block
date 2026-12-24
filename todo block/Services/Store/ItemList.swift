import Foundation
import Observation
import SwiftData

/// 每个分组只追踪已访问的快照。模型变化时标记脏行，在下次查询时读取最终值。
@MainActor final class ItemList {
    @Observable fileprivate final class Revision { var valid = true }
    private var revision = Revision()
    private var items = [UUID: TodoItem]()
    private var dirty = Set<UUID>()
    private var rows = [(item: TodoItem, row: TodoItemSnapshot)]()

    func insert(_ item: TodoItem) {
        let id = item.id
        items[id] = item
        invalidate(id)
    }

    func remove(_ id: UUID) -> Bool {
        items[id] = nil
        invalidate(id)
        return items.isEmpty
    }

    private func invalidate(_ id: UUID) {
        dirty.insert(id)
        revision.valid = false
    }

    func hasItems(in context: ModelContext?) -> Bool {
        items.values.contains { !$0.isDeleted && (context == nil || $0.modelContext === context) }
    }

    func ordered(in context: ModelContext?) -> [(item: TodoItem, row: TodoItemSnapshot)] {
        func valid(_ item: TodoItem) -> Bool { !item.isDeleted && (context == nil || item.modelContext === context) }
        if !dirty.isEmpty {
            rows.removeAll { dirty.contains($0.row.id) }
            let changed = dirty
            dirty = []
            for id in changed {
                guard let item = items[id] else { continue }
                // 删除尚未提交时不可读取属性，回滚后必须重试。
                guard valid(item) else {
                    if item.modelContext === context { dirty.insert(id) }
                    continue
                }
                let snapshot = withObservationTracking {
                    TodoItemSnapshot(from: item)
                } onChange: { [weak self] in
                    MainActor.assumeIsolated { self?.invalidate(id) }
                }
                rows.append((item, snapshot))
            }
            rows.sort {
                let a = $0.row, b = $1.row
                return a.sortOrder == b.sortOrder ? a.id.uuidString < b.id.uuidString : a.sortOrder < b.sortOrder
            }
            revision = Revision()
        }
        _ = revision.valid
        return rows.allSatisfy { valid($0.item) } ? rows : rows.filter { valid($0.item) }
    }
}
