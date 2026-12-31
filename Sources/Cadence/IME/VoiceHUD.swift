import AppKit
import CadenceCore

/// The small floating pill near the caret while dictating or refining (local MLX or external CLI).
/// Never takes focus, ignores mouse events, adapts to system Light/Dark mode, and hides when idle.
final class VoiceHUD {
    static let shared = VoiceHUD()

    let window: FloatingPanel
    private let outerGlass: AdaptiveGlassView
    private let content = HUDContentView()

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
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        outerGlass = GlassStyle.makeGlass(cornerRadius: HUDContentView.height / 2, content: content)
        window.contentView = outerGlass
        // Follow system Light/Dark appearance automatically.
        window.appearance = nil
    }

    func show(_ phase: VoicePhase, anchor: NSRect) {
        guard phase != .idle else { return hide() }
        content.phase = phase
        outerGlass.refreshTint()
        content.refreshAppearance()
        let size = content.fittingSize
        window.setContentSize(size)
        content.frame = NSRect(origin: .zero, size: size)
        content.layoutSubtreeIfNeeded()
        window.setFrameOrigin(PanelPlacement.origin(for: size, anchor: anchor))
        window.orderFrontRegardless()
    }

    var isVisible: Bool { window.isVisible }
    var frame: NSRect { window.frame }
    var labelText: String { content.text }
    var appearance: NSAppearance? { window.appearance }
    var usesGlass: Bool {
        outerGlass.style == .clear && content.hasInnerGlass
    }

    func setAppearance(_ appearance: NSAppearance?) {
        window.appearance = appearance
        outerGlass.refreshTint()
        content.refreshAppearance()
    }

    func setLevel(_ level: Float) {
        content.level = level
    }

    func hide() {
        window.orderOut(nil)
        content.level = 0
    }
}

private final class HUDContentView: NSView {
    static let height: CGFloat = 28
    private static let inset: CGFloat = 3
    private static let font = NSFont.systemFont(ofSize: 12, weight: .medium)

    private let platter = AdaptiveGlassView()
    private let indicator = IndicatorView()
    private(set) var text = ""

    var hasInnerGlass: Bool { platter.superview === self && platter.style == .clear }

    var phase = VoicePhase.idle {
        didSet {
            switch phase {
            case .idle:
                text = ""
                platter.tintProvider = { _ in .clear }
            case .listening:
                text = "Listening"
                platter.tintProvider = { appearance in
                    NSColor.systemRed.withAlphaComponent(GlassStyle.isDark(appearance) ? 0.34 : 0.22)
                }
            case .refining(let label):
                text = "Refining · \(label)"
                platter.tintProvider = { appearance in
                    NSColor.systemIndigo.withAlphaComponent(GlassStyle.isDark(appearance) ? 0.32 : 0.20)
                }
            }
            indicator.phase = phase
            platter.refreshTint()
            needsLayout = true
            needsDisplay = true
        }
    }

    var level: Float = 0 {
        didSet { indicator.level = level }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        platter.style = .clear
        platter.cornerRadius = (Self.height - Self.inset * 2) / 2
        platter.contentView = indicator
        addSubview(platter)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func refreshAppearance() {
        platter.refreshTint()
        indicator.needsDisplay = true
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private var attributes: [NSAttributedString.Key: Any] {
        [.font: Self.font, .foregroundColor: NSColor.labelColor]
    }
    private var textWidth: CGFloat { ceil((text as NSString).size(withAttributes: attributes).width) }
    private var platterWidth: CGFloat { indicator.width + 2 * 8 }
    private let textGap: CGFloat = 8
    private let trailing: CGFloat = 12

    override var fittingSize: NSSize {
        NSSize(width: Self.inset + platterWidth + textGap + textWidth + trailing, height: Self.height)
    }

    override func layout() {
        super.layout()
        let inset = Self.inset
        platter.frame = NSRect(x: inset, y: inset, width: platterWidth, height: bounds.height - inset * 2)
        indicator.frame = platter.bounds
        indicator.layoutSubtreeIfNeeded()
    }

    override func draw(_ dirtyRect: NSRect) {
        let size = (text as NSString).size(withAttributes: attributes)
        let y = floor((bounds.height - size.height) / 2)
        (text as NSString).draw(at: NSPoint(x: platter.frame.maxX + textGap, y: y), withAttributes: attributes)
    }
}

private final class IndicatorView: NSView {
    private let spinner = NSProgressIndicator()
    private let meter = LevelMeterView()

    var phase = VoicePhase.idle {
        didSet {
            let listening = phase == .listening
            let busy = phase != .idle && !listening
            meter.isHidden = !listening
            spinner.isHidden = !busy
            if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
            needsLayout = true
            needsDisplay = true
        }
    }

    var level: Float = 0 {
        didSet { meter.level = level }
    }

    var width: CGFloat { phase == .listening ? 6 + 6 + 21 : 14 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isHidden = true
        meter.isHidden = true
        addSubview(spinner)
        addSubview(meter)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var originX: CGFloat { (bounds.width - width) / 2 }

    override func layout() {
        super.layout()
        if phase == .listening {
            meter.frame = NSRect(x: originX + 6 + 6, y: (bounds.height - 12) / 2, width: 21, height: 12)
        } else {
            spinner.frame = NSRect(x: originX, y: (bounds.height - 14) / 2, width: 14, height: 14)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard phase == .listening else { return }
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: NSRect(x: originX, y: (bounds.height - 6) / 2, width: 6, height: 6)).fill()
    }
}

private final class LevelMeterView: NSView {
    private static let weights: [CGFloat] = [0.5, 0.82, 1.0, 0.82, 0.5]
    private var shown: CGFloat = 0

    var level: Float = 0 {
        didSet {
            let target = CGFloat(level)
            shown = target > shown ? target : shown * 0.75 + target * 0.25
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let barWidth: CGFloat = 2.5
        let gap = (bounds.width - barWidth * CGFloat(Self.weights.count)) / CGFloat(Self.weights.count - 1)
        NSColor.labelColor.withAlphaComponent(0.85).setFill()
        for (i, weight) in Self.weights.enumerated() {
            let height = 3 + (bounds.height - 3) * min(1, shown * weight * 1.2)
            let rect = NSRect(
                x: CGFloat(i) * (barWidth + gap),
                y: (bounds.height - height) / 2,
                width: barWidth,
                height: height)
            NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
        }
    }
}
