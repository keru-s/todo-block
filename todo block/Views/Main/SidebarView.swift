//
//  SidebarView.swift
//  todo block
//
//  Created by Claude on 2026/1/17.
//

import AppKit
import SwiftData
import SwiftUI

struct SidebarView: View {
    @Query(sort: \DaySection.date, order: .reverse) private var allSections: [DaySection]

    @Binding var selectedDestination: SidebarDestination
    @State private var dragSession = TodoEditorDragSession.shared
    @State private var isChoosingMonth = false
    @State private var pickerYear: Int?

    private var currentMonth: SidebarDestination {
        let now = Date.now
        return .month(
            year: Calendar.current.component(.year, from: now),
            month: Calendar.current.component(.month, from: now)
        )
    }

    init(selectedDestination: Binding<SidebarDestination>) {
        self._selectedDestination = selectedDestination
    }

    private func select(_ destination: SidebarDestination) {
        selectedDestination = destination
        isChoosingMonth = false
    }

    var body: some View {
        let store = TodoStore.shared
        let today = currentMonth
        let calendarMonth = selectedDestination == .longTerm ? today : selectedDestination
        let index = SidebarMonths(sections: allSections, currentMonth: today)
        let showsMonths = isChoosingMonth || dragSession.isDragging

        List(selection: Binding<SidebarDestination?>(
            get: { isChoosingMonth ? nil : selectedDestination },
            set: { newValue in
                if let newValue {
                    select(newValue)
                }
            }
        )) {
            Section {
                Button {
                    select(today)
                } label: {
                    SidebarRow(
                        symbol: "sun.max",
                        title: "今天",
                        isSelected: selectedDestination == today,
                        count: store.todayItems().count { !$0.isCompleted }
                    )
                }
                .buttonStyle(.plain)
                .padding(.top, 20)
                .help("查看今天所在的月份")
                .selectionDisabled()

                SidebarDropTargetRow(destination: .longTerm, dragSession: dragSession) {
                    SidebarRow(
                        symbol: "infinity",
                        title: "长期",
                        isSelected: selectedDestination == .longTerm,
                        count: store.longTermItems(isUrgent: true).count { !$0.isCompleted }
                            + store.longTermItems(isUrgent: false).count { !$0.isCompleted }
                    )
                }
                .tag(SidebarDestination.longTerm)

                SidebarMonthSwitcher(
                    month: calendarMonth,
                    index: index,
                    isExpanded: showsMonths,
                    pickerYear: $pickerYear,
                    toggle: { isChoosingMonth.toggle() },
                    select: select
                )
                .selectionDisabled()
                .anchorPreference(key: SidebarContentEnd<SidebarMonthSwitcher>.self, value: .bounds) { $0 }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .overlayPreferenceValue(SidebarContentEnd<SidebarMonthSwitcher>.self) { switcher in
            GeometryReader { geometry in
                if let switcher {
                    let top = geometry[switcher].maxY
                    ZStack(alignment: .top) {
                        // 预先布局落点，拖动开始和松手可能发生在同一帧。
                        SidebarMonthGrid(
                            index: index, selectedDestination: selectedDestination, pickerYear: $pickerYear,
                            dragSession: dragSession, select: select
                        )
                        .opacity(showsMonths ? 1 : 0)
                        .disabled(!showsMonths)
                        .allowsHitTesting(showsMonths)
                        .accessibilityHidden(!showsMonths)

                        if !showsMonths, case let .month(year, month) = calendarMonth {
                            VStack(spacing: 0) {
                                SidebarCalendar(
                                    year: year, month: month,
                                    markedDates: allSections.map(\.date),
                                    isActive: selectedDestination != .longTerm
                                )
                                SidebarWaterlight()
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .frame(height: max(0, geometry.size.height - top), alignment: .top)
                    .offset(y: top)
                }
            }
        }
        .onChange(of: calendarMonth, initial: true) { _, month in
            if case let .month(year, _) = month { pickerYear = year }
        }
        .onChange(of: showsMonths) { _, isOpen in
            if !isOpen, case let .month(year, _) = calendarMonth { pickerYear = year }
        }
        .background(Color(nsColor: TodoDesignTokens.sidebar).ignoresSafeArea())
        .frame(minWidth: 150)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                SidebarTitle(selection: selectedDestination)
            }
            .withoutToolbarGlass()
        }
    }
}

/// 保持原有月份集合。没有分组的格子只标出位置，不接收点击或拖放。
struct SidebarMonths {
    let years: [Int]
    let destinations: [SidebarDestination]
    let marked: Set<SidebarDestination>

    init(sections: [DaySection], currentMonth: SidebarDestination) {
        let marked = Set(sections.map { SidebarDestination.month(year: $0.year, month: $0.month) })
        self.marked = marked
        var grouped: [Int: [Int]] = [:]
        for case let .month(year, month) in marked.union([currentMonth]) {
            grouped[year, default: []].append(month)
        }
        years = grouped.keys.sorted(by: >)
        destinations = years.flatMap { year in
            grouped[year, default: []].sorted(by: >).map { .month(year: year, month: $0) }
        }
    }
}

private struct SidebarMonthGrid: View {
    let index: SidebarMonths
    let selectedDestination: SidebarDestination
    @Binding var pickerYear: Int?
    let dragSession: TodoEditorDragSession
    let select: (SidebarDestination) -> Void

    var body: some View {
        GeometryReader { geometry in
            let height = min(176, max(0, geometry.size.height - 12))
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEach(index.years, id: \.self) { year in
                            Grid(horizontalSpacing: 4, verticalSpacing: 0) {
                                ForEach(0..<4) { row in
                                    GridRow {
                                        ForEach(0..<3) { column in
                                            monthButton(year: year, number: row * 3 + column + 1)
                                                .frame(height: height / 4)
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 12)
                            .id(year)
                        }
                    }
                    .scrollTargetLayout()
                }
                .frame(height: height)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $pickerYear, anchor: .top)
                .scrollIndicators(.hidden)
                .padding(.top, 12)
                SidebarWaterlight()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func monthButton(year: Int, number: Int) -> some View {
        let destination = SidebarDestination.month(year: year, month: number)
        let selected = destination == selectedDestination
        let marked = index.marked.contains(destination)
        if index.destinations.contains(destination) {
            Button {
                select(destination)
            } label: {
                Text("\(number) 月")
                    .font(.body.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? TodoDesignTokens.windowBackground : TodoDesignTokens.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(selected ? TodoDesignTokens.tint : .clear, in: .rect(cornerRadius: 8))
                    .overlay(alignment: .bottom) {
                        if marked {
                            Circle()
                                .fill(selected ? TodoDesignTokens.windowBackground : TodoDesignTokens.tint)
                                .frame(width: 4, height: 4)
                                .padding(.bottom, 3)
                        }
                    }
                    .overlay {
                        if dragSession.hoveredSidebarDestination == destination {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(TodoDesignTokens.tint, lineWidth: 2)
                                .background(TodoDesignTokens.selectionTint.opacity(0.45), in: .rect(cornerRadius: 8))
                        }
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(year) 年 \(number) 月"))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .background(SidebarDropFrameReader(destination: destination, dragSession: dragSession))
            .padding(.vertical, 2)
        } else {
            Text("\(number) 月")
                .font(.body)
                .foregroundStyle(TodoDesignTokens.secondaryText.opacity(0.65))
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }
}

private struct SidebarContentEnd<Row>: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct SidebarDropTargetRow<Content: View>: View {
    let destination: SidebarDestination
    @Bindable var dragSession: TodoEditorDragSession
    @ViewBuilder let content: Content

    private var isHighlighted: Bool {
        dragSession.hoveredSidebarDestination == destination
    }

    var body: some View {
        content
            .background {
                SidebarDropFrameReader(destination: destination, dragSession: dragSession)
            }
            .overlay {
                if isHighlighted {
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(TodoDesignTokens.tint, lineWidth: 2)
                        .padding(.horizontal, -6)
                        .padding(.vertical, -4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .listRowBackground(Color.clear)
    }
}

private struct SidebarDropFrameReader: NSViewRepresentable {
    let destination: SidebarDestination
    let dragSession: TodoEditorDragSession

    func makeNSView(context: Context) -> SidebarDropFrameView {
        let view = SidebarDropFrameView()
        view.destination = destination
        view.dragSession = dragSession
        return view
    }

    func updateNSView(_ nsView: SidebarDropFrameView, context: Context) {
        nsView.destination = destination
        nsView.dragSession = dragSession
        nsView.updateFrame()
    }
}

@MainActor
final class SidebarDropFrameView: NSView {
    private static var owners: [SidebarDestination: ObjectIdentifier] = [:]
    var destination: SidebarDestination?
    var dragSession: TodoEditorDragSession?
    private var registeredDestination: SidebarDestination?
    private weak var registeredDragSession: TodoEditorDragSession?
    private weak var observedWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateWindowObservers()
        updateFrame()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            unregisterCurrentTarget()
            removeWindowObservers()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateFrame()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        updateFrame()
    }

    func updateFrame() {
        guard let destination, let dragSession, let window else {
            unregisterCurrentTarget()
            return
        }

        if registeredDestination != destination || registeredDragSession !== dragSession {
            unregisterCurrentTarget()
        }

        // AppKit 的 visibleRect 可能延伸到整块滚动区域。每个月只接受自身可见的部分。
        let target = destination == .longTerm ? visibleRect : bounds.intersection(visibleRect)
        let frameInWindow = target.isEmpty ? .zero : convert(target, to: nil)
        if let owner = Self.owners[destination], owner != ObjectIdentifier(self),
           registeredDestination == destination || frameInWindow.isEmpty {
            return
        }
        let originInScreen = window.convertPoint(toScreen: frameInWindow.origin)
        let frameInScreen = CGRect(origin: originInScreen, size: frameInWindow.size)
        Self.owners[destination] = ObjectIdentifier(self)
        dragSession.registerSidebarTarget(destination, frame: frameInScreen)
        registeredDestination = destination
        registeredDragSession = dragSession
    }

    @objc private func geometryChanged(_ notification: Notification) {
        updateFrame()
    }

    private func updateWindowObservers() {
        guard observedWindow !== window else { return }
        removeWindowObservers()
        guard let window else { return }
        observedWindow = window
        var ancestor = superview
        while let view = ancestor, !(view is NSTableRowView) {
            ancestor = view.superview
        }
        if let row = ancestor {
            row.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(geometryChanged(_:)),
                name: NSView.frameDidChangeNotification,
                object: row
            )
        }
        if let clipView = enclosingScrollView?.contentView {
            clipView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(geometryChanged(_:)),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(geometryChanged(_:)),
            name: NSWindow.didMoveNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(geometryChanged(_:)),
            name: NSWindow.didResizeNotification,
            object: window
        )
    }

    private func removeWindowObservers() {
        guard let observedWindow else { return }
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.didMoveNotification,
            object: observedWindow
        )
        NotificationCenter.default.removeObserver(
            self,
            name: NSWindow.didResizeNotification,
            object: observedWindow
        )
        self.observedWindow = nil
    }

    private func unregisterCurrentTarget() {
        guard let registeredDestination else { return }
        if Self.owners[registeredDestination] == ObjectIdentifier(self) {
            Self.owners[registeredDestination] = nil
            registeredDragSession?.unregisterSidebarTarget(registeredDestination)
        }
        self.registeredDestination = nil
        registeredDragSession = nil
    }
}

#Preview {
    let container = TodoPreviewSupport.bootstrap()
    return SidebarView(
        selectedDestination: .constant(
            .month(
                year: Calendar.current.component(.year, from: Date()),
                month: Calendar.current.component(.month, from: Date())
            )
        )
    )
    .modelContainer(container)
}
