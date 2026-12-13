//
//  TodoListView.swift
//  todo block
//
//  Created by Claude on 2026/1/17.
//

import SwiftUI
import SwiftData

struct TodoListView: View {
    let year: Int
    let month: Int
    var isActiveContext: Bool = true

    @State private var participation: TodoListParticipationModule
    @Environment(MainWindowDay.self) private var day: MainWindowDay?
    @AppStorage("addTodayMode") private var addTodayModeRaw: String = TodoTodayAdditionMode.carryOver.rawValue

    private var addTodayMode: TodoTodayAdditionMode {
        get { TodoTodayAdditionMode(rawValue: addTodayModeRaw) ?? .carryOver }
    }

    private var store: TodoStore { TodoStore.shared }
    private var selectionManager: SelectionManager { participation.selectionManager }

    init(year: Int, month: Int, isActiveContext: Bool = true) {
        self.year = year
        self.month = month
        self.isActiveContext = isActiveContext
        let actionModule = TodoListActionModule(
            store: .shared,
            selectionManager: SelectionManager(historyContext: .mainWindow),
            commandScope: .scheduledMonth(year: year, month: month)
        )
        _participation = State(
            initialValue: TodoListParticipationModule(
                actionModule: actionModule,
                participationIdentity: .mainWindow
            )
        )
    }

    private var daySections: [DaySection] {
        store.sections(year: year, month: month)
    }

    private var appKitEditorSections: [TodoEditorSectionSnapshot] {
        daySections.map { section in
            TodoEditorSectionSnapshot(
                section: section,
                items: store.items(for: section.date),
                selectionManager: selectionManager
            )
        }
    }

    private var clipboardScope: TodoClipboardScope {
        .scheduledMonth(year: year, month: month)
    }

    var body: some View {
        let selectedCount = selectionManager.selectedItemIds.count
        VStack(spacing: 0) {
            MainListEditor(
                sections: appKitEditorSections,
                emptyTitle: "暂无待办",
                participation: participation,
                isActiveContext: isActiveContext
            ) {
                TodayAdditionControl(mode: addTodayMode, add: executeAddToday) { mode in
                    addTodayModeRaw = mode.rawValue
                }
            }

            if selectedCount > 1 {
                Text("已选 \(selectedCount) 项")
                    .font(.callout)
                    .foregroundStyle(TodoDesignTokens.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 10)
            }
        }
        .onAppear {
            participation.updateScope(clipboardScope)
            participation.appear(isActive: isActiveContext)
        }
        .onChange(of: isActiveContext) { _, newValue in
            participation.update(isActive: newValue)
        }
        .onChange(of: clipboardScope) { _, _ in
            participation.updateScope(clipboardScope)
        }
        .onDisappear {
            participation.update(isActive: false)
        }
    }

    private func executeAddToday() {
        participation.performDirectAction { actions in
            day?.refresh()
            actions.addToday(mode: addTodayMode)
        }
    }
}

private struct TodayAdditionControl: View {
    let mode: TodoTodayAdditionMode
    let add: () -> Void
    let selectMode: (TodoTodayAdditionMode) -> Void
    @State private var showModePopover = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: add) {
                Label("添加今日待办", systemImage: "plus")
                    .font(.title3.weight(.semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(.rect)
            }
            .accessibilityIdentifier("add-today")
            .help(mode == .carryOver ? "添加今日待办，新建分组时接续未完成待办" : "添加今日待办，新建分组时空白开始")

            Button {
                showModePopover.toggle()
            } label: {
                Label("选择新建今日分组的方式", systemImage: "chevron.down")
                    .font(.caption.bold())
                    .frame(width: 20, height: 26)
                    .contentShape(.rect)
            }
            .accessibilityIdentifier("add-today-mode")
            .accessibilityValue(mode == .carryOver ? "接续未完成待办" : "空白开始")
            .help("选择新建今日分组的方式")
            .popover(isPresented: $showModePopover, arrowEdge: .top) {
                TodayModePanel(selection: mode) { newMode in
                    selectMode(newMode)
                    showModePopover = false
                }
            }
        }
        .fixedSize()
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .foregroundStyle(TodoDesignTokens.tint)
        .accessibilityElement(children: .contain)
    }
}

private struct TodayModePanel: View {
    let selection: TodoTodayAdditionMode
    let select: (TodoTodayAdditionMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("新建今日分组时")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(TodoDesignTokens.secondaryText)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            ForEach([TodoTodayAdditionMode.carryOver, .blank], id: \.self) { mode in
                if mode == .blank {
                    Divider().padding(.horizontal, 12)
                }
                Button {
                    select(mode)
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "checkmark")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(TodoDesignTokens.tint)
                            .opacity(selection == mode ? 1 : 0)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode == .carryOver ? "接续未完成待办" : "空白开始")
                                .font(.body.weight(.medium))
                                .foregroundStyle(selection == mode ? TodoDesignTokens.tint : TodoDesignTokens.text)
                            Text(mode == .carryOver ? "移入上一日期分组的未完成项，保留层级" : "创建一个空的今日待办分组")
                                .font(.subheadline)
                                .foregroundStyle(TodoDesignTokens.secondaryText)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == mode ? .isSelected : [])
            }
            Text("已有今日分组时，点加号只添加一条待办")
                .font(.caption)
                .foregroundStyle(TodoDesignTokens.secondaryText)
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
        }
        .padding(.vertical, 4)
        .frame(width: 280)
        .background(TodoDesignTokens.windowBackground)
    }
}

#Preview {
    let container = TodoPreviewSupport.bootstrap()

    return TodoListView(year: 2026, month: 1)
        .modelContainer(container)
}
