//
//  TodoStore+CarryOver.swift
//  todo block
//

import Foundation

enum TodoCarryOverTrigger: Equatable {
    case automatic
    case userInitiated
}

extension TodoStore {
    /// 查找最近一个日期在今天之前的 DaySection（不一定是严格的“昨天”）。
    func findPreviousDaySection() -> DaySection? {
        let today = Calendar.current.startOfDay(for: .now)
        return validDaySections
            .filter { $0.date < today }
            .max(by: { $0.date < $1.date })
    }

    /// 结转未完成项。两边各自保留子项所需的父项，避免拆组后改变归属。
    @discardableResult
    func carryOverIncompleteItems(
        trigger: TodoCarryOverTrigger = .userInitiated
    ) -> DaySection? {
        if trigger == .automatic, canRedo {
            return nil
        }
        guard let previousSection = findPreviousDaySection() else { return nil }

        let previousItems = items(for: previousSection.date)
        guard previousItems.isEmpty == false else { return nil }

        let todayDate = Calendar.current.startOfDay(for: .now)
        let levels = TodoHierarchyBlockEngine.normalizedIndentLevels(in: previousItems)
        var path: [Int] = []
        var stays = IndexSet(), carried = IndexSet()
        for i in previousItems.indices {
            path.removeLast(path.count - levels[i])
            path.append(i)
            if previousItems[i].isCompleted { stays.formUnion(IndexSet(path)) }
            else { carried.formUnion(IndexSet(path)) }
        }
        guard !carried.isEmpty else { return nil }
        let today = items(for: todayDate)
        let order = TodoInsertionOrder(count: carried.count, at: today.count, in: today, by: \.sortOrder)
        var transitions = order.adjustments(in: today)
        for (index, key) in zip(carried, order.inserted) {
            let before = TodoItemSnapshot(from: previousItems[index])
            if stays.contains(index) {
                let copy = TodoItemSnapshot(title: before.title, isCompleted: before.isCompleted,
                    indentLevel: levels[index], sortOrder: key,
                    containerKindRaw: TodoContainerKind.scheduled.rawValue, dayDate: todayDate)
                transitions.append(.init(before: nil, after: copy))
            } else {
                let moved = before.replacing(indentLevel: levels[index], sortOrder: key,
                    containerKindRaw: TodoContainerKind.scheduled.rawValue, dayDate: todayDate)
                transitions.append(.init(before: before, after: moved))
            }
        }
        let operation = TodoOperationUnit(
            actionName: "继承昨日待办",
            itemTransitions: transitions,
            attention: .destination(.scheduled(date: todayDate))
        )
        guard undoManager.perform(operation, store: self) else { return nil }

        return daySection(on: todayDate)
    }
}
