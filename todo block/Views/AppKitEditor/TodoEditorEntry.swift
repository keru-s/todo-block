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

/// 待办编辑器唯一的动作入口。
///
/// 这个入口同时表达编辑器权限、原生识别结果和连续编辑区过程。视图只把
/// 识别到的事实交给入口；列表参与、用户状态和操作单元仍由列表动作模块
/// 及其已有规则负责。所有闭包都是显式接线，编辑器不会依赖默认空动作。
struct TodoEditorEntry {
    struct Actions {
        let claimCurrentList: () -> Bool
        let titleChanged: (UUID, TodoTextEditEvent) -> Void
        let textSelectionChanged: (UUID, TodoTextSelection) -> Void
        let inputSessionEnded: () -> Void
        let selectItem: (UUID, Bool, Int?) -> Void
        let clearSelection: () -> Void
        let captureDragSelectionBefore: () -> Void
        let discardPreparedDragSelection: () -> Void
        let beginDragSelection: (UUID, Int?) -> Bool
        let updateDragSelection: (UUID) -> Void
        let endDragSelection: () -> Void
        let cancelDragSelection: () -> Void
        let hasMultipleSelection: () -> Bool
        let addItem: (TodoDropDestination) -> Void
        let enterPressed: (UUID, EnterAction) -> Bool
        let deletePressed: (UUID, TodoTextSelection) -> Bool
        let prepareItemDrag: (UUID) -> Bool
        let dropLayout: (UUID, TodoDropDestination) -> TodoGroupDropLayout?
        let reportDropRejection: (TodoListActionRejection) -> Void
        let toggleCompleted: (UUID) -> Void
        let indent: (UUID) -> Void
        let outdent: (UUID) -> Void
        let moveFocus: (UUID, VerticalMoveDirection, Int, CGFloat?) -> Void
        let moveItemByKeyboard: (UUID, TodoParentChildGroupMoveDirection) -> Void
        let moveDraggedItem: (UUID, TodoDropDestination, Int, Int) -> Void
        let moveDraggedItemToSidebar: (UUID, SidebarDestination) -> Void
        let sectionDateChanged: (UUID, Date) -> Void
        let canChangeSectionDate: (Date, Date) -> Bool
    }

    // 每次刷新都要给现有行重新绑定入口。共享不可变的动作表，避免逐行复制闭包。
    private final class Binding {
        let actions: Actions
        init(_ actions: Actions) { self.actions = actions }
    }
    private let binding: Binding?
    private var actions: Actions? { binding?.actions }
    private var input: Actions? { allowsInput() ? actions : nil }
    private var available: Actions? { allowsAction() ? actions : nil }

    private func explicitActions() -> Actions? {
        guard let available else { return nil }
        beforeExplicitAction()
        return available
    }
    var access: TodoEditorAccess { binding == nil ? .readOnly : .editable }
    static let readOnly = TodoEditorEntry(nil)

    init(_ actions: Actions?) {
        binding = actions.map(Binding.init)
    }

    func canChangeSectionDate(_ source: Date, _ target: Date) -> Bool {
        available?.canChangeSectionDate(source, target) ?? false
    }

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

    func withBeforeExplicitAction(_ action: @escaping () -> Void) -> TodoEditorEntry {
        var copy = self
        copy.beforeExplicitAction = action
        return copy
    }

    @discardableResult
    func claimCurrentList() -> Bool {
        available?.claimCurrentList() ?? false
    }

    func titleChanged(_ itemId: UUID, _ event: TodoTextEditEvent) {
        input?.titleChanged(itemId, event)
    }

    func textSelectionChanged(_ itemId: UUID, _ selection: TodoTextSelection) {
        input?.textSelectionChanged(itemId, selection)
    }

    func inputSessionEnded() {
        input?.inputSessionEnded()
    }

    func selectItem(
        _ itemId: UUID,
        shiftPressed: Bool,
        cursorPosition: Int?
    ) {
        explicitActions()?.selectItem(itemId, shiftPressed, cursorPosition)
    }

    func clearSelection() {
        explicitActions()?.clearSelection()
    }

    func captureDragSelectionBefore() {
        available?.captureDragSelectionBefore()
    }

    func discardPreparedDragSelection() {
        available?.discardPreparedDragSelection()
    }

    @discardableResult
    func beginDragSelection(_ itemId: UUID, _ cursorPosition: Int?) -> Bool {
        available?.beginDragSelection(itemId, cursorPosition) ?? false
    }

    func updateDragSelection(_ itemId: UUID) {
        available?.updateDragSelection(itemId)
    }

    func endDragSelection() {
        available?.endDragSelection()
    }

    func cancelDragSelection() {
        available?.cancelDragSelection()
    }

    var hasMultipleSelection: Bool {
        allowsAction() && actions?.hasMultipleSelection() == true
    }

    func addItem(_ destination: TodoDropDestination) {
        explicitActions()?.addItem(destination)
    }

    @discardableResult
    func enterPressed(_ itemId: UUID, _ action: EnterAction) -> Bool {
        explicitActions()?.enterPressed(itemId, action) ?? false
    }

    @discardableResult
    func deletePressed(
        _ itemId: UUID,
        textSelection: TodoTextSelection
    ) -> Bool {
        explicitActions()?.deletePressed(itemId, textSelection) ?? false
    }

    /// 供已经确认没有文字选区的外部动作使用。
    @discardableResult
    func deletePressed(_ itemId: UUID) -> Bool {
        deletePressed(itemId, textSelection: TodoTextSelection(location: 0, length: 0))
    }

    @discardableResult
    func prepareItemDrag(_ itemId: UUID) -> Bool {
        available?.prepareItemDrag(itemId) ?? false
    }

    func dropLayout(_ itemId: UUID, destination: TodoDropDestination) -> TodoGroupDropLayout? {
        available?.dropLayout(itemId, destination)
    }

    /// 落点未被接受时只说明原因，保留当前输入、选择与操作历史。
    func reportDropRejection(_ reason: TodoListActionRejection) {
        available?.reportDropRejection(reason)
    }

    func toggleCompleted(_ itemId: UUID) {
        explicitActions()?.toggleCompleted(itemId)
    }

    func indent(_ itemId: UUID) {
        explicitActions()?.indent(itemId)
    }

    func outdent(_ itemId: UUID) {
        explicitActions()?.outdent(itemId)
    }

    func moveFocus(
        itemId: UUID,
        direction: VerticalMoveDirection,
        cursorPosition: Int,
        horizontalOffset: CGFloat?
    ) {
        explicitActions()?.moveFocus(itemId, direction, cursorPosition, horizontalOffset)
    }

    func moveItemByKeyboard(
        itemId: UUID,
        direction: TodoParentChildGroupMoveDirection
    ) {
        explicitActions()?.moveItemByKeyboard(itemId, direction)
    }

    func moveDraggedItem(
        _ itemId: UUID,
        _ destination: TodoDropDestination,
        _ insertionIndex: Int,
        _ indentLevel: Int
    ) {
        explicitActions()?.moveDraggedItem(itemId, destination, insertionIndex, indentLevel)
    }

    func moveDraggedItemToSidebar(
        _ itemId: UUID,
        _ destination: SidebarDestination
    ) {
        explicitActions()?.moveDraggedItemToSidebar(itemId, destination)
    }

    func sectionDateChanged(_ sectionId: UUID, _ date: Date) {
        explicitActions()?.sectionDateChanged(sectionId, date)
    }

    @discardableResult
    func escapePressed() -> Bool {
        guard let actions, allowsAction(), hasMultipleSelection else { return false }
        actions.clearSelection()
        return true
    }
}
