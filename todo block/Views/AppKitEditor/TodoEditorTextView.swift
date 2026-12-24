import AppKit

@MainActor final class TodoEditorTextView: NSTextView {
    var shouldAcceptUserInput: (() -> Bool)?
    var onTextDidChange: ((TodoTextEditEvent) -> Void)?
    var onSelectionDidChange: ((TodoTextSelection) -> Void)?
    var onMouseFocus: ((Bool, Int?) -> Void)?
    var onCommand: ((TodoEditorTextCommand) -> Bool)?
    var onCompositionChange: ((Bool) -> Void)?
    var onInputSessionEnded: (() -> Void)?
    var shouldBeginCrossItemSelection: ((NSPoint) -> Bool)?
    /// 连续交互入口。返回 nil 表示编辑器已有另一个连续交互。
    var onCrossItemSelectionBeganResult: ((NSPoint, Int) -> TodoEditorContinuousInteractionToken?)?
    var onCrossItemSelectionChanged: ((NSPoint, TodoEditorContinuousInteractionToken) -> Void)?
    var onCrossItemSelectionEnded: ((NSPoint?, TodoEditorContinuousInteractionToken) -> Void)?
    var onCrossItemSelectionCancelled: ((TodoEditorContinuousInteractionToken) -> Void)?
    var onMouseInteractionEnded: ((Bool) -> Void)?
    var onEscapePressed: (() -> Bool)?
    private var isApplyingHandledCommandText = false
    private var isFinalizingPendingInput = false
    private var lastReportedText = ""
    private var pendingBeforeSelection: TodoTextSelection?
    private var pendingEditKind: TodoTextEditKind?
    private var pendingInputSession: TodoTextInputSession?
    private var activeDictationSession: TodoTextInputSession?
    private var dictationEndTask: Task<Void, Never>?

    var isComposingText: Bool { hasMarkedText() }

    var hasUncommittedTextInput: Bool { isComposingText || string != lastReportedText }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        (superview as? TodoEditorRowView)?.invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        guard let layoutManager, let textContainer else { return NSSize(width: NSView.noIntrinsicMetric, height: 22) }

        layoutManager.ensureLayout(for: textContainer)
        let contentHeight = layoutManager.usedRect(for: textContainer).height
        return NSSize(width: NSView.noIntrinsicMetric, height: max(22, ceil(contentHeight + textContainerInset.height * 2)))
    }

    override func didChangeText() {
        super.didChangeText()
        invalidateIntrinsicContentSize()
        let composing = isComposingText
        onCompositionChange?(composing)
        if composing == false && isApplyingHandledCommandText == false { reportCommittedTextIfNeeded() }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        guard pendingBeforeSelection == nil, isComposingText == false, isApplyingHandledCommandText == false else { return }
        onSelectionDidChange?(TodoTextSelection(selectedRange()))
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard isApplyingHandledCommandText || isFinalizingPendingInput || shouldAcceptUserInput?() != false else { return false }
        if isApplyingHandledCommandText == false, pendingBeforeSelection == nil {
            pendingBeforeSelection = TodoTextSelection(selectedRange())
            let replacementLength = ((replacementString ?? "") as NSString).length
            if affectedCharRange.length == 0, replacementLength > 0 {
                pendingEditKind = .insertion
            } else if affectedCharRange.length > 0, replacementLength == 0 {
                pendingEditKind = .deletion
            } else {
                pendingEditKind = .replacement
            }
        }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged { invalidateIntrinsicContentSize() }
    }

    override func mouseDown(with event: NSEvent) {
        endCurrentInputSession()
        guard let window else {
            super.mouseDown(with: event)
            return
        }

        let anchor = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        onMouseFocus?(event.modifierFlags.contains(.shift), anchor)

        if event.clickCount > 1 {
            super.mouseDown(with: event)
            onMouseInteractionEnded?(false)
            return
        }

        setSelectedRange(NSRange(location: anchor, length: 0))
        var isCrossItemSelecting = false
        var crossItemSelectionToken: TodoEditorContinuousInteractionToken?
        var windowDidResign = false
        let notificationCenter = NotificationCenter.default
        let windowObserverTokens = [
            notificationCenter.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { windowDidResign = true }
            },
            notificationCenter.addObserver(forName: NSWindow.didResignMainNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { windowDidResign = true }
            }
        ]
        defer { for token in windowObserverTokens { notificationCenter.removeObserver(token) } }

        while windowDidResign == false {
            guard
                let nextEvent = window.nextEvent(
                    matching: [.leftMouseDragged, .leftMouseUp, .keyDown], until: Date.now.addingTimeInterval(0.05),
                    inMode: .default, dequeue: true)
            else { continue }
            switch nextEvent.type {
            case .leftMouseDragged:
                if isCrossItemSelecting == false, shouldBeginCrossItemSelection?(nextEvent.locationInWindow) == true {
                    setSelectedRange(NSRange(location: anchor, length: 0))
                    crossItemSelectionToken = onCrossItemSelectionBeganResult?(nextEvent.locationInWindow, anchor)
                    isCrossItemSelecting = crossItemSelectionToken != nil
                }
                if isCrossItemSelecting, let crossItemSelectionToken {
                    onCrossItemSelectionChanged?(nextEvent.locationInWindow, crossItemSelectionToken)
                } else {
                    let position = characterIndexForInsertion(at: convert(nextEvent.locationInWindow, from: nil))
                    setSelectedRange(NSRange(location: min(anchor, position), length: abs(anchor - position)))
                }
            case .leftMouseUp:
                if isCrossItemSelecting, let crossItemSelectionToken {
                    onCrossItemSelectionEnded?(nextEvent.locationInWindow, crossItemSelectionToken)
                }
                onMouseInteractionEnded?(isCrossItemSelecting)
                return
            case .keyDown where isCrossItemSelecting && nextEvent.keyCode == 53:
                if let crossItemSelectionToken { onCrossItemSelectionCancelled?(crossItemSelectionToken) }
                return
            default: break
            }
        }

        if windowDidResign {
            if isCrossItemSelecting, let crossItemSelectionToken { onCrossItemSelectionEnded?(nil, crossItemSelectionToken) }
            onMouseInteractionEnded?(isCrossItemSelecting)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isFinalizingPendingInput || shouldAcceptUserInput?() != false else { return }
        endCurrentInputSession()
        if event.keyCode == 53, onEscapePressed?() == true { return }
        if isComposingText == false, event.isCommandReturnShortcut, onCommand?(.toggleCompleted) == true { return }
        super.keyDown(with: event)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard isFinalizingPendingInput || shouldAcceptUserInput?() != false else { return }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onCompositionChange?(true)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isFinalizingPendingInput || shouldAcceptUserInput?() != false else { return }
        let detectedInputSession = inputSession(from: string)
        if detectedInputSession == nil { endCurrentInputSession() }
        pendingInputSession = detectedInputSession
        super.insertText(string, replacementRange: replacementRange)
        pendingInputSession = nil
    }

    override func resignFirstResponder() -> Bool {
        endCurrentInputSession()
        return super.resignFirstResponder()
    }

    override func unmarkText() {
        super.unmarkText()
        onCompositionChange?(false)
        reportCommittedTextIfNeeded()
    }

    override func doCommand(by commandSelector: Selector) {
        guard isFinalizingPendingInput || shouldAcceptUserInput?() != false else { return }
        if handleCommand(commandSelector) { return }

        super.doCommand(by: commandSelector)
    }

    func focus(
        cursorPosition: Int, selectionLength: Int, preferredHorizontalOffset: CGFloat?,
        verticalMoveDirection: VerticalMoveDirection?
    ) {
        guard let window else { return }
        window.makeFirstResponder(self)

        if let verticalMoveDirection, let preferredHorizontalOffset {
            let position = closestCharacterIndexForVerticalMove(
                horizontalOffset: preferredHorizontalOffset, direction: verticalMoveDirection)
            setSelectedRange(NSRange(location: position, length: 0))
            return
        }

        let textLength = (string as NSString).length
        let position = min(max(0, cursorPosition), textLength)
        let length = min(max(0, selectionLength), textLength - position)
        setSelectedRange(NSRange(location: position, length: length))
    }

    func synchronizeReportedText(_ text: String) {
        lastReportedText = text
        pendingBeforeSelection = nil
        pendingEditKind = nil
    }

    func commitPendingTextInput() {
        // 只允许本次同步收尾完成已有候选；返回后仍拒绝新的原生输入。
        isFinalizingPendingInput = true
        defer { isFinalizingPendingInput = false }
        if isComposingText { unmarkText() } else { reportCommittedTextIfNeeded() }
        endCurrentInputSession()
    }

    func endCurrentInputSession() {
        dictationEndTask?.cancel()
        dictationEndTask = nil
        guard activeDictationSession != nil else { return }
        activeDictationSession = nil
        onInputSessionEnded?()
    }

    @discardableResult func routeToInputMethod(_ event: NSEvent) -> Bool { inputContext?.handleEvent(event) == true }

    func closestCharacterIndexForVerticalMove(horizontalOffset: CGFloat, direction: VerticalMoveDirection) -> Int {
        guard let layoutManager, let textContainer else { return 0 }

        layoutManager.ensureLayout(for: textContainer)

        let textLength = (string as NSString).length
        if textLength == 0 || layoutManager.numberOfGlyphs == 0 { return 0 }

        let targetGlyph: Int
        switch direction {
        case .up: targetGlyph = max(0, layoutManager.numberOfGlyphs - 1)
        case .down: targetGlyph = 0
        }

        var lineRange = NSRange(location: 0, length: 0)
        let lineRect = layoutManager.lineFragmentUsedRect(
            forGlyphAt: targetGlyph, effectiveRange: &lineRange, withoutAdditionalLayout: true)

        let localPointFromWindow = convert(NSPoint(x: horizontalOffset, y: 0), from: nil)
        let point = NSPoint(x: localPointFromWindow.x, y: lineRect.midY + textContainerInset.height)

        let index = characterIndexForInsertion(at: point)
        return min(max(0, index), textLength)
    }

    private func handleCommand(_ commandSelector: Selector) -> Bool {
        guard !isComposingText else { return false }
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        let command = modifiers.contains(.command)
        switch commandSelector {
        case #selector(NSResponder.moveToBeginningOfDocument(_:)) where command: return onCommand?(.moveItemUp) == true
        case #selector(NSResponder.moveToEndOfDocument(_:)) where command: return onCommand?(.moveItemDown) == true
        case #selector(NSResponder.moveUp(_:)):
            if command { return onCommand?(.moveItemUp) == true }
            return atEdge(.up) && onCommand?(.moveUp(selectedRange().location, preferredHorizontalOffsetInWindow)) == true
        case #selector(NSResponder.moveDown(_:)):
            if command { return onCommand?(.moveItemDown) == true }
            return atEdge(.down) && onCommand?(.moveDown(selectedRange().location, preferredHorizontalOffsetInWindow)) == true
        case #selector(NSResponder.insertNewline(_:)) where !modifiers.contains(.shift): return handleReturn()
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            insertNewlineIgnoringFieldEditor(nil)
            return true
        case #selector(NSResponder.deleteBackward(_:)):
            return onCommand?(.deleteBackward(TodoTextSelection(selectedRange()))) == true
        case #selector(NSResponder.insertTab(_:)): return onCommand?(.tab) == true
        case #selector(NSResponder.insertBacktab(_:)): return onCommand?(.backtab) == true
        default: return false
        }
    }

    private func handleReturn() -> Bool {
        let range = selectedRange()
        let original = string as NSString
        // 选中后缀时，替换标题和新增行属于同一步。拒绝时保留原文及原选区。
        if range.length > 0, range.location > 0, NSMaxRange(range) == original.length {
            let prefix = original.substring(to: range.location)
            let action = EnterAction.insertSiblingBelowAfterTextReplacement(
                beforeTitle: string, newCurrentTitle: prefix, beforeSelection: .init(range))
            window?.makeFirstResponder(nil)
            if onCommand?(.return(action)) == true { replaceTextForHandledCommand(prefix) }
            return true
        }
        if range.length > 0 { insertText("", replacementRange: range) }
        let text = string as NSString
        let cursor = selectedRange().location
        let action: EnterAction
        if cursor >= text.length {
            action = .insertSiblingBelow
        } else if cursor == 0 {
            action = .insertSiblingAbove
        } else {
            let prefix = text.substring(to: cursor)
            action = .splitIntoChild(newCurrentTitle: prefix, childTitle: text.substring(from: cursor))
            replaceTextForHandledCommand(prefix)
        }
        window?.makeFirstResponder(nil)
        let handled = onCommand?(.return(action)) == true
        if !handled, case .splitIntoChild = action { replaceTextForHandledCommand(text as String) }
        return handled
    }

    private func replaceTextForHandledCommand(_ newText: String) {
        isApplyingHandledCommandText = true
        string = newText
        synchronizeReportedText(newText)
        let length = (newText as NSString).length
        setSelectedRange(NSRange(location: length, length: 0))
        invalidateIntrinsicContentSize()
        isApplyingHandledCommandText = false
    }

    private func reportCommittedTextIfNeeded() {
        guard string != lastReportedText else {
            pendingBeforeSelection = nil
            pendingEditKind = nil
            return
        }
        let beforeSelection = pendingBeforeSelection ?? TodoTextSelection(selectedRange())
        let afterSelection = TodoTextSelection(selectedRange())
        let kind =
            pendingEditKind ?? inferredEditKind(beforeText: lastReportedText, afterText: string, beforeSelection: beforeSelection)
        let event = TodoTextEditEvent(
            beforeText: lastReportedText, afterText: string, beforeSelection: beforeSelection, afterSelection: afterSelection,
            kind: kind, inputSession: pendingInputSession)
        lastReportedText = string
        pendingBeforeSelection = nil
        pendingEditKind = nil
        onTextDidChange?(event)
    }

    private func inputSession(from insertedValue: Any) -> TodoTextInputSession? {
        guard let attributedString = insertedValue as? NSAttributedString else { return nil }
        // AppKit has no public dictation begin/end callback. Dictated inserts carry this
        // attribute, so its presence identifies dictation while our own UUID defines identity.
        var alternatives: NSTextAlternatives?
        attributedString.enumerateAttribute(.textAlternatives, in: NSRange(location: 0, length: attributedString.length)) {
            value, _, stop in
            guard let value = value as? NSTextAlternatives else { return }
            alternatives = value
            stop.pointee = true
        }
        guard alternatives != nil else { return nil }
        let session = activeDictationSession ?? .dictation(UUID())
        activeDictationSession = session
        scheduleDictationFallbackEnd()
        return session
    }

    private func scheduleDictationFallbackEnd() {
        dictationEndTask?.cancel()
        dictationEndTask = Task { @MainActor [weak self] in
            // Focus, keyboard, mouse and external commands end the session immediately.
            // This conservative fallback only recovers an abnormally abandoned session.
            try? await Task.sleep(for: .seconds(30))
            guard Task.isCancelled == false else { return }
            self?.endCurrentInputSession()
        }
    }

    private func inferredEditKind(beforeText: String, afterText: String, beforeSelection: TodoTextSelection) -> TodoTextEditKind {
        if beforeSelection.length > 0 { return .replacement }
        let beforeLength = (beforeText as NSString).length
        let afterLength = (afterText as NSString).length
        return afterLength >= beforeLength ? .insertion : .deletion
    }

    private func atEdge(_ direction: VerticalMoveDirection) -> Bool {
        guard let layoutManager, let textContainer, !string.isEmpty else { return true }
        layoutManager.ensureLayout(for: textContainer)
        let cursor = min(selectedRange().location, (string as NSString).length - 1)
        let glyph = layoutManager.glyphIndexForCharacter(at: cursor)
        var line = NSRange()
        _ = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
        return direction == .up ? line.location == 0 : NSMaxRange(line) >= layoutManager.numberOfGlyphs
    }

    private var preferredHorizontalOffsetInWindow: CGFloat {
        guard let layoutManager, let textContainer else { return 0 }

        layoutManager.ensureLayout(for: textContainer)

        let selectedLocation = selectedRange().location
        let nsText = string as NSString
        if nsText.length == 0 { return 0 }

        let characterIndex = min(max(0, selectedLocation), nsText.length)
        let localX: CGFloat

        if characterIndex == nsText.length {
            let lastGlyph = max(0, layoutManager.numberOfGlyphs - 1)
            let lastRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: lastGlyph, length: 1), in: textContainer)
            localX = lastRect.maxX
        } else {
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
            let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: textContainer)
            localX = rect.minX
        }

        let pointInWindow = convert(NSPoint(x: localX + textContainerInset.width, y: 0), to: nil)
        return pointInWindow.x
    }
}

enum TodoEditorTextCommand {
    case `return`(EnterAction)
    case deleteBackward(TodoTextSelection)
    case tab, backtab
    case moveUp(Int, CGFloat?)
    case moveDown(Int, CGFloat?)
    case moveItemUp, moveItemDown, toggleCompleted
}
