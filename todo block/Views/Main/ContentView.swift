//
//  ContentView.swift
//  todo block
//
//  Created by 宋科儒 on 2026/1/17.
//

import SwiftData
import SwiftUI

struct ContentView: View {
    private var historyPresentation: TodoHistoryPresentationCoordinator {
        .shared
    }

    @State private var day: MainWindowDay
    @State private var selectedDestination: SidebarDestination
    @State private var lastMonthDestination: SidebarDestination

    @State private var injectionHook = Date()
    @AppStorage(TodoAppearance.preferenceKey) private var appearance = TodoAppearance.system

    init(now: @escaping () -> Date = { .now }) {
        let day = MainWindowDay(now: now)
        _day = State(initialValue: day)
        _selectedDestination = State(initialValue: day.month)
        _lastMonthDestination = State(initialValue: day.month)
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(
                selectedDestination: $selectedDestination
            )
            .navigationSplitViewColumnWidth(min: 150, ideal: 235)
        } detail: {
            VStack(spacing: 0) {
                MainDetailHostView(
                    selectedDestination: selectedDestination,
                    fallbackMonthDestination: lastMonthDestination
                )
                .frame(minHeight: 0, maxHeight: .infinity)
                if TodoStore.shared.hasUnsavedChanges {
                    TodoUnsavedChangesNotice()
                        .padding(.horizontal)
                        .padding(.bottom)
                }
            }
            .frame(minHeight: 0, maxHeight: .infinity)
            .background(TodoDesignTokens.windowBackground.ignoresSafeArea())
        }
        .environment(day)
        .toolbar(removing: .title)
        .frame(minWidth: 600, minHeight: 400)
        .coordinateSpace(name: "main-window")
        .id(injectionHook)
        .onChange(of: appearance, initial: true) { _, mode in
            NSApp.appearance = mode.appearance
        }
        .onAppear {
            day.refresh()
            if let request = historyPresentation.revealRequest {
                selectedDestination = request.destination
            }
        }
        .onChange(of: selectedDestination) { _, newValue in
            if case .month = newValue {
                lastMonthDestination = newValue
            }
        }
        .onChange(of: historyPresentation.revealRequest) { _, request in
            guard let request else { return }
            selectedDestination = request.destination
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"))
        ) { _ in
            injectionHook = Date()
        }
    }
}

private struct TodoUnsavedChangesNotice: View {
    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text("待办尚未保存").font(.headline)
                Text("应用会继续自动重试。退出前请保持应用打开，直到此提示消失。")
                    .font(.callout)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding()
        .foregroundStyle(.primary)
        .background(.regularMaterial, in: .rect(cornerRadius: 8))
        .shadow(radius: 2)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    let container = TodoPreviewSupport.bootstrap()
    return ContentView()
        .modelContainer(container)
}
