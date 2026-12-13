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

    private var currentMonth: SidebarDestination {
        let now = Date.now
        return .month(
            year: Calendar.current.component(.year, from: now),
            month: Calendar.current.component(.month, from: now)
        )
    }

    private var groupedMonths: [(year: Int, months: [Int])] {
        var yearMonths: [Int: Set<Int>] = [:]

        for section in allSections {
            yearMonths[section.year, default: []].insert(section.month)
        }

        let currentYear = Calendar.current.component(.year, from: Date())
        let currentMonth = Calendar.current.component(.month, from: Date())
        yearMonths[currentYear, default: []].insert(currentMonth)

        return yearMonths.keys.sorted(by: >).map { year in
            (year: year, months: yearMonths[year, default: []].sorted(by: >))
        }
    }

    init(selectedDestination: Binding<SidebarDestination>) {
        self._selectedDestination = selectedDestination
    }

    private func select(_ destination: SidebarDestination) {
        selectedDestination = destination
        isChoosingMonth = false
    }

    var body: some View {
        let groups = groupedMonths
        let months = groups.flatMap { group in
            group.months.map { SidebarDestination.month(year: group.year, month: $0) }
        }
        let store = TodoStore.shared
        let calendarMonth = selectedDestination == .longTerm ? currentMonth : selectedDestination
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
                    select(currentMonth)
                } label: {
                    SidebarRow(
                        symbol: "sun.max",
                        title: "今天",
                        isSelected: selectedDestination == currentMonth,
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
                    months: months,
                    isExpanded: showsMonths,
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
                        SidebarMonthList(
                            groups: groups, lastMonth: months.last,
                            selectedDestination: selectedDestination, dragSession: dragSession,
                            select: select
                        )
                        .padding(.top, 16)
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

private struct SidebarMonthList: View {
    let groups: [(year: Int, months: [Int])]
    let lastMonth: SidebarDestination?
    let selectedDestination: SidebarDestination
    let dragSession: TodoEditorDragSession
    let select: (SidebarDestination) -> Void

    var body: some View {
        List(selection: Binding<SidebarDestination?>(
            get: { nil },
            set: { if let value = $0 { select(value) } }
        )) {
            ForEach(groups, id: \.year) { group in
                Section {
                    ForEach(group.months, id: \.self) { month in
                        let destination = SidebarDestination.month(year: group.year, month: month)
                        SidebarDropTargetRow(destination: destination, dragSession: dragSession) {
                            SidebarRow(
                                symbol: "calendar",
                                title: "\(month) 月",
                                isSelected: selectedDestination == destination
                            )
                        }
                        .tag(destination)
                        .anchorPreference(key: SidebarContentEnd<SidebarRow>.self, value: .bounds) {
                            destination == lastMonth ? $0 : nil
                        }
                    }
                } header: {
                    Text(verbatim: "\(group.year) 年")
                        .font(.caption)
                        .foregroundStyle(TodoDesignTokens.secondaryText)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .backgroundPreferenceValue(SidebarContentEnd<SidebarRow>.self) { lastRow in
            GeometryReader { geometry in
                if let lastRow {
                    let top = geometry[lastRow].maxY
                    SidebarWaterlight()
                        .frame(height: max(0, geometry.size.height - top))
                        .offset(y: top)
                }
            }
            .allowsHitTesting(false)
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

        let frameInWindow = convert(visibleRect, to: nil)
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
