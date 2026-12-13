//
//  TodoEditorEntry.swift
//  todo block
//

import AppKit
import CoreGraphics
import Foundation

extension NSEvent {
    var isCommandReturnShortcut: Bool {
        let modifiers = modifierFlags.intersection([.command, .control, .option, .shift])
        return modifiers == .command && (keyCode == 36 || keyCode == 76)
    }
}

/// 编辑器表面的访问权限。
enum TodoEditorAccess: Equatable {
    case editable
    case readOnly

    var isEditable: Bool {
        self == .editable
    }
}

/// 光标位置感知的 Enter 行为分档。
enum EnterAction {
    case insertSiblingAbove
    case insertSiblingBelow
    case insertSiblingBelowAfterTextReplacement(
        beforeTitle: String,
        newCurrentTitle: String,
        beforeSelection: TodoTextSelection
    )
    case splitIntoChild(newCurrentTitle: String, childTitle: String)
}

enum TodoEditorFocusMoveDirection {
    case up
    case down
}

/// 待办编辑器唯一的动作入口。
///
/// 这个入口同时表达编辑器权限、原生识别结果和连续编辑区过程。视图只把
/// 识别到的事实交给入口；列表参与、用户状态和操作单元仍由列表动作模块
/// 及其已有规则负责。所有闭包都是显式接线，编辑器不会依赖默认空动作。
struct TodoEditorEntry {
    let access: TodoEditorAccess

    private let claimCurrentListAction: () -> Bool
    private let titleChangedAction: (UUID, TodoTextEditEvent) -> Void
    private let textSelectionChangedAction: (UUID, TodoTextSelection) -> Void
    private let inputSessionEndedAction: () -> Void
    private let selectItemAction: (UUID, Bool, Int?) -> Void
    private let clearSelectionAction: () -> Void
    private let captureDragSelectionBeforeAction: () -> Void
    private let discardPreparedDragSelectionAction: () -> Void
    private let beginDragSelectionAction: (UUID, Int?) -> Bool
    private let updateDragSelectionAction: (UUID) -> Void
    private let endDragSelectionAction: () -> Void
    private let cancelDragSelectionAction: () -> Void
    private let hasMultipleSelectionAction: () -> Bool
    private let addItemAction: (TodoDropDestination) -> Void
    private let enterPressedAction: (UUID, EnterAction) -> Bool
    private let deletePressedAction: (UUID, TodoTextSelection) -> Bool
    private let prepareItemDragAction: (UUID) -> Bool
    private let toggleCompletedAction: (UUID) -> Void
    private let indentAction: (UUID, Set<UUID>) -> Void
    private var filteredSections: [TodoEditorSectionSnapshot] = []
    private let outdentAction: (UUID) -> Void
    private var moveFocusAction: (UUID, TodoEditorFocusMoveDirection, Int, CGFloat?) -> Void
    private let moveItemByKeyboardAction: (UUID, TodoParentChildGroupMoveDirection) -> Void
    private let moveDraggedItemAction: (UUID, TodoDropDestination, Int, Int) -> Void
    private let moveDraggedItemToSidebarAction: (UUID, SidebarDestination) -> Void
    private let sectionDateChangedAction: (UUID, Date) -> Void
    let canChangeSectionDate: (Date, Date) -> Bool
    private var beforeExplicitAction: () -> Void = {}
    private var allowsAction: () -> Bool = { true }
    private var allowsInput: () -> Bool = { true }

    /// 复制出来的旧入口也必须复核当前资格；输入收尾有独立的受控通道。
    func validating(
        actions: @escaping () -> Bool,
        input: @escaping () -> Bool
    ) -> TodoEditorEntry {
        var copy = self
        copy.allowsAction = actions
        copy.allowsInput = input
        return copy
    }

    init(
        access: TodoEditorAccess,
        claimCurrentList: @escaping () -> Bool,
        titleChanged: @escaping (UUID, TodoTextEditEvent) -> Void,
        textSelectionChanged: @escaping (UUID, TodoTextSelection) -> Void,
        inputSessionEnded: @escaping () -> Void,
        selectItem: @escaping (UUID, Bool, Int?) -> Void,
        clearSelection: @escaping () -> Void,
        captureDragSelectionBefore: @escaping () -> Void,
        discardPreparedDragSelection: @escaping () -> Void,
        beginDragSelection: @escaping (UUID, Int?) -> Bool,
        updateDragSelection: @escaping (UUID) -> Void,
        endDragSelection: @escaping () -> Void,
        cancelDragSelection: @escaping () -> Void,
        hasMultipleSelection: @escaping () -> Bool,
        addItem: @escaping (TodoDropDestination) -> Void,
        enterPressed: @escaping (UUID, EnterAction) -> Bool,
        deletePressed: @escaping (UUID, TodoTextSelection) -> Bool,
        prepareItemDrag: @escaping (UUID) -> Bool,
        toggleCompleted: @escaping (UUID) -> Void,
        indent: @escaping (UUID, Set<UUID>) -> Void,
        outdent: @escaping (UUID) -> Void,
        moveFocus: @escaping (UUID, TodoEditorFocusMoveDirection, Int, CGFloat?) -> Void,
        moveItemByKeyboard: @escaping (UUID, TodoParentChildGroupMoveDirection) -> Void,
        moveDraggedItem: @escaping (UUID, TodoDropDestination, Int, Int) -> Void,
        moveDraggedItemToSidebar: @escaping (UUID, SidebarDestination) -> Void,
        sectionDateChanged: @escaping (UUID, Date) -> Void,
        canChangeSectionDate: @escaping (Date, Date) -> Bool = { _, _ in false },
        beforeExplicitAction: @escaping () -> Void = {}
    ) {
        self.access = access
        self.claimCurrentListAction = claimCurrentList
        self.titleChangedAction = titleChanged
        self.textSelectionChangedAction = textSelectionChanged
        self.inputSessionEndedAction = inputSessionEnded
        self.selectItemAction = selectItem
        self.clearSelectionAction = clearSelection
        self.captureDragSelectionBeforeAction = captureDragSelectionBefore
        self.discardPreparedDragSelectionAction = discardPreparedDragSelection
        self.beginDragSelectionAction = beginDragSelection
        self.updateDragSelectionAction = updateDragSelection
        self.endDragSelectionAction = endDragSelection
        self.cancelDragSelectionAction = cancelDragSelection
        self.hasMultipleSelectionAction = hasMultipleSelection
        self.addItemAction = addItem
        self.enterPressedAction = enterPressed
        self.deletePressedAction = deletePressed
        self.prepareItemDragAction = prepareItemDrag
        self.toggleCompletedAction = toggleCompleted
        self.indentAction = indent
        self.outdentAction = outdent
        self.moveFocusAction = moveFocus
        self.moveItemByKeyboardAction = moveItemByKeyboard
        self.moveDraggedItemAction = moveDraggedItem
        self.moveDraggedItemToSidebarAction = moveDraggedItemToSidebar
        self.sectionDateChangedAction = sectionDateChanged
        self.canChangeSectionDate = canChangeSectionDate
        self.beforeExplicitAction = beforeExplicitAction
    }

    func withBeforeExplicitAction(_ action: @escaping () -> Void) -> TodoEditorEntry {
        var copy = self
        copy.beforeExplicitAction = action
        return copy
    }

    /// 过滤时只从可见行确定缩进目标和焦点，操作仍由原列表执行。
    func navigatingVisibleRows(in sections: [TodoEditorSectionSnapshot]) -> Self {
        guard sections.contains(where: { $0.allItems.count != $0.items.count }) else { return self }
        var copy = self
        copy.filteredSections = sections
        copy.moveFocusAction = { id, direction, cursor, horizontalOffset in
            for section in sections {
                guard let index = section.items.firstIndex(where: { $0.id == id }) else { continue }
                let step = direction == .up ? -1 : 1
                let target = index + step
                guard section.items.indices.contains(target) else { return }
                let origin = section.sourceIndex(forVisibleIndex: target) - step
                guard section.allItems.indices.contains(origin) else { return }
                moveFocusAction(section.allItems[origin].id, direction, cursor, horizontalOffset)
                return
            }
        }
        return copy
    }

    /// 只读入口显式拒绝所有编辑器动作；视图同时关闭编辑控件。
    static let readOnly = TodoEditorEntry(
        access: .readOnly,
        claimCurrentList: { false },
        titleChanged: { _, _ in },
        textSelectionChanged: { _, _ in },
        inputSessionEnded: {},
        selectItem: { _, _, _ in },
        clearSelection: {},
        captureDragSelectionBefore: {},
        discardPreparedDragSelection: {},
        beginDragSelection: { _, _ in false },
        updateDragSelection: { _ in },
        endDragSelection: {},
        cancelDragSelection: {},
        hasMultipleSelection: { false },
        addItem: { _ in },
        enterPressed: { _, _ in false },
        deletePressed: { _, _ in false },
        prepareItemDrag: { _ in false },
        toggleCompleted: { _ in },
        indent: { _, _ in },
        outdent: { _ in },
        moveFocus: { _, _, _, _ in },
        moveItemByKeyboard: { _, _ in },
        moveDraggedItem: { _, _, _, _ in },
        moveDraggedItemToSidebar: { _, _ in },
        sectionDateChanged: { _, _ in }
    )

    @discardableResult
    func claimCurrentList() -> Bool {
        guard access.isEditable, allowsAction() else { return false }
        return claimCurrentListAction()
    }

    func titleChanged(_ itemId: UUID, _ event: TodoTextEditEvent) {
        guard access.isEditable, allowsInput() else { return }
        titleChangedAction(itemId, event)
    }

    func textSelectionChanged(_ itemId: UUID, _ selection: TodoTextSelection) {
        guard access.isEditable, allowsInput() else { return }
        textSelectionChangedAction(itemId, selection)
    }

    func inputSessionEnded() {
        guard access.isEditable, allowsInput() else { return }
        inputSessionEndedAction()
    }

    func selectItem(
        _ itemId: UUID,
        shiftPressed: Bool,
        cursorPosition: Int?
    ) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        selectItemAction(itemId, shiftPressed, cursorPosition)
    }

    func selectItem(_ itemId: UUID, _ shiftPressed: Bool, _ cursorPosition: Int?) {
        selectItem(
            itemId,
            shiftPressed: shiftPressed,
            cursorPosition: cursorPosition
        )
    }

    func clearSelection() {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        clearSelectionAction()
    }

    func captureDragSelectionBefore() {
        guard access.isEditable, allowsAction() else { return }
        captureDragSelectionBeforeAction()
    }

    func discardPreparedDragSelection() {
        guard access.isEditable, allowsAction() else { return }
        discardPreparedDragSelectionAction()
    }

    @discardableResult
    func beginDragSelection(_ itemId: UUID, _ cursorPosition: Int?) -> Bool {
        guard access.isEditable, allowsAction() else { return false }
        return beginDragSelectionAction(itemId, cursorPosition)
    }

    @discardableResult
    func beginDragSelection(itemId: UUID, cursorPosition: Int? = nil) -> Bool {
        beginDragSelection(itemId, cursorPosition)
    }

    func updateDragSelection(_ itemId: UUID) {
        guard access.isEditable, allowsAction() else { return }
        updateDragSelectionAction(itemId)
    }

    func updateDragSelection(to itemId: UUID) {
        updateDragSelection(itemId)
    }

    func endDragSelection() {
        guard access.isEditable, allowsAction() else { return }
        endDragSelectionAction()
    }

    func cancelDragSelection() {
        guard access.isEditable, allowsAction() else { return }
        cancelDragSelectionAction()
    }

    var hasMultipleSelection: Bool {
        access.isEditable && allowsAction() && hasMultipleSelectionAction()
    }

    func addItem(_ destination: TodoDropDestination) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        addItemAction(destination)
    }

    @discardableResult
    func enterPressed(_ itemId: UUID, _ action: EnterAction) -> Bool {
        guard access.isEditable, allowsAction() else { return false }
        beforeExplicitAction()
        return enterPressedAction(itemId, action)
    }

    @discardableResult
    func deletePressed(
        _ itemId: UUID,
        textSelection: TodoTextSelection
    ) -> Bool {
        guard access.isEditable, allowsAction() else { return false }
        beforeExplicitAction()
        return deletePressedAction(itemId, textSelection)
    }

    func deletePressed(_ itemId: UUID, _ textSelection: TodoTextSelection) -> Bool {
        deletePressed(itemId, textSelection: textSelection)
    }

    /// 供已经确认没有文字选区的外部动作使用。
    @discardableResult
    func deletePressed(_ itemId: UUID) -> Bool {
        deletePressed(itemId, textSelection: TodoTextSelection(location: 0, length: 0))
    }

    @discardableResult
    func prepareItemDrag(_ itemId: UUID) -> Bool {
        guard access.isEditable, allowsAction() else { return false }
        return prepareItemDragAction(itemId)
    }

    func toggleCompleted(_ itemId: UUID) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        toggleCompletedAction(itemId)
    }

    func indent(_ itemId: UUID) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        indentAction(itemId, filteredSections.hiddenItemIDs)
    }

    func outdent(_ itemId: UUID) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        outdentAction(itemId)
    }

    func moveFocus(
        itemId: UUID,
        direction: TodoEditorFocusMoveDirection,
        cursorPosition: Int,
        horizontalOffset: CGFloat?
    ) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        moveFocusAction(itemId, direction, cursorPosition, horizontalOffset)
    }

    func moveFocus(
        _ itemId: UUID,
        _ direction: TodoEditorFocusMoveDirection,
        _ cursorPosition: Int,
        _ horizontalOffset: CGFloat?
    ) {
        moveFocus(
            itemId: itemId,
            direction: direction,
            cursorPosition: cursorPosition,
            horizontalOffset: horizontalOffset
        )
    }

    func moveItemByKeyboard(
        itemId: UUID,
        direction: TodoParentChildGroupMoveDirection
    ) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        moveItemByKeyboardAction(itemId, direction)
    }

    func moveItemByKeyboard(
        _ itemId: UUID,
        _ direction: TodoParentChildGroupMoveDirection
    ) {
        moveItemByKeyboard(itemId: itemId, direction: direction)
    }

    func moveDraggedItem(
        _ itemId: UUID,
        _ destination: TodoDropDestination,
        _ insertionIndex: Int,
        _ indentLevel: Int
    ) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        moveDraggedItemAction(itemId, destination, insertionIndex, indentLevel)
    }

    func moveDraggedItem(
        itemId: UUID,
        destination: TodoDropDestination,
        insertionIndex: Int,
        indentLevel: Int
    ) {
        moveDraggedItem(itemId, destination, insertionIndex, indentLevel)
    }

    func moveDraggedItemToSidebar(
        _ itemId: UUID,
        _ destination: SidebarDestination
    ) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        moveDraggedItemToSidebarAction(itemId, destination)
    }

    func moveDraggedItemToSidebar(
        itemId: UUID,
        destination: SidebarDestination
    ) {
        moveDraggedItemToSidebar(itemId, destination)
    }

    func sectionDateChanged(_ sectionId: UUID, _ date: Date) {
        guard access.isEditable, allowsAction() else { return }
        beforeExplicitAction()
        sectionDateChangedAction(sectionId, date)
    }

    @discardableResult
    func escapePressed() -> Bool {
        guard access.isEditable, allowsAction(), hasMultipleSelection else { return false }
        clearSelectionAction()
        return true
    }
}
