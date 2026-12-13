import SwiftUI

/// 日程和长期共用主窗口的显示偏好。菜单栏保留独立的今日列表。
struct MainListEditor<Trailing: View>: View {
    let sections: [TodoEditorSectionSnapshot]
    let emptyTitle: String
    let participation: TodoListParticipationModule
    let isActiveContext: Bool
    @ViewBuilder let trailing: Trailing
    @AppStorage("showsCompletedInMainWindow") private var showsCompleted = true

    var body: some View {
        let presented = showsCompleted ? sections : sections.map { $0.hidingCompleted() }
        let selection = participation.selectionManager
        let correction = showsCompleted ? nil : selection.excludingHiddenRows(in: presented)
        TodoEditorRepresentable(
            sections: presented,
            emptyTitle: emptyTitle,
            editorEntry: showsCompleted
                ? participation.editorEntry
                : participation.editorEntry.navigatingVisibleRows(in: presented),
            revealRequest: participation.visibleHistoryRevealRequest
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            TodoListFeedbackToast(feedback: participation.feedback)
                .padding(12)
        }
        .toolbar {
            if isActiveContext {
                ListDisplayToolbar(showsCompleted: showsCompleted, toggleCompleted: toggleCompleted) {
                    trailing
                }
            }
        }
        .onChange(of: correction, initial: true) { _, state in
            if let state { selection.restore(state) }
        }
    }

    private func toggleCompleted() {
        participation.performDirectAction { actions in
            // 只在当前编辑行将被移除时收尾输入。其余行切换显示时保留组词和光标。
            if showsCompleted, sections.contains(where: { section in
                section.items.contains(where: { $0.isFocused && $0.isCompleted })
                    && !section.hidingCompleted().items.contains(where: \.isFocused)
            }) {
                actions.finishInputBeforeSuspending()
            }
            showsCompleted.toggle()
        }
    }
}

extension SelectionManager {
    /// 不干预其他月份暂存的选区。只移除当前列表中确实被隐藏的行。
    func excludingHiddenRows(in sections: [TodoEditorSectionSnapshot]) -> TodoSelectionState? {
        guard !selectedItemIds.isEmpty || focusedItemId != nil || lastSelectedId != nil else { return nil }
        let filtered = sections.filter { $0.allItems.count != $0.items.count }
        guard !filtered.isEmpty else { return nil }
        let hidden = Set(filtered.flatMap { $0.allItems.map(\.id) })
            .subtracting(filtered.flatMap { $0.items.map(\.id) })
        let remaining = selectedItemIds.subtracting(hidden)
        let focus = focusedItemId.flatMap { hidden.contains($0) ? nil : $0 }
        let anchor = lastSelectedId.flatMap { hidden.contains($0) ? nil : $0 }
        guard remaining != selectedItemIds || focus != focusedItemId || anchor != lastSelectedId else {
            return nil
        }
        let first = sections.lazy.flatMap(\.items).first(where: { remaining.contains($0.id) })?.id
        return TodoSelectionState(
            focusedItemId: focus ?? first, selectedItemIds: remaining, lastSelectedId: anchor ?? first,
            cursorPosition: focus == nil ? 0 : cursorPosition,
            textSelectionLength: focus == nil ? 0 : textSelectionLength,
            focusesText: focus != nil && selectedItemIds.count <= 1 && focusesText
        )
    }
}
