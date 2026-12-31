import AppKit

struct CandidateRow: Equatable {
    let label: String
    let text: String
    let comment: String
}

/// The floating candidate list in two layers of native Liquid Glass: a clear appearance-adaptive
/// bar, and an accent glass capsule for the highlighted candidate. One panel is shared by every
/// input controller; it never takes focus from the host app.
final class CandidatePanel {
    static let shared = CandidatePanel()

    let window: FloatingPanel
    private let outerGlass: AdaptiveGlassView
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

        outerGlass = GlassStyle.makeGlass(cornerRadius: CandidateListView.cornerRadius, content: bar)
        window.contentView = outerGlass
        // Follow system Light/Dark appearance automatically.
        window.appearance = nil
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
    var usesGlass: Bool { outerGlass.style == .clear }
    var appearance: NSAppearance? { window.appearance }

    func setAppearance(_ appearance: NSAppearance?) {
        window.appearance = appearance
        outerGlass.refreshTint()
        bar.refreshAppearance()
    }

    func hide() {
        hideTimer?.invalidate()
        window.orderOut(nil)
    }

    private func show(anchor: NSRect) {
        let size = listView.contentSize
        bar.frame = NSRect(origin: .zero, size: size)
        bar.layoutHighlight()
        outerGlass.refreshTint()
        bar.refreshAppearance()
        window.setContentSize(size)
        window.setFrameOrigin(origin(for: size, anchor: anchor))
        window.orderFrontRegardless()
    }

    private func origin(for size: NSSize, anchor: NSRect) -> NSPoint {
        PanelPlacement.origin(for: size, anchor: anchor)
    }
}

/// Clear optical Liquid Glass styling that adapts naturally to macOS Light and Dark modes.
enum GlassStyle {
    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func surfaceTint(for appearance: NSAppearance) -> NSColor {
        isDark(appearance)
            ? NSColor(white: 0.08, alpha: 0.24)
            : NSColor(white: 1.0, alpha: 0.34)
    }

    static func highlightTint(for appearance: NSAppearance) -> NSColor {
        var resolved = NSColor.controlAccentColor
        appearance.performAsCurrentDrawingAppearance {
            resolved = NSColor.controlAccentColor.withAlphaComponent(isDark(appearance) ? 0.78 : 0.90)
        }
        return resolved
    }

    static func makeGlass(
        cornerRadius: CGFloat,
        content: NSView,
        tintProvider: @escaping (NSAppearance) -> NSColor = surfaceTint(for:)
    ) -> AdaptiveGlassView {
        let glass = AdaptiveGlassView(tintProvider: tintProvider)
        glass.style = .clear
        glass.cornerRadius = cornerRadius
        glass.contentView = content
        glass.refreshTint()
        return glass
    }
}

/// `NSGlassEffectView` subclass that re-resolves its subtle optical tint whenever the system
/// switches between Light and Dark appearances.
final class AdaptiveGlassView: NSGlassEffectView {
    var tintProvider: (NSAppearance) -> NSColor

    init(tintProvider: @escaping (NSAppearance) -> NSColor = GlassStyle.surfaceTint(for:)) {
        self.tintProvider = tintProvider
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func refreshTint() {
        tintColor = tintProvider(effectiveAppearance)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTint()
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
    private let highlight = AdaptiveGlassView(tintProvider: GlassStyle.highlightTint(for:))
    private let highlightRow = HighlightRowView()

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        highlight.style = .clear
        highlight.cornerRadius = CandidateListView.highlightRadius
        highlight.contentView = highlightRow
        highlight.isHidden = true
        highlight.refreshTint()
        addSubview(list)
        addSubview(highlight)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(rows: [CandidateRow], highlighted: Int?, pageBadge: String?) {
        list.configure(rows: rows, highlighted: highlighted, pageBadge: pageBadge)
    }

    func refreshAppearance() {
        highlight.refreshTint()
        list.needsDisplay = true
        highlightRow.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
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

    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    private static let textFont = NSFont.systemFont(ofSize: 16, weight: .regular)
    private static let highlightedTextFont = NSFont.systemFont(ofSize: 16, weight: .medium)
    private static let commentFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
    private static let badgeFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)

    private static let labelMeasureAttrs: [NSAttributedString.Key: Any] = [.font: labelFont]
    private static let textMeasureAttrs: [NSAttributedString.Key: Any] = [.font: highlightedTextFont]
    private static let commentMeasureAttrs: [NSAttributedString.Key: Any] = [.font: commentFont]
    private static let badgeAttrs: [NSAttributedString.Key: Any] = [
        .font: badgeFont,
        .foregroundColor: NSColor.secondaryLabelColor,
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
        .foregroundColor: NSColor.white.withAlphaComponent(0.84),
    ]
    private static let highlightedTextAttrs: [NSAttributedString.Key: Any] = [
        .font: highlightedTextFont,
        .foregroundColor: NSColor.white,
    ]
    private static let highlightedCommentAttrs: [NSAttributedString.Key: Any] = [
        .font: commentFont,
        .foregroundColor: NSColor.white.withAlphaComponent(0.84),
    ]
    private static let rowHeight: CGFloat = ceil(highlightedTextFont.boundingRectForFont.height) + 6

    static let cornerRadius: CGFloat = 15
    private static let inset: CGFloat = 5
    static var highlightRadius: CGFloat { cornerRadius - inset }
    private let outerPadding = NSSize(width: CandidateListView.inset, height: CandidateListView.inset)
    private static let itemPadding: CGFloat = 10
    private static let gap: CGFloat = 5
    private let itemSpacing: CGFloat = 3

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
            // Measure with highlightedTextFont so moving selection never shifts candidate frames.
            var w = Self.itemPadding * 2 + width(of: row.text, attrs: Self.textMeasureAttrs)
            if labelWidth > 0 { w += labelWidth + Self.gap }
            if commentWidth > 0 { w += commentWidth + Self.gap }
            frames.append(NSRect(x: x, y: outerPadding.height, width: w, height: rowHeight))
            x += w + itemSpacing
        }
        var right = frames.last?.maxX ?? outerPadding.width
        if let pageBadge, !pageBadge.isEmpty {
            let badgeW = width(of: pageBadge, attrs: Self.badgeAttrs) + 20
            badgeFrame = NSRect(x: right, y: outerPadding.height, width: badgeW, height: rowHeight)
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
            let dividerHeight: CGFloat = 13
            let dividerRect = NSRect(
                x: badgeFrame.minX,
                y: badgeFrame.midY - dividerHeight / 2,
                width: 1,
                height: dividerHeight)
            NSColor.separatorColor.withAlphaComponent(0.38).setFill()
            dividerRect.fill()

            let size = (pageBadge as NSString).size(withAttributes: Self.badgeAttrs)
            let textX = badgeFrame.minX + 1 + (badgeFrame.width - 1 - size.width) / 2
            (pageBadge as NSString).draw(
                at: NSPoint(x: textX, y: badgeFrame.midY - size.height / 2),
                withAttributes: Self.badgeAttrs)
        }
    }

    static func draw(_ row: CandidateRow, in frame: NSRect, highlighted: Bool) {
        let activeTextFont = highlighted ? highlightedTextFont : textFont
        let textAttrs = highlighted ? highlightedTextAttrs : normalTextAttrs
        let labelAttrs = highlighted ? highlightedLabelAttrs : normalLabelAttrs
        let commentAttrs = highlighted ? highlightedCommentAttrs : normalCommentAttrs

        let textSize = (row.text as NSString).size(withAttributes: textAttrs)
        let textTop = frame.midY - textSize.height / 2
        // Optical baseline alignment for index digits and comments relative to the main glyph.
        let baselineY = textTop + activeTextFont.ascender

        var x = frame.minX + itemPadding

        if !row.label.isEmpty {
            let size = (row.label as NSString).size(withAttributes: labelAttrs)
            let labelY = baselineY - labelFont.ascender - 0.5
            (row.label as NSString).draw(at: NSPoint(x: x, y: labelY), withAttributes: labelAttrs)
            x += ceil(size.width) + gap
        }

        if !row.text.isEmpty {
            (row.text as NSString).draw(at: NSPoint(x: x, y: textTop), withAttributes: textAttrs)
            x += ceil(textSize.width) + gap
        }

        if !row.comment.isEmpty {
            let commentY = baselineY - commentFont.ascender
            (row.comment as NSString).draw(at: NSPoint(x: x, y: commentY), withAttributes: commentAttrs)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = frames.firstIndex(where: { $0.contains(point) }) {
            onPick?(index)
        }
    }
}
