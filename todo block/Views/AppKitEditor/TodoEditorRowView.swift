//
//  TodoEditorRowView.swift
//  todo block
//

import AppKit

@MainActor
final class TodoEditorRowView: NSView {
    private let stackView = NSStackView()
    private let indentSpacer = NSView()
    private let handleView = TodoEditorDragHandleView()
    private let completionButton = NSButton()
    private let completionTrailingSpacer = NSView()
    private let titleTextView = TodoEditorTextView()
    private var editorEntry: TodoEditorEntry
    private var itemId: UUID?
    private var indentConstraint: NSLayoutConstraint?
    private var isApplyingSnapshot = false
    private var isComposingText = false
    private var latestSnapshot: TodoEditorItemSnapshot?
    private var didStartDragSelection = false
    private var dragSelectionToken: TodoEditorContinuousInteractionToken?
    private var itemDragToken: TodoEditorContinuousInteractionToken?
    private var textSelectionAnchor: Int?
    private var prefersRowFirstResponder = false
    private var lastStyledCompleted: Bool?
    private var lastUrgent = false
    private var lastAccess: TodoEditorAccess?
    private static let unchecked = NSImage(systemSymbolName: "square", accessibilityDescription: "未完成")?
        .withSymbolConfiguration(.init(textStyle: .title2))
    private static let checked = NSImage(systemSymbolName: "checkmark.square.fill", accessibilityDescription: "已完成")?
        .withSymbolConfiguration(.init(textStyle: .title2))
    private var focusUpdateVersion = 0
    private var isHovering = false

    var onDragBegan: ((UUID, NSPoint) -> TodoEditorContinuousInteractionToken?)?
    var onDragChanged: ((UUID, NSPoint, TodoEditorContinuousInteractionToken) -> Void)?
    var onDragEnded: ((UUID, NSPoint, TodoEditorContinuousInteractionToken) -> Void)?
    var onDragCancelled: ((TodoEditorContinuousInteractionToken) -> Bool)?
    var onSelectionDragBeganResult: ((UUID, NSPoint) -> TodoEditorContinuousInteractionToken?)?
    var onSelectionDragChanged: ((UUID, NSPoint, TodoEditorContinuousInteractionToken) -> Void)?
    var onSelectionDragEnded: ((NSPoint?, TodoEditorContinuousInteractionToken) -> Void)?
    var onSelectionDragCancelled: ((TodoEditorContinuousInteractionToken) -> Void)?

    init(snapshot: TodoEditorItemSnapshot, editorEntry: TodoEditorEntry, isUrgent: Bool = false) {
        self.editorEntry = editorEntry
        super.init(frame: .zero)
        configureViewHierarchy()
        apply(snapshot: snapshot, isUrgent: isUrgent)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    private func configureViewHierarchy() {
        translatesAutoresizingMaskIntoConstraints = false
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self
        ))
        // UI 测试支持：用固定 identifier 定位每行的标题文本框。
        titleTextView.setAccessibilityIdentifier("todo-title")

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.orientation = .horizontal
        stackView.alignment = .top
        stackView.distribution = .fill
        stackView.spacing = 0

        completionButton.isBordered = false
        completionButton.imagePosition = .imageOnly
        completionButton.target = self
        completionButton.action = #selector(toggleCompleted)

        let font = NSFont.preferredFont(forTextStyle: .title3)
        titleTextView.font = font
        // 字体回退和组词可能改变 TextKit 的行距。按同一首行高度安放文字和控件。
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = ceil(titleTextView.layoutManager?.defaultLineHeight(for: font) ?? 20)
        titleTextView.layoutManager?.usesFontLeading = false
        titleTextView.defaultParagraphStyle = paragraph
        titleTextView.typingAttributes[.paragraphStyle] = paragraph
        // 与文本框的最小高度一致，文字上移后留出字脚和组词下画线的位置。
        let controlHeight = paragraph.minimumLineHeight + 2
        titleTextView.textColor = TodoDesignTokens.ink
        titleTextView.drawsBackground = false
        titleTextView.isRichText = false
        titleTextView.importsGraphics = false
        titleTextView.isHorizontallyResizable = false
        titleTextView.isVerticallyResizable = false
        titleTextView.textContainerInset = .zero
        titleTextView.textContainer?.lineFragmentPadding = 0
        titleTextView.textContainer?.lineBreakMode = .byWordWrapping
        titleTextView.textContainer?.widthTracksTextView = true
        titleTextView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleTextView.allowsUndo = false
        titleTextView.shouldAcceptUserInput = { [weak self] in
            self?.editorEntry.claimCurrentList() ?? false
        }
        titleTextView.onTextDidChange = { [weak self] event in
            guard let self, let itemId, isApplyingSnapshot == false else { return }
            editorEntry.titleChanged(itemId, event)
        }
        titleTextView.onSelectionDidChange = { [weak self] selection in
            guard let self, let itemId, isApplyingSnapshot == false else { return }
            editorEntry.textSelectionChanged(itemId, selection)
        }
        titleTextView.onInputSessionEnded = { [weak self] in
            self?.editorEntry.inputSessionEnded()
        }
        titleTextView.onMouseFocus = { [weak self] shiftPressed, cursorPosition in
            guard let self, let itemId else { return }
            prefersRowFirstResponder = false
            editorEntry.captureDragSelectionBefore()
            editorEntry.selectItem(
                itemId,
                shiftPressed: shiftPressed,
                cursorPosition: cursorPosition
            )
        }
        titleTextView.onMouseInteractionEnded = { [weak self] didCrossItemSelection in
            guard let self, didCrossItemSelection == false else { return }
            editorEntry.discardPreparedDragSelection()
        }
        titleTextView.onEscapePressed = { [weak self] in
            self?.handleEscape() ?? false
        }
        titleTextView.shouldBeginCrossItemSelection = { [weak self] location in
            self?.hasExitedTextSelectionRegion(at: location) ?? false
        }
        titleTextView.onCrossItemSelectionBeganResult = { [weak self] location, cursorPosition in
            guard let self, let itemId else { return nil }
            prefersRowFirstResponder = true
            window?.makeFirstResponder(self)
            let token = onSelectionDragBeganResult?(itemId, location)
            dragSelectionToken = token
            return token
        }
        titleTextView.onCrossItemSelectionChanged = { [weak self] location, token in
            guard let self, let itemId else { return }
            onSelectionDragChanged?(itemId, location, token)
        }
        titleTextView.onCrossItemSelectionEnded = { [weak self] location, token in
            guard let self else { return }
            onSelectionDragEnded?(location, token)
            dragSelectionToken = nil
        }
        titleTextView.onCrossItemSelectionCancelled = { [weak self] token in
            guard let self else { return }
            prefersRowFirstResponder = false
            onSelectionDragCancelled?(token)
            dragSelectionToken = nil
        }
        titleTextView.onCompositionChange = { [weak self] composing in
            self?.isComposingText = composing
        }
        titleTextView.onCommand = { [weak self] command in
            guard let self, let itemId else { return false }
            switch command {
            case .return(let action):
                return editorEntry.enterPressed(itemId, action)
            case .deleteBackward(let textSelection):
                return editorEntry.deletePressed(itemId, textSelection: textSelection)
            case .tab:
                editorEntry.indent(itemId)
            case .backtab:
                editorEntry.outdent(itemId)
            case .moveUp(let position, let horizontalOffset):
                editorEntry.moveFocus(
                    itemId: itemId,
                    direction: .up,
                    cursorPosition: position,
                    horizontalOffset: horizontalOffset
                )
            case .moveDown(let position, let horizontalOffset):
                editorEntry.moveFocus(
                    itemId: itemId,
                    direction: .down,
                    cursorPosition: position,
                    horizontalOffset: horizontalOffset
                )
            case .moveItemUp:
                editorEntry.moveItemByKeyboard(itemId: itemId, direction: .up)
            case .moveItemDown:
                editorEntry.moveItemByKeyboard(itemId: itemId, direction: .down)
            case .toggleCompleted:
                editorEntry.toggleCompleted(itemId)
            }
            return true
        }

        handleView.onDragBegan = { [weak self] location in
            guard let self, let itemId else { return nil }
            prefersRowFirstResponder = true
            window?.makeFirstResponder(self)
            let token = onDragBegan?(itemId, location)
            itemDragToken = token
            return token
        }
        handleView.onDragChanged = { [weak self] location, token in
            guard let self, let itemId, itemDragToken == token else { return }
            onDragChanged?(itemId, location, token)
        }
        handleView.onDragEnded = { [weak self] location, token in
            guard let self, let itemId, itemDragToken == token else { return }
            onDragEnded?(itemId, location, token)
            self.itemDragToken = nil
        }

        addSubview(stackView)
        stackView.addArrangedSubview(indentSpacer)
        stackView.addArrangedSubview(handleView)
        stackView.addArrangedSubview(completionButton)
        stackView.addArrangedSubview(completionTrailingSpacer)
        stackView.addArrangedSubview(titleTextView)

        NSLayoutConstraint.activate([
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),

            handleView.widthAnchor.constraint(equalToConstant: 20),
            handleView.heightAnchor.constraint(equalToConstant: controlHeight),
            completionButton.widthAnchor.constraint(equalToConstant: 20),
            completionButton.heightAnchor.constraint(equalToConstant: controlHeight),
            completionTrailingSpacer.widthAnchor.constraint(equalToConstant: 6)
        ])
    }

    func bind(editorEntry: TodoEditorEntry) {
        self.editorEntry = editorEntry
    }

    func apply(snapshot: TodoEditorItemSnapshot, isUrgent: Bool = false) {
        focusUpdateVersion += 1
        let currentFocusUpdateVersion = focusUpdateVersion
        let previousSnapshot = latestSnapshot
        let didRecordedTextSelectionChange = previousSnapshot.map {
            $0.cursorPosition != snapshot.cursorPosition
                || $0.textSelectionLength != snapshot.textSelectionLength
                || $0.isFocused != snapshot.isFocused
        } ?? false
        latestSnapshot = snapshot
        itemId = snapshot.id

        if previousSnapshot?.indentLevel != snapshot.indentLevel {
            let width = CGFloat(snapshot.indentLevel) * TodoDesignTokens.indentWidth
            if let indentConstraint {
                indentConstraint.constant = width
            } else {
                indentConstraint = indentSpacer.widthAnchor.constraint(equalToConstant: width)
                indentConstraint?.isActive = true
            }
        }
        if previousSnapshot?.isCompleted != snapshot.isCompleted || lastUrgent != isUrgent {
            lastUrgent = isUrgent
            completionButton.image = snapshot.isCompleted ? Self.checked : Self.unchecked
            let tint = isUrgent ? TodoDesignTokens.urgent : TodoDesignTokens.accent
            completionButton.contentTintColor = snapshot.isCompleted ? tint : TodoDesignTokens.outline
        }
        if lastAccess != editorEntry.access {
            lastAccess = editorEntry.access
            let editable = editorEntry.access.isEditable
            completionButton.isEnabled = editable
            completionButton.toolTip = editable ? nil : "只读列表"
            handleView.isHidden = !editable
            titleTextView.isEditable = editable
            titleTextView.isSelectable = true
        }

        var didReplaceText = false
        if titleTextView.string != snapshot.title && isComposingText == false {
            isApplyingSnapshot = true
            titleTextView.string = snapshot.title
            titleTextView.synchronizeReportedText(snapshot.title)
            isApplyingSnapshot = false
            didReplaceText = true
        }
        if isComposingText == false,
           didReplaceText || lastStyledCompleted != snapshot.isCompleted {
            applyTextStyle(isCompleted: snapshot.isCompleted)
            lastStyledCompleted = snapshot.isCompleted
        }

        if previousSnapshot?.isSelected != snapshot.isSelected {
            needsDisplay = true
        }

        // 形成多选即退出文字编辑状态：焦点行持有行级焦点，不再调度文字焦点，
        // 复制/剪切/粘贴等命令随即作用于整条待办。
        // 条目级操作的承接态（focusesText == false，如多选删除后）同样行持焦。
        if snapshot.isFocused,
           prefersRowFirstResponder || editorEntry.hasMultipleSelection
               || snapshot.focusesText == false {
            if window?.firstResponder !== self {
                window?.makeFirstResponder(self)
            }
        } else if snapshot.isFocused {
            let textLength = (snapshot.title as NSString).length
            let location = min(max(0, snapshot.cursorPosition), textLength)
            let selectionLength = min(
                max(0, snapshot.textSelectionLength),
                textLength - location
            )
            let desiredRange = NSRange(location: location, length: selectionLength)
            if window?.firstResponder !== titleTextView
                || (didReplaceText || didRecordedTextSelectionChange)
                    && titleTextView.selectedRange() != desiredRange
            {
                let applyFocus = { [weak self] in
                    guard let self, itemId == snapshot.id, focusUpdateVersion == currentFocusUpdateVersion else { return }
                    titleTextView.focus(
                        cursorPosition: snapshot.cursorPosition, selectionLength: snapshot.textSelectionLength,
                        preferredHorizontalOffset: snapshot.preferredHorizontalOffset,
                        verticalMoveDirection: snapshot.verticalMoveDirection
                    )
                }
                if window?.firstResponder === titleTextView { applyFocus() }
                else { Task { @MainActor in applyFocus() } }
            }
        } else if snapshot.isFocused == false {
            prefersRowFirstResponder = false
        }
    }

    func resetDragHandleState() {
        handleView.resetInteractionState()
        itemDragToken = nil
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let item = latestSnapshot else { return }
        if item.isSelected || isHovering {
            let fill = item.isSelected ? TodoDesignTokens.selection : TodoDesignTokens.accent.withAlphaComponent(0.06)
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
    }

    @objc private func toggleCompleted() {
        guard let itemId else { return }
        editorEntry.toggleCompleted(itemId)
    }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let itemId {
            didStartDragSelection = false
            dragSelectionToken = nil
            let position = titleCharacterIndex(at: event.locationInWindow)
            textSelectionAnchor = position
            prefersRowFirstResponder = false
            editorEntry.captureDragSelectionBefore()
            editorEntry.selectItem(
                itemId,
                shiftPressed: event.modifierFlags.contains(.shift),
                cursorPosition: position
            )
            if editorEntry.hasMultipleSelection {
                // Shift 点击形成多选：退出文字编辑，焦点移交行。
                prefersRowFirstResponder = true
                window?.makeFirstResponder(self)
            } else {
                titleTextView.focus(
                    cursorPosition: position,
                    selectionLength: 0,
                    preferredHorizontalOffset: nil,
                    verticalMoveDirection: nil
                )
            }
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let itemId else {
            super.mouseDragged(with: event)
            return
        }

        if didStartDragSelection == false,
           hasExitedTextSelectionRegion(at: event.locationInWindow) {
            if let token = onSelectionDragBeganResult?(itemId, event.locationInWindow) {
                dragSelectionToken = token
                didStartDragSelection = true
            }
        }
        if didStartDragSelection, let dragSelectionToken {
            onSelectionDragChanged?(itemId, event.locationInWindow, dragSelectionToken)
        } else if let textSelectionAnchor {
            let position = titleCharacterIndex(at: event.locationInWindow)
            titleTextView.setSelectedRange(
                NSRange(
                    location: min(textSelectionAnchor, position),
                    length: abs(textSelectionAnchor - position)
                )
            )
        }
    }

    override func mouseUp(with event: NSEvent) {
        if didStartDragSelection, let dragSelectionToken {
            onSelectionDragEnded?(event.locationInWindow, dragSelectionToken)
        } else {
            editorEntry.discardPreparedDragSelection()
        }
        didStartDragSelection = false
        dragSelectionToken = nil
        itemDragToken = nil
        textSelectionAnchor = nil
        super.mouseUp(with: event)
    }

    override func keyDown(with event: NSEvent) {
        guard let itemId else {
            super.keyDown(with: event)
            return
        }

        guard editorEntry.access.isEditable else {
            super.keyDown(with: event)
            return
        }

        if event.keyCode == 53, handleEscape() {
            return
        }

        // Backspace：行持焦时（典型为多选状态）路由整条待办的删除，是否
        // 生效由命令层按选择状态裁决。只路由裸键：Cmd/Option 组合在文字
        // 编辑语义里是删到行首/删词，Forward Delete 不做条目级路由。
        if event.keyCode == 51,
           event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           editorEntry.deletePressed(itemId) {
            return
        }

        if event.modifierFlags.contains(.command), event.keyCode == 126 {
            editorEntry.moveItemByKeyboard(itemId: itemId, direction: .up)
            return
        }

        if event.modifierFlags.contains(.command), event.keyCode == 125 {
            editorEntry.moveItemByKeyboard(itemId: itemId, direction: .down)
            return
        }

        if event.isCommandReturnShortcut {
            editorEntry.toggleCompleted(itemId)
            return
        }

        if event.charactersIgnoringModifiers == " " {
            editorEntry.toggleCompleted(itemId)
            return
        }

        super.keyDown(with: event)
    }

    private func cancelSelectionDragIfNeeded() -> Bool {
        guard didStartDragSelection, let dragSelectionToken else { return false }
        didStartDragSelection = false
        self.dragSelectionToken = nil
        textSelectionAnchor = nil
        prefersRowFirstResponder = false
        onSelectionDragCancelled?(dragSelectionToken)
        return true
    }

    private func handleEscape() -> Bool {
        if let itemDragToken, onDragCancelled?(itemDragToken) == true {
            self.itemDragToken = nil
            return true
        }
        if cancelSelectionDragIfNeeded() {
            return true
        }
        return editorEntry.escapePressed()
    }

    private func applyTextStyle(isCompleted: Bool) {
        let range = NSRange(location: 0, length: (titleTextView.string as NSString).length)
        let wasFirstResponder = window?.firstResponder === titleTextView
        let selectedRange = titleTextView.selectedRange()
        titleTextView.textStorage?.beginEditing()
        titleTextView.textStorage?.setAttributes(
            [
                .font: NSFont.preferredFont(forTextStyle: .title3),
                .paragraphStyle: titleTextView.defaultParagraphStyle ?? .default,
                .foregroundColor: isCompleted ? TodoDesignTokens.muted : TodoDesignTokens.ink,
                .strikethroughStyle: isCompleted ? NSUnderlineStyle.single.rawValue : 0
            ],
            range: range
        )
        titleTextView.textStorage?.endEditing()
        if wasFirstResponder {
            let length = (titleTextView.string as NSString).length
            titleTextView.setSelectedRange(
                NSRange(location: min(selectedRange.location, length), length: 0)
            )
        }
        titleTextView.insertionPointColor = TodoDesignTokens.accent
    }

    private func hasExitedTextSelectionRegion(at windowLocation: NSPoint) -> Bool {
        let rowFrame = convert(bounds, to: nil)
        let titleFrame = visibleTitleFrameInWindow()
        let font = titleTextView.font ?? .preferredFont(forTextStyle: .body)
        let protection = ("字" as NSString).size(withAttributes: [.font: font]).width * 3
        return TodoEditorCrossItemDragBoundary.hasExitedTextSelectionRegion(
            at: windowLocation,
            rowFrame: rowFrame,
            titleFrame: titleFrame,
            horizontalProtection: protection
        )
    }

    private func visibleTitleFrameInWindow() -> NSRect {
        guard let layoutManager = titleTextView.layoutManager,
              let textContainer = titleTextView.textContainer
        else {
            return titleTextView.convert(titleTextView.bounds, to: nil)
        }

        layoutManager.ensureLayout(for: textContainer)
        let characterRange = NSRange(
            location: 0,
            length: (titleTextView.string as NSString).length
        )
        let glyphRange = layoutManager.glyphRange(
            forCharacterRange: characterRange,
            actualCharacterRange: nil
        )
        let usedRect = glyphRange.length > 0
            ? layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            : .zero
        let containerOrigin = titleTextView.textContainerOrigin
        let titleFrame = NSRect(
            x: containerOrigin.x + usedRect.minX,
            y: containerOrigin.y + usedRect.minY,
            width: max(1, usedRect.width),
            height: max(1, usedRect.height)
        )
        return titleTextView.convert(titleFrame, to: nil)
    }

    private func titleCharacterIndex(at windowLocation: NSPoint) -> Int {
        let point = titleTextView.convert(windowLocation, from: nil)
        let textLength = (titleTextView.string as NSString).length
        return min(max(0, titleTextView.characterIndexForInsertion(at: point)), textLength)
    }
}
