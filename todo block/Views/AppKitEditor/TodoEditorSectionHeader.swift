import AppKit

@MainActor final class TodoEditorSectionHeader: NSStackView {
    let titleButton: NSButton = SectionTitleButton(title: "", target: nil, action: nil)
    private let symbol = SectionSymbol()
    private let subtitle = NSTextField(labelWithString: "")
    private let ring = TodoProgressRing()
    private let progress = NSTextField(labelWithString: "")

    private struct Heading: Equatable {
        let title, subtitle: String
        let destination: TodoDropDestination
        let date: Date?
        let day: Date
        let enabled: Bool
    }
    private var displayed: Heading?
    private var counts = (0, -1)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .horizontal
        alignment = .centerY
        spacing = 8
        distribution = .fill

        titleButton.isBordered = false
        titleButton.alignment = .left
        titleButton.cell?.lineBreakMode = .byTruncatingTail
        titleButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitle.textColor = TodoDesignTokens.muted
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        progress.font = .monospacedDigitSystemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        progress.textColor = TodoDesignTokens.muted
        progress.setContentCompressionResistancePriority(.required, for: .horizontal)

        ring.setAccessibilityElement(false)
        addArrangedSubview(symbol)
        addArrangedSubview(titleButton)
        addArrangedSubview(subtitle)
        addArrangedSubview(NSView())
        addArrangedSubview(ring)
        addArrangedSubview(progress)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func apply(_ snapshot: TodoEditorSectionSnapshot, referenceDay: Date = .now) {
        let total = snapshot.allItems.count
        let completed = snapshot.allItems.count { $0.isCompleted }
        let key = Heading(
            title: snapshot.title, subtitle: snapshot.subtitle, destination: snapshot.destination, date: snapshot.editableDate,
            day: referenceDay, enabled: titleButton.isEnabled)
        if displayed != key {
            displayed = key
            updateHeading(snapshot, referenceDay: referenceDay)
        } else if counts == (total, completed) {
            return
        }
        counts = (total, completed)
        progress.isHidden = total == 0
        ring.isHidden = total == 0
        progress.stringValue = "\(completed) / \(total)"
        progress.setAccessibilityLabel("共 \(total) 项，已完成 \(completed) 项")
        ring.color = snapshot.destination == .longTerm(isUrgent: true) ? TodoDesignTokens.urgent : TodoDesignTokens.accent
        ring.fraction = total == 0 ? 0 : CGFloat(completed) / CGFloat(total)
        ring.needsDisplay = true
    }

    private func updateHeading(_ snapshot: TodoEditorSectionSnapshot, referenceDay: Date) {
        let titleSize: NSFont.TextStyle
        switch snapshot.destination {
        case .longTerm(let isUrgent):
            titleSize = .title1
            let tint = isUrgent ? TodoDesignTokens.urgent : TodoDesignTokens.accent
            symbol.image = NSImage(systemSymbolName: isUrgent ? "bolt" : "star", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(textStyle: titleSize).applying(.init(paletteColors: [tint])))
            symbol.isHidden = false
        case .scheduled:
            titleSize = snapshot.editableDate == nil ? .title3 : .title1
            symbol.isHidden = true
        }

        let heading = snapshot.heading(relativeTo: referenceDay)
        let size = NSFont.preferredFont(forTextStyle: titleSize).pointSize
        titleButton.attributedTitle = NSAttributedString(
            string: heading.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: snapshot.editableDate != nil && !titleButton.isEnabled
                    ? TodoDesignTokens.muted : TodoDesignTokens.ink
            ])
        subtitle.stringValue = heading.detail
        subtitle.isHidden = heading.detail.isEmpty
    }
}

private final class SectionSymbol: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: 24, height: 24) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let image else { return }
        image.draw(
            at: NSPoint(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2), from: .zero,
            operation: .sourceOver, fraction: 1)
    }
}

private final class SectionTitleButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        if isEnabled {
            super.draw(dirtyRect)
        } else {
            attributedTitle.draw(with: bounds, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}

private extension TodoEditorSectionSnapshot {
    func heading(relativeTo referenceDay: Date) -> (title: String, detail: String) {
        guard let date = editableDate else { return (title, subtitle) }
        let calendar = Calendar.current
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let twoDigits = IntegerFormatStyle<Int>.number.precision(.integerLength(2))
        let defaultTitle = "\(month.formatted(twoDigits))-\(day.formatted(twoDigits))"
        let dateText = "\(month) 月 \(day) 日"
        let weekday = date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "zh_CN")))
        let detail = "\(dateText) \(weekday)"
        guard title == defaultTitle else { return (title, detail) }
        if calendar.isDate(date, inSameDayAs: referenceDay) { return ("今天", detail) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: referenceDay),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return ("昨天", detail)
        }
        return (dateText, weekday)
    }
}

private final class TodoProgressRing: NSView {
    var color = TodoDesignTokens.accent
    var fraction: CGFloat = 0

    override var intrinsicContentSize: NSSize { NSSize(width: 16, height: 16) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let track = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
        track.lineWidth = 2
        TodoDesignTokens.outline.withAlphaComponent(0.3).setStroke()
        track.stroke()
        guard fraction > 0 else { return }
        let arc = NSBezierPath()
        arc.lineWidth = 2
        arc.lineCapStyle = .round
        arc.appendArc(
            withCenter: NSPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2 - 1, startAngle: 90,
            endAngle: 90 - 360 * fraction, clockwise: true)
        color.setStroke()
        arc.stroke()
    }
}
