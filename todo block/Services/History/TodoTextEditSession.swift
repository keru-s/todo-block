import Foundation
import Observation

enum TodoTextEditKind: Equatable { case insertion, deletion, replacement }

enum TodoTextInputSession: Equatable { case dictation(UUID) }

struct TodoTextEditEvent: Equatable {
    let beforeText, afterText: String
    let beforeSelection, afterSelection: TodoTextSelection
    let kind: TodoTextEditKind
    let inputSession: TodoTextInputSession?

    init(
        beforeText: String, afterText: String, beforeSelection: TodoTextSelection, afterSelection: TodoTextSelection,
        kind: TodoTextEditKind, inputSession: TodoTextInputSession? = nil
    ) {
        self.beforeText = beforeText
        self.afterText = afterText
        self.beforeSelection = beforeSelection
        self.afterSelection = afterSelection
        self.kind = kind
        self.inputSession = inputSession
    }
}

@MainActor @Observable final class TodoTextEditSession {
    private struct PendingSegment {
        let kind: TodoTextEditKind
        let inputSession: TodoTextInputSession?
        let before: TodoItemSnapshot
        var after: TodoItemSnapshot
        let selectionManager: SelectionManager
        let selectionBefore: TodoSelectionState
        var selectionAfter: TodoSelectionState
        var afterTextSelection: TodoTextSelection {
            .init(location: selectionAfter.cursorPosition, length: selectionAfter.textSelectionLength)
        }
        var lastEditAt: ContinuousClock.Instant
    }

    @ObservationIgnored private let clock = ContinuousClock()
    @ObservationIgnored private var pending: PendingSegment?
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    private(set) var hasPendingSegment = false

    func apply(_ event: TodoTextEditEvent, to item: TodoItem, selectionManager: SelectionManager, store: TodoStore) {
        let selectionBeforeEdit = selectionManager.state
        let now = clock.now
        let continuesCurrentSegment =
            pending.map { segment in
                let continuesNamedInputSession = event.inputSession.map { segment.inputSession == $0 } ?? false
                let continuesOrdinaryInput =
                    event.inputSession == nil && segment.inputSession == nil && segment.kind == event.kind
                    && now - segment.lastEditAt < .seconds(1)
                return segment.before.id == item.id && segment.after.title == event.beforeText
                    && segment.afterTextSelection == event.beforeSelection
                    && (continuesNamedInputSession || continuesOrdinaryInput)
            } ?? false

        guard
            store.undoManager.applyTextEdit(
                event, to: item, selection: selectionManager, startingSegment: !continuesCurrentSegment, store: store)
        else { return }

        if var segment = pending, continuesCurrentSegment {
            segment.after = segment.after.replacing(title: event.afterText)
            segment.selectionAfter = selectionManager.state.editing(event.afterSelection)
            segment.lastEditAt = now
            pending = segment
        } else {
            let after = TodoItemSnapshot(from: item)
            pending = PendingSegment(
                kind: event.kind, inputSession: event.inputSession, before: after.replacing(title: event.beforeText),
                after: after, selectionManager: selectionManager,
                selectionBefore: selectionBeforeEdit.editing(event.beforeSelection),
                selectionAfter: selectionManager.state.editing(event.afterSelection), lastEditAt: now)
        }
        hasPendingSegment = true
        if event.inputSession == nil {
            scheduleFlush(store: store)
        } else {
            flushTask?.cancel()
            flushTask = nil
        }
    }

    func selectionDidChange(itemId: UUID, selection: TodoTextSelection, selectionManager: SelectionManager, store: TodoStore) {
        if let pending, pending.before.id != itemId || pending.afterTextSelection != selection { flush(store: store) }
        selectionManager.updateTextSelection(selection)
    }

    @discardableResult func flush(store: TodoStore) -> Bool {
        guard let segment = pending else { return false }
        reset()
        segment.selectionManager.activateHistoryContext()
        return store.undoManager.recordApplied(
            TodoOperationUnit(
                actionName: "编辑", itemTransitions: [TodoItemTransition(before: segment.before, after: segment.after)],
                selectionTransitions: [
                    TodoSelectionTransition(
                        historyContext: segment.selectionManager.historyContext, before: segment.selectionBefore,
                        after: segment.selectionAfter)
                ], attention: .item(segment.before.id)), store: store)
    }

    func reset() {
        flushTask?.cancel()
        flushTask = nil
        pending = nil
        hasPendingSegment = false
    }

    private func scheduleFlush(store: TodoStore) {
        flushTask?.cancel()
        flushTask = Task { @MainActor [weak self, weak store] in
            try? await Task.sleep(for: .seconds(1))
            guard Task.isCancelled == false, let self, let store else { return }
            self.flush(store: store)
        }
    }
}
