//
//  TodoEditorViewController.swift
//  todo block
//

import AppKit

@MainActor
final class TodoEditorViewController: NSViewController {
    private let scrollView = NSScrollView()
    private let clipView = TodoEditorClipView()
    private let documentView = TodoEditorDocumentView()
    private let groups = EditorStack<TodoEditorSectionView>()
    private var stackView: NSStackView { groups.stack }
    private let emptyLabel = NSTextField(labelWithString: "")
    private let dropIndicatorView = TodoEditorDropIndicatorView()

    private var renderedSections: [TodoEditorSectionSnapshot] = []
    private var renderedDay: Date?
    private var renderedEmptyTitle: String = ""
    private var editorEntry: TodoEditorEntry = .readOnly
    private var renderedEditorAccess: TodoEditorAccess = .readOnly
    private var sectionViewsById: [UUID: TodoEditorSectionView] { groups.views }
    private var activeDrop: TodoEditorDropRequest?
    private var dropLayout: (destination: TodoDropDestination, layout: TodoGroupDropLayout)?
    private var lastRevealRequestId: UUID?
    private typealias Token = TodoEditorContinuousInteractionToken
    private let continuousInteraction = TodoEditorContinuousInteraction()
    private var dragEntry: TodoEditorEntry?
    private var autoscrollTask: Task<Void, Never>?
    private var windowObserverTokens: [NSObjectProtocol] = []
    private let dragSession = TodoEditorDragSession.shared
    private var dragSessionObserverId: TodoEditorDragSession.ObserverID?

    override func loadView() {
        view = NSView()
        configureViewHierarchy()
        configureEmptyLabel()
        installWindowObservers()
        registerDragSessionObserver()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        registerDragSessionObserver()
    }

    private func registerDragSessionObserver() {
        guard dragSessionObserverId == nil else { return }
        dragSessionObserverId = dragSession.addObserver(
            onSidebarTargetInvalidated: { [weak self] destination in
                self?.handleSidebarTargetInvalidated(destination)
            },
            onExternalAction: { [weak self] in
                self?.finishInteraction()
            }
        )
    }

    override func viewWillDisappear() {
        finishInteraction(cancelSelection: true)
        if let observerId = dragSessionObserverId {
            dragSession.removeObserver(observerId)
            dragSessionObserverId = nil
        }
        super.viewWillDisappear()
    }

    isolated deinit {
        autoscrollTask?.cancel()
        if let dragSessionObserverId { dragSession.removeObserver(dragSessionObserverId) }
        for token in windowObserverTokens {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func update(
        sections: [TodoEditorSectionSnapshot],
        emptyTitle: String,
        editorEntry: TodoEditorEntry,
        revealRequest: TodoHistoryRevealRequest? = nil,
        referenceDay: Date = .now
    ) {
        loadViewIfNeeded()
        let coordinatedEditorEntry = editorEntry.withBeforeExplicitAction { [weak self] in
            self?.finishInteraction()
        }
        let accessChanged = editorEntry.access != renderedEditorAccess
        let contentChanged = sections != renderedSections
            || emptyTitle != renderedEmptyTitle
            || accessChanged
        let day = Calendar.current.startOfDay(for: referenceDay)

        if accessChanged {
            finishInteraction()
        }
        if contentChanged {
            dropLayout = nil
            renderedSections = sections
            renderedEmptyTitle = emptyTitle
            renderedEditorAccess = editorEntry.access
            cleanupInteractionIfTargetDisappeared()
        }

        bindEditorEntry(coordinatedEditorEntry)

        if contentChanged {
            rebuildContent(sections: sections, emptyTitle: emptyTitle, referenceDay: day)
        } else if day != renderedDay {
            // 跨日不会改变待办快照。只刷新日期标题，保留行内组词、选区和拖动现场。
            for section in sectionViewsById.values {
                section.refreshDateHeading(referenceDay: day)
            }
        }
        renderedDay = day

        if let revealRequest,
           revealRequest.id != lastRevealRequestId,
           let itemId = revealRequest.itemId {
            lastRevealRequestId = revealRequest.id
            scrollItemToVisible(itemId)
        }

    }

    private func bindEditorEntry(_ editorEntry: TodoEditorEntry) {
        self.editorEntry = editorEntry
        for sectionView in sectionViewsById.values {
            sectionView.bind(editorEntry: editorEntry)
        }
    }

    private func configureViewHierarchy() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.contentView = clipView
        clipView.drawsBackground = false

        clipView.onBackgroundClick = { [weak self] in
            self?.handleBackgroundClick()
        }

        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.onBackgroundClick = { [weak self] in
            self?.handleBackgroundClick()
        }

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.distribution = .fill
        stackView.spacing = 24

        view.addSubview(scrollView)
        documentView.addSubview(stackView)
        documentView.addSubview(dropIndicatorView)
        scrollView.documentView = documentView

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            stackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 16),
            stackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -16),
            stackView.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 16),
            stackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -16)
        ])
    }

    private func configureEmptyLabel() {
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.textColor = TodoDesignTokens.muted
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byWordWrapping
        emptyLabel.maximumNumberOfLines = 0
    }

    private func rebuildContent(sections: [TodoEditorSectionSnapshot], emptyTitle: String, referenceDay: Date) {
        if sections.isEmpty {
            emptyLabel.stringValue = emptyTitle
            if emptyLabel.superview == nil {
                emptyLabel.translatesAutoresizingMaskIntoConstraints = false
                stackView.addArrangedSubview(emptyLabel)
                emptyLabel.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
            }
        } else if emptyLabel.superview != nil {
            stackView.removeArrangedSubview(emptyLabel)
            emptyLabel.removeFromSuperview()
        }
        groups.update(sections) { previous, section, offset in
            previous?.apply(snapshot: section, referenceDay: referenceDay)
            let view = previous ?? TodoEditorSectionView(
                snapshot: section, editorEntry: editorEntry, referenceDay: referenceDay
            ) { [weak self] in self?.configureCallbacks(for: $0) }
            view.showsSeparator = offset < sections.count - 1
            return view
        }
    }

    private func scrollItemToVisible(_ itemId: UUID) {
        view.layoutSubtreeIfNeeded()
        for sectionView in sectionViewsById.values
        where sectionView.scrollItemToVisible(itemId) {
            return
        }
    }

    private func handleDragBegan(itemId: UUID, windowLocation: NSPoint) -> Token? {
        let entry = editorEntry
        guard !continuousInteraction.isActive, entry.prepareItemDrag(itemId),
              let token = continuousInteraction.beginItemDrag(itemId: itemId, location: windowLocation)
        else { return nil }
        dragSession.begin(itemId: itemId, screenLocation: screenLocation(from: windowLocation))
        startAutoscroll(token, entry: entry)
        handleDragChanged(itemId: itemId, windowLocation: windowLocation, token: token)
        return token
    }

    @discardableResult
    private func handleDragChanged(itemId: UUID, windowLocation: NSPoint, token: Token) -> TodoListActionRejection? {
        guard continuousInteraction.accepts(token: token, itemId: itemId, kind: .itemDrag) else { return nil }
        dragSession.update(screenLocation: screenLocation(from: windowLocation))
        let sidebar = dragSession.hoveredSidebarDestination
        continuousInteraction.update(token: token, itemId: itemId, location: windowLocation, sidebarDestination: sidebar)
        if sidebar == nil { continuousInteraction.clearSidebarTarget(token: token, itemId: itemId) }
        return updateDrop(windowLocation: windowLocation, token: token)
    }

    private func handleDragEnded(itemId: UUID, windowLocation: NSPoint, token: Token) {
        guard continuousInteraction.accepts(token: token, itemId: itemId, kind: .itemDrag),
              let interactionEditorEntry = dragEntry else { return }
        if let target = continuousInteraction.activeState?.targetSidebarDestination, !dragSession.isSidebarTargetRegistered(target) {
            finishInteraction(token)
            return
        }
        let rejection = handleDragChanged(itemId: itemId, windowLocation: windowLocation, token: token)
        guard continuousInteraction.accepts(token: token) else { return }

        // 侧栏目标优先于编辑区落点；编辑区外松开时回退到过程里保存的
        // 最后有效落点。提交前先使 token 失效，避免同步刷新产生迟到回调。
        let sidebarDestination = dragSession.hoveredSidebarDestination
        let resolvedDrop = activeDrop ?? continuousInteraction.activeState?.lastValidDrop
        let targetSection = resolvedDrop.flatMap { drop in
            renderedSections.first { $0.destination.normalized == drop.destination.normalized }
        }
        finishInteraction(token)

        if let sidebarDestination {
            interactionEditorEntry.moveDraggedItemToSidebar(itemId, sidebarDestination)
        } else if let rejection {
            interactionEditorEntry.reportDropRejection(rejection)
        } else if let targetSection, let resolvedDrop {
            interactionEditorEntry.moveDraggedItem(
                itemId,
                resolvedDrop.destination,
                targetSection.sourceIndex(forVisibleIndex: resolvedDrop.index),
                resolvedDrop.requestedIndentLevel
            )
        }
    }

    private func handleSelectionDragBegan(itemId: UUID, windowLocation: NSPoint) -> Token? {
        let entry = editorEntry
        guard let sectionId = sectionSnapshot(containing: itemId)?.id,
              let token = continuousInteraction.beginCrossItemSelection(
                  itemId: itemId, sectionId: sectionId, location: windowLocation
              ) else { return nil }
        guard entry.beginDragSelection(itemId, nil) else {
            entry.discardPreparedDragSelection()
            continuousInteraction.cancel(token: token)
            return nil
        }
        startAutoscroll(token, entry: entry)
        handleSelectionDragChanged(itemId: itemId, windowLocation: windowLocation, token: token)
        return token
    }

    private func handleSelectionDragChanged(
        itemId: UUID, windowLocation: NSPoint, token: Token, scroll: Bool = true
    ) {
        guard continuousInteraction.accepts(token: token, itemId: itemId, kind: .crossItemSelection),
              let sectionId = continuousInteraction.activeState?.sectionId else { return }
        let point = documentView.convert(windowLocation, from: nil)
        let target = sectionViewsById[sectionId]?.nearestItemId(at: point, documentView: documentView)
        continuousInteraction.update(token: token, itemId: itemId, location: windowLocation, targetItemId: target)
        guard let target else {
            cleanupInteractionIfTargetDisappeared()
            return
        }
        dragEntry?.updateDragSelection(target)
        if scroll, continuousInteraction.accepts(token: token) {
            autoscroll(at: windowLocation, sectionId: sectionId)
        }
    }

    private func handleSelectionDragEnded(at location: NSPoint?, token: Token) {
        guard let state = continuousInteraction.activeState,
              state.token == token, state.kind == .crossItemSelection else { return }
        if let location {
            handleSelectionDragChanged(itemId: state.itemId, windowLocation: location, token: token)
        }
        finishInteraction(token)
    }

    // 入口在开始时固定。滚动和松手不能把一次手势交给刷新后的新列表。
    private func startAutoscroll(_ token: Token, entry: TodoEditorEntry) {
        dragEntry = entry
        autoscrollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard let self, let state = continuousInteraction.activeState, state.token == token else { return }
                let point = state.kind == .itemDrag ? state.lastLocation : state.lastValidLocation
                guard let point, autoscroll(at: point, sectionId: state.sectionId) else { continue }
                switch state.kind {
                case .itemDrag:
                    handleDragChanged(itemId: state.itemId, windowLocation: point, token: token)
                case .crossItemSelection:
                    handleSelectionDragChanged(itemId: state.itemId, windowLocation: point, token: token, scroll: false)
                }
            }
        }
    }

    @discardableResult
    private func autoscroll(at point: NSPoint, sectionId: UUID?) -> Bool {
        let bounds = clipView.bounds
        let y = clipView.convert(point, from: nil).y
        let delta: CGFloat
        if y < bounds.minY + 24 { delta = -8 }
        else if y > bounds.maxY - 24 { delta = 8 }
        else { return false }

        var lower: CGFloat = 0
        var upper = max(0, documentView.bounds.height - bounds.height)
        if let sectionId, let section = sectionViewsById[sectionId] {
            let frame = section.convert(section.bounds, to: documentView)
            lower = min(max(0, frame.minY), upper)
            upper = min(upper, max(lower, frame.maxY - bounds.height))
        }
        let next = min(upper, max(lower, bounds.origin.y + delta))
        guard next != bounds.origin.y else { return false }
        clipView.scroll(to: NSPoint(x: bounds.origin.x, y: next))
        scrollView.reflectScrolledClipView(clipView)
        return true
    }

    private func finishInteraction(_ token: Token? = nil, cancelSelection: Bool = false) {
        guard let state = continuousInteraction.activeState,
              continuousInteraction.end(token: token ?? state.token) else { return }
        let entry = dragEntry
        dragEntry = nil
        autoscrollTask?.cancel()
        autoscrollTask = nil
        switch state.kind {
        case .itemDrag:
            dropLayout = nil
            activeDrop = nil
            dropIndicatorView.hide()
            dragSession.end()
            resetDragHandleStates()
        case .crossItemSelection:
            if cancelSelection { entry?.cancelDragSelection() }
            else { entry?.endDragSelection() }
        }
    }

    private func handleBackgroundClick() {
        view.window?.makeFirstResponder(nil)
        editorEntry.clearSelection()
    }

    private func handleSidebarTargetInvalidated(_ destination: SidebarDestination) {
        if continuousInteraction.activeState?.targetSidebarDestination == destination { finishInteraction() }
    }

    private func installWindowObservers() {
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.didResignMainNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let window = notification.object as? NSWindow else { return }
                MainActor.assumeIsolated {
                    guard let self, window === self.view.window else { return }
                    self.finishInteraction()
                }
            }
            windowObserverTokens.append(token)
        }
    }

    private func cleanupInteractionIfTargetDisappeared() {
        guard let state = continuousInteraction.activeState else { return }
        guard let source = sectionSnapshot(containing: state.itemId),
              state.sectionId == nil || source.id == state.sectionId else {
            finishInteraction(state.token, cancelSelection: true)
            return
        }
        if let id = state.targetItemId, sectionSnapshot(containing: id) == nil,
           state.kind != .itemDrag || !renderedSections.contains(where: { $0.id == id }) {
            finishInteraction(state.token, cancelSelection: true)
        } else if let drop = state.lastValidDrop,
                  !renderedSections.contains(where: { $0.destination.normalized == drop.destination.normalized }) {
            finishInteraction(state.token)
        } else if let target = state.targetSidebarDestination, !dragSession.isSidebarTargetRegistered(target) {
            finishInteraction(state.token)
        }
    }

    private func updateDrop(
        windowLocation: NSPoint,
        token: TodoEditorContinuousInteractionToken
    ) -> TodoListActionRejection? {
        let point = documentView.convert(windowLocation, from: nil)
        guard let section = sectionSnapshot(at: point),
              let sectionView = sectionViewsById[section.id]
        else {
            activeDrop = nil
            dropIndicatorView.hide()
            return nil
        }

        // 同一目标列表内移动鼠标时复用纯值布局，松手时操作模块基于最新数据重新核对。
        if dropLayout?.destination != section.destination,
           let itemId = continuousInteraction.activeState?.itemId {
            dropLayout = dragEntry?.dropLayout(itemId, destination: section.destination).map {
                (section.destination, $0)
            }
        }
        let frames = sectionView.itemFrames(in: documentView)
        let resolved = resolveDrop(
            in: section,
            point: point,
            itemFrames: frames,
            sectionView: sectionView
        )
        activeDrop = resolved
        var indicatorIndent = resolved.requestedIndentLevel
        if let layout = dropLayout?.layout {
            let decision = layout.decision(
                before: section.sourceIndex(forVisibleIndex: resolved.index),
                indentLevel: resolved.requestedIndentLevel
            )
            guard case .place(let position) = decision, let root = position.indentLevels.first else {
                // 离开编辑区可以回退；明确经过不可放置的行则撤回旧落点。
                activeDrop = nil
                if continuousInteraction.activeState?.targetSidebarDestination == nil {
                    continuousInteraction.invalidateTarget(token: token)
                }
                dropIndicatorView.hide()
                if case .blockedByHiddenChild = decision { return .hiddenChildBlocksDrop }
                return nil
            }
            indicatorIndent = root
        }

        if let itemId = continuousInteraction.activeState?.itemId,
           continuousInteraction.accepts(
               token: token,
               itemId: itemId,
               kind: .itemDrag
           ) {
            _ = continuousInteraction.update(
                token: token,
                itemId: itemId,
                location: windowLocation,
                targetItemId: dropTargetItemId(for: resolved, section: section),
                validDrop: resolved
            )
        }

        if let indicatorY = indicatorY(for: resolved, section: section, itemFrames: frames, sectionView: sectionView) {
            dropIndicatorView.show(
                x: sectionView.indicatorLeadingX(in: documentView),
                y: indicatorY,
                indentLevel: indicatorIndent,
                width: documentView.bounds.width
            )
        } else {
            dropIndicatorView.hide()
        }
        return nil
    }

    private func dropTargetItemId(
        for drop: TodoEditorDropRequest,
        section: TodoEditorSectionSnapshot
    ) -> UUID? {
        guard section.items.isEmpty == false else { return section.id }
        if section.items.indices.contains(drop.index) {
            return section.items[drop.index].id
        }
        return section.items.last?.id ?? section.id
    }

    private func sectionSnapshot(at point: CGPoint) -> TodoEditorSectionSnapshot? {
        for section in renderedSections {
            guard let sectionView = sectionViewsById[section.id] else { continue }
            if sectionView.contains(pointInDocument: point, documentView: documentView) {
                return section
            }
        }
        return nil
    }

    private func sectionSnapshot(containing itemId: UUID) -> TodoEditorSectionSnapshot? {
        renderedSections.first { section in
            section.items.contains { $0.id == itemId }
        }
    }

    private func resolveDrop(
        in section: TodoEditorSectionSnapshot,
        point: CGPoint,
        itemFrames: [UUID: CGRect],
        sectionView: TodoEditorSectionView
    ) -> TodoEditorDropRequest {
        guard section.items.isEmpty == false else {
            return TodoEditorDropRequest(destination: section.destination, index: 0, requestedIndentLevel: 0)
        }

        var index = section.items.count
        for (offset, item) in section.items.enumerated() {
            guard let frame = itemFrames[item.id] else { continue }
            let threshold = offset == 0 ? min(frame.maxY, frame.midY + 8) : frame.midY
            if point.y < threshold {
                index = offset
                break
            }
        }

        return TodoEditorDropResolver.resolvedDrop(
            destination: section.destination,
            index: index,
            x: point.x,
            baseX: sectionView.contentLeadingX(in: documentView) + 20
        )
    }

    private func indicatorY(
        for drop: TodoEditorDropRequest,
        section: TodoEditorSectionSnapshot,
        itemFrames: [UUID: CGRect],
        sectionView: TodoEditorSectionView
    ) -> CGFloat? {
        if section.items.isEmpty {
            return sectionView.convert(sectionView.bounds, to: documentView).maxY - 20
        }

        if drop.index <= 0, let first = section.items.first, let frame = itemFrames[first.id] {
            return frame.minY
        }

        if drop.index >= section.items.count,
           let last = section.items.last,
           let frame = itemFrames[last.id] {
            return frame.maxY
        }

        let item = section.items[drop.index]
        return itemFrames[item.id]?.minY
    }

    private func screenLocation(from windowLocation: NSPoint) -> CGPoint {
        view.window?.convertPoint(toScreen: windowLocation) ?? windowLocation
    }

    private func resetDragHandleStates() {
        for sectionView in sectionViewsById.values {
            sectionView.resetDragHandleStates()
        }
    }

    private func configureCallbacks(for rowView: TodoEditorRowView) {
        rowView.onDragBegan = { [weak self] itemId, location in
            self?.handleDragBegan(itemId: itemId, windowLocation: location)
        }
        rowView.onDragChanged = { [weak self] itemId, location, token in
            self?.handleDragChanged(
                itemId: itemId,
                windowLocation: location,
                token: token
            )
        }
        rowView.onDragEnded = { [weak self] itemId, location, token in
            self?.handleDragEnded(
                itemId: itemId,
                windowLocation: location,
                token: token
            )
        }
        rowView.onDragCancelled = { [weak self] token in
            guard let self else { return false }
            guard continuousInteraction.accepts(token: token, kind: .itemDrag) else { return false }
            finishInteraction(token)
            return true
        }
        rowView.onSelectionDragBeganResult = { [weak self] itemId, location in
            self?.handleSelectionDragBegan(itemId: itemId, windowLocation: location)
        }
        rowView.onSelectionDragChanged = { [weak self] itemId, location, token in
            self?.handleSelectionDragChanged(
                itemId: itemId,
                windowLocation: location,
                token: token
            )
        }
        rowView.onSelectionDragEnded = { [weak self] location, token in
            self?.handleSelectionDragEnded(at: location, token: token)
        }
        rowView.onSelectionDragCancelled = { [weak self] token in
            guard self?.continuousInteraction.accepts(token: token, kind: .crossItemSelection) == true else { return }
            self?.finishInteraction(token, cancelSelection: true)
        }
    }

}

enum TodoEditorDropResolver {
    static func resolvedDrop(
        destination: TodoDropDestination,
        index: Int,
        x: CGFloat,
        baseX: CGFloat
    ) -> TodoEditorDropRequest {
        // 这里只换算手柄横坐标。能放到哪一层取决于全部选中组和移除它们后的目标列表。
        TodoEditorDropRequest(
            destination: destination,
            index: index,
            requestedIndentLevel: Int(max(0, x - baseX) / TodoDesignTokens.indentWidth)
        )
    }
}

private final class TodoEditorDocumentView: NSView {
    var onBackgroundClick: (() -> Void)?

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onBackgroundClick?()
    }
}

private final class TodoEditorClipView: NSClipView {
    var onBackgroundClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onBackgroundClick?()
    }
}
