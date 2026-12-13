//
//  MenuBarView.swift
//  todo block
//
//  Created by Claude on 2026/1/17.
//

import AppKit
import SwiftData
import SwiftUI

struct MenuBarView: View {
    let onOpenMainWindow: () -> Void

    @State private var participation: TodoListParticipationModule

    private var store: TodoStore { TodoStore.shared }
    private var selectionManager: SelectionManager { participation.selectionManager }
    private let todaySectionId = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 1))

    private var todayItems: [TodoItem] {
        store.items(for: participation.displayedDate)
    }

    private var editorSections: [TodoEditorSectionSnapshot] {
        [
            TodoEditorSectionSnapshot(
                id: todaySectionId,
                title: "今日待办",
                destination: .scheduled(date: participation.displayedDate),
                items: todayItems.map {
                    TodoEditorItemSnapshot(item: $0, selectionManager: selectionManager)
                }
            )
        ]
    }

    init(onOpenMainWindow: @escaping () -> Void = {}) {
        self.onOpenMainWindow = onOpenMainWindow
        let actionModule = TodoListActionModule(
            store: .shared,
            selectionManager: SelectionManager(historyContext: .menuBar),
            commandScope: .today,
            allowsSidebarMoves: false
        )
        _participation = State(
            initialValue: TodoListParticipationModule(
                actionModule: actionModule,
                participationIdentity: .menuBar,
                retainsHistoryRevealsWhileInactive: false
            )
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let icon = NSApplication.shared.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 36, height: 36)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                Text("ToDo Block")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(TodoDesignTokens.text)
                Spacer()
                Text(participation.displayedDate, format: .dateTime.month().day().weekday(.abbreviated))
                    .font(.callout)
                    .foregroundStyle(TodoDesignTokens.secondaryText)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .background(Color(nsColor: TodoDesignTokens.sidebar))

            if store.hasUnsavedChanges {
                Label("待办尚未保存，正在自动重试", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
            }

            if participation.requiresReopening {
                Label("日期已变化，请关闭后重新打开", systemImage: "calendar.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .accessibilityIdentifier("menuBarReopenNotice")
            }

            Divider()

            TodoEditorRepresentable(
                sections: editorSections,
                emptyTitle: "今天没有待办事项",
                editorEntry: participation.editorEntry,
                revealRequest: participation.visibleHistoryRevealRequest
            )
            .frame(minHeight: 80, maxHeight: 350)
            .overlay(alignment: .bottom) {
                TodoListFeedbackToast(feedback: participation.feedback)
                    .padding(10)
            }

            Divider()

            // 底部操作栏
            HStack {
                Button(action: addTodayItem) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.circle.fill")
                        Text("添加")
                    }
                    .font(.callout.weight(.medium))
                    .frame(minHeight: 22)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(participation.requiresReopening)
                .foregroundStyle(TodoDesignTokens.tint)

                Spacer()

                if selectionManager.selectedItemIds.count > 1 {
                    Text("已选 \(selectionManager.selectedItemIds.count) 项")
                        .font(.subheadline)
                        .foregroundStyle(TodoDesignTokens.secondaryText)

                    Spacer()
                }

                Button(action: onOpenMainWindow) {
                    Text("打开应用")
                        .frame(minHeight: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.medium))
                .foregroundStyle(TodoDesignTokens.tint)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 4)
        }
        .frame(width: 320)
        .background(TodoDesignTokens.windowBackground)
        .onAppear {
            participation.updateTemporaryParticipation(
                isVisible: MenuBarStatusItemController.shared.isPopoverShown
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .menuBarPopoverWillShow)) { _ in
            participation.updateTemporaryParticipation(isVisible: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .menuBarPopoverDidClose)) { _ in
            participation.updateTemporaryParticipation(isVisible: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            participation.validateDisplayedDate()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in
            participation.validateDisplayedDate()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            participation.validateDisplayedDate()
        }
        .task(id: participation.isActive) {
            guard participation.isActive else { return }
            while Task.isCancelled == false, participation.validateDisplayedDate() {
                let now = Date.now
                guard let end = Calendar.current.dateInterval(of: .day, for: now)?.end else { return }
                do {
                    try await Task.sleep(for: .seconds(max(1, end.timeIntervalSince(now))))
                } catch {
                    return
                }
            }
        }
        .onDisappear {
            participation.updateTemporaryParticipation(isVisible: false)
        }
        .gesture(
            TapGesture().onEnded {
                handleBackgroundTap()
            },
            including: .gesture
        )
    }
}

// MARK: - Actions

private extension MenuBarView {
    func addTodayItem() {
        participation.editorEntry.addItem(.scheduled(date: participation.displayedDate))
    }

    func handleBackgroundTap() {
        participation.performDirectAction { $0.clearSelection() }
    }
}

#Preview {
    let container = TodoPreviewSupport.bootstrap()
    return MenuBarView()
        .modelContainer(container)
}
