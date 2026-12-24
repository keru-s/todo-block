import Foundation
import Observation

/// 选择变化只重建选中态。待办、日期、筛选范围变化时重新读取模型。
@MainActor final class TodoEditorProjection {
    @Observable fileprivate final class Revision { var valid = true }
    private var cache: (scope: TodoClipboardScope, calendar: Calendar, revision: Revision, sections: [TodoEditorSectionSnapshot])?

    func sections(_ scope: TodoClipboardScope, selection: SelectionManager) -> [TodoEditorSectionSnapshot] {
        let calendar = Calendar.current
        if let cache, cache.scope == scope, cache.calendar == calendar, cache.revision.valid {
            return cache.sections.map { $0.selecting(selection) }
        }
        let revision = Revision()
        let content = withObservationTracking {
            read(scope)
        } onChange: { [weak revision] in
            MainActor.assumeIsolated { revision?.valid = false }
        }
        _ = revision.valid
        cache = (scope, calendar, revision, content)
        return content.map { $0.selecting(selection) }
    }

    private func read(_ scope: TodoClipboardScope) -> [TodoEditorSectionSnapshot] {
        let store = TodoStore.shared
        func rows(_ destination: TodoDropDestination) -> [TodoEditorItemSnapshot] {
            store.orderedRows(in: destination).map { TodoEditorItemSnapshot(row: $0.row) }
        }
        func group(_ kind: UInt8, _ index: UInt8, _ title: String, _ destination: TodoDropDestination)
            -> TodoEditorSectionSnapshot
        {
            TodoEditorSectionSnapshot(
                id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, kind, index)), title: title, destination: destination,
                items: rows(destination))
        }
        switch scope {
        case .day(let date): return [group(2, 1, "今日待办", .scheduled(date: date))]
        case .longTerm: return [group(1, 1, "紧急", .longTerm(isUrgent: true)), group(1, 2, "重要", .longTerm(isUrgent: false))]
        case .scheduledMonth(let year, let month):
            return store.sections(year: year, month: month).map {
                TodoEditorSectionSnapshot(section: $0, content: rows(.scheduled(date: $0.date)))
            }
        }
    }
}
