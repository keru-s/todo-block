import AppKit
import SwiftUI

@MainActor final class TodoEditorSectionView: NSView {
    private let rows = EditorRows()
    private let stackView = NSStackView()
    var orderedRows: [TodoEditorRowView] { rows.ordered }
    private let header = TodoEditorSectionHeader()
    private var titleButton: NSButton { header.titleButton }
    private let emptyButton = NSButton(title: "添加待办", target: nil, action: nil)

    private var editorEntry: TodoEditorEntry
    private var snapshot: TodoEditorSectionSnapshot?
    private var lastAccess: TodoEditorAccess?
    private var rowViewsById: [UUID: TodoEditorRowView] { rows.views }
    private var popover: NSPopover?
    var showsSeparator = false { didSet { if oldValue != showsSeparator { needsDisplay = true } } }

    private let configureRow: ((TodoEditorRowView) -> Void)?

    init(
        snapshot: TodoEditorSectionSnapshot, editorEntry: TodoEditorEntry, referenceDay: Date = .now,
        configureRow: ((TodoEditorRowView) -> Void)? = nil
    ) {
        self.configureRow = configureRow
        self.editorEntry = editorEntry
        super.init(frame: .zero)
        configureViewHierarchy()
        apply(snapshot: snapshot, referenceDay: referenceDay)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func mouseDown(with event: NSEvent) { editorEntry.clearSelection() }

    override func draw(_ dirtyRect: NSRect) {
        if showsSeparator {
            TodoDesignTokens.rule.setFill()
            NSRect(x: stackView.frame.minX, y: bounds.minY, width: stackView.frame.width, height: 1).fill()
        }
    }

    private func configureViewHierarchy() {
        translatesAutoresizingMaskIntoConstraints = false

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.distribution = .fill
        stackView.spacing = 0

        titleButton.target = self
        titleButton.action = #selector(showDatePicker)

        emptyButton.isBordered = false
        emptyButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        emptyButton.imagePosition = .imageLeading
        emptyButton.contentTintColor = TodoDesignTokens.accent
        emptyButton.target = self
        emptyButton.action = #selector(addItem)

        addSubview(stackView)
        stackView.addArrangedSubview(header)
        stackView.setCustomSpacing(12, after: header)

        NSLayoutConstraint.activate([
            header.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
    }

    func bind(editorEntry: TodoEditorEntry) {
        self.editorEntry = editorEntry
        for rowView in rowViewsById.values { rowView.bind(editorEntry: editorEntry) }
    }

    func refreshDateHeading(referenceDay: Date) {
        guard let snapshot, snapshot.editableDate != nil else { return }
        header.apply(snapshot, referenceDay: referenceDay)
    }

    func apply(snapshot: TodoEditorSectionSnapshot, referenceDay: Date = .now) {
        let previous = self.snapshot
        self.snapshot = snapshot
        if previous == snapshot && lastAccess == editorEntry.access {
            refreshDateHeading(referenceDay: referenceDay)
            return
        }
        lastAccess = editorEntry.access

        titleButton.isEnabled = snapshot.editableDate != nil && editorEntry.access.isEditable && !snapshot.allItems.isEmpty
        header.apply(snapshot, referenceDay: referenceDay)
        titleButton.toolTip =
            if !editorEntry.access.isEditable { "只读列表" } else if snapshot.editableDate != nil && snapshot.allItems.isEmpty {
                "添加待办后即可更改日期"
            } else { nil }

        if snapshot.allowsAdding && snapshot.allItems.isEmpty {
            emptyButton.isEnabled = editorEntry.access.isEditable
            emptyButton.toolTip = editorEntry.access.isEditable ? nil : "只读列表"
            if emptyButton.superview == nil { stackView.addArrangedSubview(emptyButton) }
        } else if emptyButton.superview != nil {
            stackView.removeArrangedSubview(emptyButton)
            emptyButton.removeFromSuperview()
        }

        let urgent = snapshot.destination == .longTerm(isUrgent: true)
        if !snapshot.items.isEmpty && rows.superview == nil {
            stackView.addArrangedSubview(rows)
            rows.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
        } else if snapshot.items.isEmpty && rows.superview != nil {
            stackView.removeArrangedSubview(rows)
            rows.removeFromSuperview()
        }
        rows.update(snapshot.items) { old, item in
            if let old {
                old.apply(snapshot: item, isUrgent: urgent)
                return old
            }
            let row = TodoEditorRowView(snapshot: item, editorEntry: editorEntry, isUrgent: urgent)
            configureRow?(row)
            return row
        }
    }

    func itemFrames(in targetView: NSView) -> [UUID: CGRect] {
        rowViewsById.reduce(into: [:]) { result, element in
            result[element.key] = element.value.convert(element.value.bounds, to: targetView)
        }
    }

    func contains(pointInDocument: CGPoint, documentView: NSView) -> Bool {
        let frame = convert(bounds, to: documentView)
        return frame.contains(pointInDocument)
    }

    func contentLeadingX(in documentView: NSView) -> CGFloat { stackView.convert(stackView.bounds, to: documentView).minX }

    func indicatorLeadingX(in documentView: NSView) -> CGFloat { contentLeadingX(in: documentView) }

    func nearestItemId(at pointInDocument: CGPoint, documentView: NSView) -> UUID? {
        guard rowViewsById.isEmpty == false else { return nil }

        var best: (id: UUID, distance: CGFloat)?
        for (id, rowView) in rowViewsById {
            let frame = rowView.convert(rowView.bounds, to: documentView)
            if frame.minY <= pointInDocument.y && pointInDocument.y <= frame.maxY { return id }

            let distance = pointInDocument.y < frame.minY ? frame.minY - pointInDocument.y : pointInDocument.y - frame.maxY
            if best == nil || distance < best!.distance { best = (id, distance) }
        }

        return best?.id
    }

    func resetDragHandleStates() { for rowView in rowViewsById.values { rowView.resetDragHandleState() } }

    @discardableResult func scrollItemToVisible(_ itemId: UUID) -> Bool {
        guard let rowView = rowViewsById[itemId] else { return false }
        rowView.scrollToVisible(rowView.bounds.insetBy(dx: 0, dy: -8))
        return true
    }

    @objc private func addItem() {
        guard editorEntry.access.isEditable, let snapshot else { return }
        editorEntry.addItem(snapshot.destination)
    }

    @objc private func showDatePicker() {
        guard editorEntry.access.isEditable, let snapshot, !snapshot.allItems.isEmpty, let editableDate = snapshot.editableDate
        else { return }
        guard editorEntry.claimCurrentList() else { return }

        closeDatePicker()
        let sectionId = snapshot.id
        let controller = NSHostingController(
            rootView: TodoEditorDatePicker(
                date: editableDate,
                canConfirm: { [weak self] date in
                    guard let self, self.snapshot?.id == sectionId else { return false }
                    return self.editorEntry.canChangeSectionDate(editableDate, date)
                }, onCancel: { [weak self] in self?.closeDatePicker() },
                onConfirm: { [weak self] date in
                    guard let self else { return }
                    self.closeDatePicker()
                    guard self.snapshot?.id == sectionId else { return }
                    self.editorEntry.sectionDateChanged(sectionId, date)
                }))

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        popover.contentSize = controller.view.fittingSize

        self.popover = popover
        popover.show(relativeTo: titleButton.bounds, of: titleButton, preferredEdge: .maxY)
    }

    private func closeDatePicker() {
        popover?.close()
        popover = nil
    }
}

/// 勾选可能只移动一行。按照快照重排已有控件，保留组词和第一响应者。
@MainActor final class EditorRows: NSView {
    private(set) var ordered = [TodoEditorRowView]()
    private(set) var views = [UUID: TodoEditorRowView]()
    override var isFlipped: Bool { true }

    func update(_ items: [TodoEditorItemSnapshot], render: (TodoEditorRowView?, TodoEditorItemSnapshot) -> TodoEditorRowView) {
        let next = items.map { render(views[$0.id], $0) }
        guard !next.elementsEqual(ordered, by: { $0 === $1 }) else { return }
        if next.count != ordered.count || items.contains(where: { views[$0.id] == nil }) {
            views = Dictionary(uniqueKeysWithValues: zip(items.map(\.id), next))
            invalidateIntrinsicContentSize()
        }
        ordered = next
        subviews = next
        needsLayout = true
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: ordered.reduce(0) { $0 + $1.intrinsicContentSize.height })
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 0
        for row in ordered {
            let height = row.intrinsicContentSize.height
            row.frame = NSRect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
    }
}

/// 分组按稳定身份复用。
@MainActor final class EditorStack<View: NSView> {
    let stack = NSStackView()
    private(set) var views: [UUID: View] = [:]
    private var order: [UUID] = []

    func update<Item: Identifiable>(_ items: [Item], start: Int = 0, render: (View?, Item, Int) -> View) where Item.ID == UUID {
        let ids = items.map(\.id)
        var insertions = Set<Int>()
        if ids != order {
            let changes = ids.difference(from: order)
            let kept = Set(ids)
            for change in changes {
                switch change {
                case let .remove(_, id, _):
                    guard let view = views[id] else { continue }
                    stack.removeArrangedSubview(view)
                    if !kept.contains(id) { views.removeValue(forKey: id)?.removeFromSuperview() }
                case let .insert(index, _, _): insertions.insert(index)
                }
            }
            order = ids
        }
        for (i, item) in items.enumerated() {
            let existing = views[item.id]
            let view = render(existing, item, i)
            guard insertions.contains(i) else { continue }
            stack.insertArrangedSubview(view, at: i + start)
            if existing == nil {
                views[item.id] = view
                view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
    }
}
