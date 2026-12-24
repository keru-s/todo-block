import Foundation
import SwiftData

enum TodoSectionDateUpdateResult { case changed, noChange, targetDateOccupied }

struct TodoDaySectionSnapshot: Equatable {
    let id: UUID
    let date: Date
    let title: String
    let sortOrder: Double
    let createdAt, updatedAt: Date

    init(_ section: DaySection) {
        id = section.id
        date = section.date
        title = section.title
        sortOrder = section.sortOrder
        createdAt = section.createdAt
        updatedAt = section.updatedAt
    }

    func makeSection() -> DaySection {
        let section = DaySection(
            id: id, date: date, title: title, sortOrder: sortOrder, createdAt: createdAt, updatedAt: updatedAt)
        section.date = date
        return section
    }
}

struct TodoDaySectionTransition {
    let date: Date
    let before, after: TodoDaySectionSnapshot?

    var isValid: Bool {
        guard before != nil || after != nil else { return false }
        if let before, let after, before != after { return false }
        return [before, after].compactMap { $0 }.allSatisfy { Calendar.current.isDate($0.date, inSameDayAs: date) }
    }

    func snapshot(for target: TodoOperationValueTarget) -> TodoDaySectionSnapshot? { target == .before ? before : after }
}

extension TodoStore {
    func daySection(on date: Date) -> DaySection? {
        let calendar = Calendar.current
        if let id = lastSectionID, let section = daySectionsCache[id], isValid(model: section),
            section.date == date || calendar.isDate(section.date, inSameDayAs: date)
        {
            return section
        }
        let section = daySectionsCache.values.first { isValid(model: $0) && calendar.isDate($0.date, inSameDayAs: date) }
        lastSectionID = section?.id
        return section
    }

    func canChangeSectionDate(from sourceDate: Date, to targetDate: Date) -> Bool {
        let calendar = Calendar.current
        return calendar.isDate(sourceDate, inSameDayAs: targetDate) || !hasItems(on: targetDate)
    }

    @discardableResult func updateSectionDate(_ section: DaySection, to newDate: Date) -> TodoSectionDateUpdateResult {
        let calendar = Calendar.current
        let oldDate = calendar.startOfDay(for: section.date)
        let targetDate = calendar.startOfDay(for: newDate)
        guard oldDate != targetDate else { return .noChange }
        guard canChangeSectionDate(from: oldDate, to: targetDate) else { return .targetDateOccupied }

        let transitions = items(for: oldDate).map { item in
            let before = TodoItemSnapshot(from: item)
            return TodoItemTransition(before: before, after: before.replacing(dayDate: targetDate))
        }
        guard !transitions.isEmpty, daySection(on: oldDate)?.id == section.id else { return .noChange }
        let targetBefore = daySection(on: targetDate).map(TodoDaySectionSnapshot.init)
        let targetAfter =
            targetBefore ?? TodoDaySectionSnapshot(DaySection(date: targetDate, sortOrder: Date.now.timeIntervalSince1970))
        let performed = undoManager.perform(
            TodoOperationUnit(
                actionName: "更改日期", itemTransitions: transitions,
                daySectionTransitions: [
                    TodoDaySectionTransition(date: oldDate, before: TodoDaySectionSnapshot(section), after: nil),
                    TodoDaySectionTransition(date: targetDate, before: targetBefore, after: targetAfter)
                ]), store: self)
        return performed ? .changed : .noChange
    }

    func applyDaySectionTransitions(_ transitions: [TodoDaySectionTransition], target: TodoOperationValueTarget) {
        guard !transitions.isEmpty else { return }
        for transition in transitions {
            let current = daySection(on: transition.date)
            if let snapshot = transition.snapshot(for: target) {
                if current.map(TodoDaySectionSnapshot.init) == snapshot { continue }
                if let current {
                    daySectionsCache.removeValue(forKey: current.id)
                    modelContext?.delete(current)
                }
                let section = snapshot.makeSection()
                daySectionsCache[section.id] = section
                modelContext?.insert(section)
            } else if let current {
                daySectionsCache.removeValue(forKey: current.id)
                modelContext?.delete(current)
            }
        }
    }

    func getOrCreateTodaySection() -> DaySection { getOrCreateSection(for: Date()) }

    @discardableResult func getOrCreateSection(for date: Date) -> DaySection {
        let (section, didCreate) = ensureSectionMaterialized(for: date)
        if didCreate {
            refreshTrigger += 1
            scheduleSave()
        }
        return section
    }

    @discardableResult func ensureSectionMaterialized(for date: Date) -> (section: DaySection, didCreate: Bool) {
        if let existing = daySection(on: date) { return (existing, false) }
        let newSection = DaySection(date: date, sortOrder: Double(Date().timeIntervalSince1970))
        daySectionsCache[newSection.id] = newSection
        modelContext?.insert(newSection)
        return (newSection, true)
    }

    func cleanupSectionIfEmpty(scheduledDate: Date) {
        let targetDate = Calendar.current.startOfDay(for: scheduledDate)
        guard let section = daySection(on: targetDate) else { return }

        guard !hasItems(on: targetDate) else { return }

        daySectionsCache.removeValue(forKey: section.id)
        modelContext?.delete(section)
    }

    func cleanupAllOrphanSections() {
        let calendar = Calendar.current
        let scheduledDates: Set<Date> = Set(
            validTodoItems.filter { $0.containerKind == .scheduled }.map { calendar.startOfDay(for: $0.dayDate) })

        var didDelete = false
        for section in validDaySections {
            let sectionDate = calendar.startOfDay(for: section.date)
            if scheduledDates.contains(sectionDate) == false {
                daySectionsCache.removeValue(forKey: section.id)
                modelContext?.delete(section)
                didDelete = true
            }
        }

        if didDelete {
            refreshTrigger += 1
            scheduleSave()
        }
    }
}
