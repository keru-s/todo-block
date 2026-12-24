import AppKit
import Foundation

enum TodoListActionRejection: Equatable {
    case finishCurrentInput, openMainWindowForHistory, itemNoLongerAvailable, sectionDateOccupied, hiddenChildBlocksDrop
}

enum TodoListActionResult: Equatable {
    case performed, noChange
    case rejected(TodoListActionRejection)
}

enum TodoListCommandAvailability: Equatable {
    case available
    case unavailable(TodoListActionRejection?)

    var allowsAttempt: Bool {
        switch self {
        case .available, .unavailable(.some): true
        case .unavailable(nil): false
        }
    }
}

enum TodoTodayAdditionMode: String { case carryOver, blank }

@MainActor final class TodoListActionModule {
    static let pasteboard: NSPasteboard = TodoLaunchMode.current == .backgroundTests ? .withUniqueName() : .general

    let selectionManager: SelectionManager
    let feedbackPresenter = TodoListFeedbackPresenter()

    private let store: TodoStore
    private let sectionById: (UUID) -> DaySection?
    private let activeTextViewProvider: @MainActor () -> TodoEditorTextView?
    private let todayProvider: () -> Date
    private let allowsSidebarMoves: Bool
    private let parentChildGroupMoveModule: TodoParentChildGroupMoveModule
    private(set) var commandScope: TodoClipboardScope?
    private var permitsCommands: () -> Bool = { true }

    var currentDate: Date { todayProvider() }

    func validateCommands(using validation: @escaping () -> Bool) { permitsCommands = validation }

    func finishInputBeforeSuspending() {
        commitPendingTextInput()
        selectionManager.endDragSelection()
        notifyExternalAction()
    }

    /// 未绑定列表参与的编辑器入口，供动作模块行为测试使用。
    /// 可见列表应通过 `makeEditorEntry(claimCurrentList:)` 建立自己的稳定入口。
    var editorEntry: TodoEditorEntry { makeEditorEntry() }

    /// 建立一份已经连接到本动作模块的编辑器入口。
    ///
    /// 列表参与由调用方提供；直接动作在执行前确认参与，选区、焦点和输入
    /// 结束等被动事实则不会接管当前列表。
    func makeEditorEntry(claimCurrentList: @escaping () -> Bool = { true }) -> TodoEditorEntry {
        func claimItem(_ id: UUID) -> TodoItem? { claimCurrentList() ? store.todoItemsCache[id] : nil }
        return TodoEditorEntry(
            .init(
                claimCurrentList: claimCurrentList,
                titleChanged: { [self] itemId, event in
                    guard let item = claimItem(itemId) else { return }
                    store.textEditSession.apply(event, to: item, selectionManager: selectionManager, store: store)
                },
                textSelectionChanged: { [self] itemId, selection in
                    store.textEditSession.selectionDidChange(
                        itemId: itemId, selection: selection, selectionManager: selectionManager, store: store)
                }, inputSessionEnded: { [self] in store.flushPendingTextEdit() },
                selectItem: { [self] itemId, shiftPressed, cursorPosition in
                    guard let item = self.store.todoItemsCache[itemId] else { return }
                    prepareForExternalAction()
                    selectionManager.handleSelect(
                        item: item, extendingIn: shiftPressed ? selectionIDs(for: item, id: itemId) : nil,
                        cursorPosition: cursorPosition)
                },
                clearSelection: { [self] in
                    prepareForExternalAction()
                    selectionManager.clearAllSelection()
                }, captureDragSelectionBefore: selectionManager.captureDragSelectionBefore,
                discardPreparedDragSelection: selectionManager.discardPreparedDragSelection,
                beginDragSelection: { [self] itemId, cursorPosition in
                    guard let item = claimItem(itemId) else { return false }
                    commitPendingTextInput()
                    selectionManager.beginDragSelection(item: item, cursorPosition: cursorPosition)
                    return true
                },
                updateDragSelection: { [self] itemId in
                    guard let item = claimItem(itemId) else { return }
                    selectionManager.updateDragSelection(to: item, orderedIDs: selectionIDs(for: item, id: itemId))
                }, endDragSelection: selectionManager.endDragSelection, cancelDragSelection: selectionManager.cancelDragSelection,
                hasMultipleSelection: { [self] in selectionManager.selectedItemIds.count > 1 },
                addItem: { [self] destination in
                    guard claimCurrentList() else { return }
                    prepareForExternalAction()
                    addItem(to: destination)
                },
                enterPressed: { [self] itemId, action in
                    guard claimCurrentList() else { return false }
                    prepareForExternalAction()
                    return handleEnter(itemId: itemId, action: action)
                },
                deletePressed: { [self] itemId, textSelection in
                    guard textSelection.length == 0, let item = self.store.todoItemsCache[itemId],
                        item.title.isEmpty || selectionManager.selectedItemIds.count > 1
                    else { return false }
                    guard claimCurrentList() else { return true }
                    prepareForExternalAction()
                    delete(itemId: itemId)
                    return true
                },
                prepareItemDrag: { [self] itemId in
                    guard let item = claimItem(itemId) else { return false }
                    if selectionManager.selectedItemIds.contains(itemId) == false { selectionManager.handleSelect(item: item) }
                    return true
                }, dropLayout: parentChildGroupMoveModule.dropLayout,
                reportDropRejection: { [feedbackPresenter] reason in feedbackPresenter.consume(.rejected(reason)) },
                toggleCompleted: { [self] itemId in
                    guard claimCurrentList() else { return }
                    _ = toggleCompleted(itemId: itemId)
                },
                indent: { [self] itemId in
                    guard let item = claimItem(itemId) else { return }
                    prepareForExternalAction()
                    store.indentItem(
                        item, hidingCompleted: selectionManager.hidesCompletedItems, selectionManager: selectionManager)
                },
                outdent: { [self] itemId in
                    guard let item = claimItem(itemId) else { return }
                    prepareForExternalAction()
                    store.outdentItem(item, selectionManager: selectionManager)
                }, moveFocus: moveFocus,
                moveItemByKeyboard: { [self] itemId, direction in
                    guard claimCurrentList() else { return }
                    _ = moveItemByKeyboard(itemId: itemId, direction: direction)
                },
                moveDraggedItem: { [self] itemId, destination, insertionIndex, indentLevel in
                    guard claimCurrentList() else { return }
                    prepareForExternalAction()
                    _ = parentChildGroupMoveModule.execute(
                        .place(
                            draggedItemId: itemId, destination: destination, insertionIndex: insertionIndex,
                            indentLevel: indentLevel))
                },
                moveDraggedItemToSidebar: { [self] itemId, destination in
                    guard claimCurrentList(), allowsSidebarMoves else { return }
                    moveDraggedItemToSidebar(itemId: itemId, destination: destination)
                },
                sectionDateChanged: { [self] sectionId, newDate in
                    guard claimCurrentList(), let section = sectionById(sectionId) else { return }
                    prepareForExternalAction()
                    if store.updateSectionDate(section, to: newDate) == .targetDateOccupied {
                        feedbackPresenter.consume(.rejected(.sectionDateOccupied))
                    }
                }, canChangeSectionDate: store.canChangeSectionDate))
    }

    init(
        store: TodoStore, selectionManager: SelectionManager, commandScope: TodoClipboardScope? = nil,
        allowsSidebarMoves: Bool = true, todayProvider: @escaping () -> Date = { .now },
        activeTextViewProvider: @escaping @MainActor () -> TodoEditorTextView? = TodoListActionModule.defaultActiveTextView,
        sectionById: ((UUID) -> DaySection?)? = nil
    ) {
        self.store = store
        self.selectionManager = selectionManager
        self.commandScope = commandScope
        self.allowsSidebarMoves = allowsSidebarMoves
        self.todayProvider = todayProvider
        self.activeTextViewProvider = activeTextViewProvider
        self.sectionById = sectionById ?? { store.daySectionsCache[$0] }
        self.parentChildGroupMoveModule = TodoParentChildGroupMoveModule(store: store, selectionManager: selectionManager)
    }

    func updateCommandScope(_ scope: TodoClipboardScope) {
        guard commandScope != scope else { return }
        selectionManager.clearAllSelection()
        commandScope = scope
    }

    func activateHistoryContext() { selectionManager.activateHistoryContext() }

    func restoreHistorySelection(
        _ state: TodoSelectionState?, itemId: UUID?, sourceHistoryContext: TodoSelectionHistoryContext? = nil
    ) {
        if let state, sourceHistoryContext == nil || sourceHistoryContext == selectionManager.historyContext {
            selectionManager.restore(state)
        } else if let itemId, store.todoItemsCache[itemId] != nil {
            selectionManager.restoreFocus(to: itemId)
        }
    }

    func clearSelection() {
        prepareForExternalAction()
        selectionManager.clearSelection()
    }

    func commandAvailability(_ command: TodoListCommand) -> TodoListCommandAvailability {
        guard permitsCommands() else { return .unavailable(nil) }
        switch command {
        case .copy, .cut:
            if let activeTextView { return activeTextView.selectedRange().length > 0 ? .available : .unavailable(nil) }
            guard let commandScope else { return .unavailable(nil) }
            return store.canCopy(scope: commandScope, selection: clipboardSelection) ? .available : .unavailable(nil)
        case .paste:
            if activeTextView != nil { return Self.pasteboard.string(forType: .string) == nil ? .unavailable(nil) : .available }
            guard commandScope != nil, let content = Self.pasteboard.string(forType: .string),
                MarkdownTodoCodec.decode(content, baseIndentLevel: 0, maxIndentLevel: TodoItem.maxIndentLevel).isEmpty == false
            else { return .unavailable(nil) }
            return .available
        case .selectAll:
            if let activeTextView { return activeTextView.string.isEmpty ? .unavailable(nil) : .available }
            guard let commandScope else { return .unavailable(nil) }
            return store.commandItems(in: commandScope).isEmpty ? .unavailable(nil) : .available
        case .toggleCompletion:
            if activeTextView?.isComposingText == true { return .unavailable(nil) }
            guard let focusedItemId = selectionManager.focusedItemId, store.todoItemsCache[focusedItemId] != nil else {
                return .unavailable(nil)
            }
            return .available
        case .moveUp, .moveDown:
            guard activeTextView?.isComposingText != true else { return .unavailable(nil) }
            return parentChildGroupMoveModule.availability(for: .moveSelectedGroups(direction: command == .moveUp ? .up : .down))
        case .undo, .redo:
            let undo = command == .undo
            if activeTextView?.hasUncommittedTextInput == true { return undo ? .available : .unavailable(.finishCurrentInput) }
            guard undo ? store.canUndo : store.canRedo else { return .unavailable(nil) }
            let allowed =
                undo
                ? store.textEditSession.hasPendingSegment || store.undoManager.canUndo(displayScope: historyDisplayScope)
                : store.undoManager.canRedo(displayScope: historyDisplayScope)
            return allowed ? .available : .unavailable(commandScope?.isDaily == true ? .openMainWindowForHistory : nil)
        }
    }

    @discardableResult func perform(
        _ command: TodoListCommand, invocation: TodoListCommandInvocation = .menu, event: NSEvent? = nil
    ) -> TodoListActionResult {
        let result = performWithoutFeedback(command, invocation: invocation, event: event)
        feedbackPresenter.consume(result)
        return result
    }

    private func performWithoutFeedback(_ command: TodoListCommand, invocation: TodoListCommandInvocation, event: NSEvent?)
        -> TodoListActionResult
    {
        guard permitsCommands() else { return .noChange }
        if invocation == .keyboardShortcut, let direction = keyboardMoveDirection(for: command) {
            if let activeTextView, activeTextView.isComposingText {
                if let event { activeTextView.routeToInputMethod(event) }
                return .noChange
            }
            guard let focusedItemId = selectionManager.focusedItemId else {
                notifyExternalAction()
                return .noChange
            }
            return performKeyboardMove(itemId: focusedItemId, direction: direction)
        }
        if command == .moveUp || command == .moveDown {
            // 菜单移动即使落在边界，也要先提交当前输入；边界判断不能
            // 把已经输入的文字留在编辑器的临时状态里。
            prepareForExternalAction()
        } else {
            notifyExternalAction()
        }
        switch commandAvailability(command) {
        case .available: break
        case .unavailable(nil): return .noChange
        case .unavailable(let rejection?): return .rejected(rejection)
        }

        switch command {
        case .copy, .cut:
            prepareForExternalAction()
            if let text = activeTextView {
                if Self.pasteboard.name == .general {
                    if command == .cut { text.cut(nil) } else { text.copy(nil) }
                } else {
                    guard text.writeSelection(to: Self.pasteboard, types: text.writablePasteboardTypes) else { return .noChange }
                    if command == .cut { text.delete(nil) }
                }
                return .performed
            }
            guard let scope = commandScope, let markdown = store.exportMarkdown(scope: scope, selection: clipboardSelection)
            else { return .noChange }
            Self.pasteboard.clearContents()
            guard Self.pasteboard.setString(markdown, forType: .string) else { return .noChange }
            guard command == .cut else { return .performed }
            let ids = store.clipboardItemIds(scope: scope, selection: clipboardSelection)
            return selectionManager.deleteItems(ids, store: store) ? .performed : .noChange
        case .paste:
            prepareForExternalAction()
            if let activeTextView {
                if Self.pasteboard.name != .general {
                    return activeTextView.readSelection(from: Self.pasteboard) ? .performed : .noChange
                }
                activeTextView.paste(nil)
                return .performed
            }
            guard let commandScope, let content = Self.pasteboard.string(forType: .string),
                store.importMarkdown(
                    content, scope: commandScope, selection: clipboardSelection, selectionManager: selectionManager) != nil
            else { return .noChange }
            return .performed
        case .selectAll:
            prepareForExternalAction()
            if let activeTextView {
                activeTextView.selectAll(nil)
                return .performed
            }
            guard let commandScope else { return .noChange }
            let items = store.commandItems(in: commandScope)
            guard items.isEmpty == false else { return .noChange }
            selectionManager.selectAll(orderedItemIds: items.map(\.id))
            return .performed
        case .toggleCompletion:
            guard let focusedItemId = selectionManager.focusedItemId else { return .noChange }
            return toggleCompleted(itemId: focusedItemId)
        case .moveUp, .moveDown:
            return parentChildGroupMoveModule.execute(.moveSelectedGroups(direction: command == .moveUp ? .up : .down))
        case .undo, .redo:
            prepareForExternalAction()
            let result =
                command == .undo ? store.undo(displayScope: historyDisplayScope) : store.redo(displayScope: historyDisplayScope)
            guard let result else { return commandScope?.isDaily == true ? .rejected(.openMainWindowForHistory) : .noChange }
            if let request = result.presentationResult { TodoHistoryPresentationCoordinator.shared.present(request) }
            return .performed
        }
    }

    private func keyboardMoveDirection(for command: TodoListCommand) -> TodoParentChildGroupMoveDirection? {
        switch command {
        case .moveUp: .up
        case .moveDown: .down
        default: nil
        }
    }

    private var clipboardSelection: TodoClipboardSelectionSnapshot {
        TodoClipboardSelectionSnapshot(
            focusedItemId: selectionManager.focusedItemId, selectedItemIds: selectionManager.selectedItemIds)
    }

    private var historyDisplayScope: TodoHistoryDisplayScope {
        commandScope?.isDaily == true ? .today(on: todayProvider()) : .all
    }

    private var activeTextView: TodoEditorTextView? { activeTextViewProvider() }

    private func prepareForExternalAction() {
        notifyExternalAction()
        commitPendingTextInput()
    }

    private func notifyExternalAction() { TodoEditorDragSession.shared.notifyExternalAction() }

    private func commitPendingTextInput() {
        activeTextView?.commitPendingTextInput()
        store.flushPendingTextEdit()
    }

    private static func defaultActiveTextView() -> TodoEditorTextView? { NSApp.keyWindow?.firstResponder as? TodoEditorTextView }

    @discardableResult func toggleCompleted(itemId: UUID) -> TodoListActionResult {
        guard let item = store.todoItemsCache[itemId] else {
            let result = TodoListActionResult.rejected(.itemNoLongerAvailable)
            feedbackPresenter.consume(result)
            return result
        }
        prepareForExternalAction()
        if selectionManager.selectedItemIds.contains(item.id) {
            store.setCompletion(
                of: selectionManager.selectedItemIds, in: store.destination(for: item), isCompleted: item.isCompleted == false)
        } else {
            store.toggleComplete(item)
        }
        return .performed
    }

    @discardableResult func addToday(mode: TodoTodayAdditionMode) -> TodoListActionResult {
        prepareForExternalAction()
        let today = Calendar.current.startOfDay(for: .now)
        let todaySection = store.validDaySections.first { Calendar.current.isDate($0.date, inSameDayAs: today) }

        if let todaySection {
            _ = store.createItem(dayDate: todaySection.date, selectionManager: selectionManager)
            return .performed
        }

        if mode == .carryOver, store.carryOverIncompleteItems(trigger: .userInitiated) != nil { return .performed }
        _ = store.getOrCreateTodaySection()
        return .performed
    }

    private func addItem(to destination: TodoDropDestination) {
        let day: Date
        if case .scheduled(let date) = destination { day = date } else { day = .now }
        _ = store.createItem(dayDate: day, containerKind: destination.containerKind, selectionManager: selectionManager)
    }

    @discardableResult private func handleEnter(itemId: UUID, action: EnterAction) -> Bool {
        guard let item = store.todoItemsCache[itemId] else { return false }
        switch action {
        case .insertSiblingBelow: return store.insertBelow(item, selectionManager: selectionManager) != nil
        case let .insertSiblingBelowAfterTextReplacement(before, title, selection):
            return item.title == before
                && store.insertBelow(item, replacingTitle: title, beforeSelection: selection, selectionManager: selectionManager)
                    != nil
        case .insertSiblingAbove:
            store.createItemBefore(item, selectionManager: selectionManager)
            return true
        case .splitIntoChild(let current, let child):
            return store.splitItem(item, newCurrentTitle: current, childTitle: child, selectionManager: selectionManager) != nil
        }
    }

    private func delete(itemId: UUID) {
        guard let item = store.todoItemsCache[itemId] else { return }
        if selectionManager.selectedItemIds.contains(itemId) == false { selectionManager.handleSelect(item: item) }
        selectionManager.deleteSelectedItems(store: store)
    }

    // 只复用同一列表上一次范围查询。成员、顺序、筛选和时区变化时重新读取。
    private var lastRange: (version: Int, calendar: Calendar, hidesCompleted: Bool, ids: [UUID])?

    private func selectionIDs(for item: TodoItem, id: UUID) -> [UUID] {
        let calendar = Calendar.current
        let hidden = selectionManager.hidesCompletedItems
        if let lastRange, lastRange.version == store.refreshTrigger, lastRange.calendar == calendar,
            lastRange.hidesCompleted == hidden, lastRange.ids.contains(id)
        {
            return lastRange.ids
        }
        let ids = selectionManager.visibleItems(in: store.items(in: store.destination(for: item))).map(\.id)
        lastRange = (store.refreshTrigger, calendar, hidden, ids)
        return ids
    }

    private func moveFocus(itemId: UUID, direction: VerticalMoveDirection, cursorPosition: Int, horizontalOffset: CGFloat?) {
        guard let item = store.todoItemsCache[itemId] else { return }
        let previous = selectionManager.focusedItemId
        selectionManager.moveFocus(
            direction, from: item, orderedIDs: selectionIDs(for: item, id: itemId), cursorPosition: cursorPosition,
            preferredHorizontalOffset: horizontalOffset)
        if selectionManager.focusedItemId != previous { store.flushPendingTextEdit() }
    }

    func keyboardMoveAvailability(itemId: UUID, direction: TodoParentChildGroupMoveDirection) -> TodoListCommandAvailability {
        parentChildGroupMoveModule.availability(for: .step(itemId: itemId, direction: direction))
    }

    @discardableResult func moveItemByKeyboard(itemId: UUID, direction: TodoParentChildGroupMoveDirection) -> TodoListActionResult
    {
        let result = performKeyboardMove(itemId: itemId, direction: direction)
        feedbackPresenter.consume(result)
        return result
    }

    private func performKeyboardMove(itemId: UUID, direction: TodoParentChildGroupMoveDirection) -> TodoListActionResult {
        prepareForExternalAction()
        return parentChildGroupMoveModule.execute(.step(itemId: itemId, direction: direction))
    }

    private func moveDraggedItemToSidebar(itemId: UUID, destination: SidebarDestination) {
        prepareForExternalAction()
        _ = parentChildGroupMoveModule.execute(.placeInSidebar(draggedItemId: itemId, destination: destination))
    }
}
