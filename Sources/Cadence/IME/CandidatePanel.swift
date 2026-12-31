import AppKit

struct CandidateRow: Equatable {
    let label: String
    let text: String
    let comment: String
}

/// The floating candidate list in two layers of Liquid Glass: a dark, clear bar, and a blue glass
/// capsule for the highlighted candidate. One panel is shared by every input controller; it never
/// takes focus from the host app.
final class CandidatePanel {
    static let shared = CandidatePanel()

    private let window: FloatingPanel
    private let bar = CandidateBarView()
    private var listView: CandidateListView { bar.list }
    private var hideTimer: Timer?

    private init() {
        window = FloatingPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        window.contentView = GlassStyle.makeGlass(cornerRadius: CandidateListView.cornerRadius, content: bar)
        window.appearance = GlassStyle.appearance
    }

    /// Shows candidates below (or above, near a screen edge) `anchor`, the caret
    /// rectangle in screen coordinates. `onPick` receives the clicked row index.
    func present(
        rows: [CandidateRow],
        highlighted: Int,
        pageInfo: (pageNo: Int, isLastPage: Bool)? = nil,
        anchor: NSRect,
        onPick: @escaping (Int) -> Void
    ) {
        hideTimer?.invalidate()
        listView.onPick = onPick
        let badge = pageInfo.flatMap { info -> String? in
            guard info.pageNo > 0 || !info.isLastPage else { return nil }
            let left = info.pageNo > 0 ? "‹ " : ""
            let right = !info.isLastPage ? " ›" : ""
            return "\(left)\(info.pageNo + 1)\(right)"
        }
        bar.configure(rows: rows, highlighted: highlighted, pageBadge: badge)
        show(anchor: anchor)
    }

    /// A short, non-interactive status pill such as "中  Pinyin" or "EN  English".
    func presentTip(_ text: String, anchor: NSRect, duration: TimeInterval = 0.9) {
        hideTimer?.invalidate()
        listView.onPick = nil
        bar.configure(rows: [CandidateRow(label: "", text: text, comment: "")], highlighted: nil, pageBadge: nil)
        show(anchor: anchor)
        hideTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            self?.hide()
        }
    }

    var isVisible: Bool { window.isVisible }
    var highlightIsGlassHoldingText: Bool { bar.highlightIsGlassHoldingText }
    var pageBadgeText: String? { listView.pageBadge }

    func hide() {
        hideTimer?.invalidate()
        window.orderOut(nil)
    }

    private func show(anchor: NSRect) {
        let size = listView.contentSize
        bar.frame = NSRect(origin: .zero, size: size)
        bar.layoutHighlight()
        window.setContentSize(size)
        window.setFrameOrigin(origin(for: size, anchor: anchor))
        window.orderFrontRegardless()
    }

    private func origin(for size: NSSize, anchor: NSRect) -> NSPoint {
        PanelPlacement.origin(for: size, anchor: anchor)
    }
}

enum GlassStyle {
    static let appearance = NSAppearance(named: .darkAqua)
    static let tint = NSColor.black.withAlphaComponent(0.28)

    static func makeGlass(cornerRadius: CGFloat, content: NSView) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.style = .clear
        glass.tintColor = tint
        glass.cornerRadius = cornerRadius
        glass.contentView = content
        return glass
    }
}

enum PanelPlacement {
    static func origin(for size: NSSize, anchor: NSRect) -> NSPoint {
        var anchor = anchor
        if anchor == .zero {
            let mouse = NSEvent.mouseLocation
            anchor = NSRect(x: mouse.x, y: mouse.y - 20, width: 1, height: 20)
        }
        let probe = NSPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(probe) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1600, height: 1000)

        var origin = NSPoint(x: anchor.minX, y: anchor.minY - size.height - 4)
        if origin.y < visible.minY { origin.y = anchor.maxY + 4 }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        return origin
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class CandidateBarView: NSView {
    let list = CandidateListView()
    private let highlight = NSGlassEffectView()
    private let highlightRow = HighlightRowView()

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        highlight.style = .clear
        highlight.tintColor = NSColor.controlAccentColor.withAlphaComponent(0.7)
        highlight.cornerRadius = CandidateListView.highlightRadius
        highlight.contentView = highlightRow
        highlight.isHidden = true
        addSubview(list)
        addSubview(highlight)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(rows: [CandidateRow], highlighted: Int?, pageBadge: String?) {
        list.configure(rows: rows, highlighted: highlighted, pageBadge: pageBadge)
    }

    func layoutHighlight() {
        list.frame = bounds
        guard let (row, frame) = list.highlightedRow else {
            highlight.isHidden = true
            return
        }
        highlight.frame = frame
        highlightRow.frame = NSRect(origin: .zero, size: frame.size)
        highlightRow.row = row
        highlight.isHidden = false
    }

    var highlightIsGlassHoldingText: Bool {
        !highlight.isHidden && highlight.contentView === highlightRow && highlightRow.row != nil
            && list.highlightedRow?.1 == highlight.frame
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? list : nil
    }
}

private final class HighlightRowView: NSView {
    var row: CandidateRow? {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let row else { return }
        CandidateListView.draw(row, in: bounds, highlighted: true)
    }
}

private final class CandidateListView: NSView {
    var onPick: ((Int) -> Void)?
    private(set) var contentSize = NSSize.zero
    private(set) var pageBadge: String?

    private var rows: [CandidateRow] = []
    private var highlighted: Int?
    private var frames: [NSRect] = []
    private var badgeFrame = NSRect.zero

    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private static let textFont = NSFont.systemFont(ofSize: 17)
    private static let commentFont = NSFont.systemFont(ofSize: 12)
    private static let badgeFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    private static let labelMeasureAttrs: [NSAttributedString.Key: Any] = [.font: labelFont]
    private static let textMeasureAttrs: [NSAttributedString.Key: Any] = [.font: textFont]
    private static let commentMeasureAttrs: [NSAttributedString.Key: Any] = [.font: commentFont]
    private static let badgeAttrs: [NSAttributedString.Key: Any] = [
        .font: badgeFont,
        .foregroundColor: NSColor.tertiaryLabelColor,
    ]
    private static let normalLabelAttrs: [NSAttributedString.Key: Any] = [
        .font: labelFont,
        .foregroundColor: NSColor.secondaryLabelColor,
    ]
    private static let normalTextAttrs: [NSAttributedString.Key: Any] = [
        .font: textFont,
        .foregroundColor: NSColor.labelColor,
    ]
    private static let normalCommentAttrs: [NSAttributedString.Key: Any] = [
        .font: commentFont,
        .foregroundColor: NSColor.secondaryLabelColor,
    ]
    private static let highlightedLabelAttrs: [NSAttributedString.Key: Any] = [
        .font: labelFont,
        .foregroundColor: NSColor.white.withAlphaComponent(0.8),
    ]
    private static let highlightedTextAttrs: [NSAttributedString.Key: Any] = [
        .font: textFont,
        .foregroundColor: NSColor.white,
    ]
    private static let highlightedCommentAttrs: [NSAttributedString.Key: Any] = [
        .font: commentFont,
        .foregroundColor: NSColor.white.withAlphaComponent(0.8),
    ]
    private static let rowHeight: CGFloat = ceil(textFont.boundingRectForFont.height) + 4

    static let cornerRadius: CGFloat = 14
    private static let inset: CGFloat = 5
    static var highlightRadius: CGFloat { cornerRadius - inset }
    private let outerPadding = NSSize(width: CandidateListView.inset, height: CandidateListView.inset)
    private static let itemPadding: CGFloat = 8
    private static let gap: CGFloat = 4
    private var itemPadding: CGFloat { Self.itemPadding }
    private var gap: CGFloat { Self.gap }
    private let itemSpacing: CGFloat = 2

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var highlightedRow: (CandidateRow, NSRect)? {
        guard let highlighted, rows.indices.contains(highlighted) else { return nil }
        return (rows[highlighted], frames[highlighted])
    }

    func configure(rows: [CandidateRow], highlighted: Int?, pageBadge: String?) {
        let layoutChanged = self.rows != rows || self.pageBadge != pageBadge
        guard layoutChanged || self.highlighted != highlighted else { return }
        self.rows = rows
        self.highlighted = highlighted
        self.pageBadge = pageBadge
        if layoutChanged {
            layoutRows()
        }
        needsDisplay = true
    }

    private func width(of string: String, attrs: [NSAttributedString.Key: Any]) -> CGFloat {
        string.isEmpty ? 0 : ceil((string as NSString).size(withAttributes: attrs).width)
    }

    private func layoutRows() {
        let rowHeight = Self.rowHeight
        var x = outerPadding.width
        frames.removeAll(keepingCapacity: true)
        frames.reserveCapacity(rows.count)
        for row in rows {
            let labelWidth = width(of: row.label, attrs: Self.labelMeasureAttrs)
            let commentWidth = width(of: row.comment, attrs: Self.commentMeasureAttrs)
            var w = itemPadding * 2 + width(of: row.text, attrs: Self.textMeasureAttrs)
            if labelWidth > 0 { w += labelWidth + gap }
            if commentWidth > 0 { w += commentWidth + gap }
            frames.append(NSRect(x: x, y: outerPadding.height, width: w, height: rowHeight))
            x += w + itemSpacing
        }
        var right = frames.last?.maxX ?? outerPadding.width
        if let pageBadge, !pageBadge.isEmpty {
            let badgeW = width(of: pageBadge, attrs: Self.badgeAttrs) + 10
            badgeFrame = NSRect(x: right + 2, y: outerPadding.height, width: badgeW, height: rowHeight)
            right = badgeFrame.maxX
        } else {
            badgeFrame = .zero
        }
        contentSize = NSSize(width: right + outerPadding.width, height: rowHeight + outerPadding.height * 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, row) in rows.enumerated() where i != highlighted {
            Self.draw(row, in: frames[i], highlighted: false)
        }
        if let pageBadge, !pageBadge.isEmpty, badgeFrame != .zero {
            let size = (pageBadge as NSString).size(withAttributes: Self.badgeAttrs)
            (pageBadge as NSString).draw(
                at: NSPoint(x: badgeFrame.minX + 4, y: badgeFrame.midY - size.height / 2),
                withAttributes: Self.badgeAttrs)
        }
    }

    static func draw(_ row: CandidateRow, in frame: NSRect, highlighted: Bool) {
        var x = frame.minX + itemPadding
        func draw(_ string: String, attrs: [NSAttributedString.Key: Any]) {
            guard !string.isEmpty else { return }
            let size = (string as NSString).size(withAttributes: attrs)
            (string as NSString).draw(at: NSPoint(x: x, y: frame.midY - size.height / 2), withAttributes: attrs)
            x += ceil(size.width) + gap
        }
        draw(row.label, attrs: highlighted ? highlightedLabelAttrs : normalLabelAttrs)
        draw(row.text, attrs: highlighted ? highlightedTextAttrs : normalTextAttrs)
        draw(row.comment, attrs: highlighted ? highlightedCommentAttrs : normalCommentAttrs)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = frames.firstIndex(where: { $0.contains(point) }) {
            onPick?(index)
        }
    }
}
