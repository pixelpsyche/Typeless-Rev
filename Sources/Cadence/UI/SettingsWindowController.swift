import AppKit
import Darwin
import SwiftUI

/// Native macOS Settings window with `.preference` toolbar tabs hosting SwiftUI grouped forms.
/// Releases its SwiftUI hosting view hierarchy when closed so the background IME stays lean.
@MainActor
final class SettingsWindowController: NSObject, NSToolbarDelegate, NSWindowDelegate {
    static let shared = SettingsWindowController()
    static let windowWidth: CGFloat = 540

    let store: SettingsStore
    let window: NSWindow
    private let toolbar: NSToolbar
    private var hostingView: NSHostingView<SettingsRootView>?
    private var hasPositioned = false

    private(set) var selectedTab: SettingsTab = .typing

    init(store: SettingsStore? = nil) {
        let resolvedStore = store ?? .shared
        self.store = resolvedStore
        self.toolbar = NSToolbar(identifier: NSToolbar.Identifier("CadenceSettingsToolbar"))
        self.window = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.windowWidth, height: 460),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false)

        super.init()

        window.delegate = self
        window.title = selectedTab.title
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed

        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.selectedItemIdentifier = selectedTab.toolbarIdentifier
        window.toolbar = toolbar

        resolvedStore.onLayoutAffectingChange = { [weak self] in
            guard let self, self.hostingView != nil else { return }
            self.updateContentHeight(animated: true)
        }
    }

    var isVisible: Bool { window.isVisible }

    @discardableResult
    private func ensureHostingView() -> NSHostingView<SettingsRootView> {
        if let hostingView {
            return hostingView
        }
        let view = NSHostingView(rootView: SettingsRootView(store: store, selectedTab: selectedTab))
        window.contentView = view
        hostingView = view
        return view
    }

    private func releaseHostingView() {
        guard hostingView != nil else { return }
        window.contentView = nil
        hostingView = nil
        malloc_zone_pressure_relief(nil, 0)
    }

    func show(tab: SettingsTab? = nil) {
        store.reloadFromDefaults()
        store.refreshSystemStatus()
        _ = ensureHostingView()
        if let tab {
            selectTab(tab, animated: false)
        } else {
            updateContentHeight(animated: false)
        }
        if !hasPositioned {
            window.center()
            hasPositioned = true
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func selectTab(_ tab: SettingsTab, animated: Bool = false) {
        selectedTab = tab
        toolbar.selectedItemIdentifier = tab.toolbarIdentifier
        window.title = tab.title
        let view = ensureHostingView()
        view.rootView = SettingsRootView(store: store, selectedTab: tab)
        updateContentHeight(animated: animated)
    }

    func close() {
        window.close()
        releaseHostingView()
    }

    func windowWillClose(_ notification: Notification) {
        releaseHostingView()
    }

    func setAppearance(_ appearance: NSAppearance?) {
        window.appearance = appearance
    }

    // MARK: - Sizing

    private func preferredContentHeight(for tab: SettingsTab) -> CGFloat {
        switch tab {
        case .typing:
            return 628
        case .voice:
            return 446
        case .refinement:
            switch store.refinementEngine {
            case .localMLX:
                return 526
            case .externalCLI:
                return 472
            case .off:
                return 212
            }
        case .about:
            switch store.updateStore.state {
            case .available:
                return 498
            case .failed:
                return 416
            case .downloading:
                return 396
            default:
                return 368
            }
        }
    }

    private func measuredScrollDocumentHeight(in hostingView: NSView) -> CGFloat? {
        func findScrollView(in view: NSView) -> NSScrollView? {
            if let scrollView = view as? NSScrollView { return scrollView }
            for subview in view.subviews {
                if let found = findScrollView(in: subview) { return found }
            }
            return nil
        }
        guard let scrollView = findScrollView(in: hostingView),
            let documentView = scrollView.documentView
        else { return nil }
        documentView.layoutSubtreeIfNeeded()
        let h = documentView.frame.height
        return h > 120 ? ceil(h) : nil
    }

    func updateContentHeight(animated: Bool) {
        let hostingView = ensureHostingView()
        let fallbackHeight = preferredContentHeight(for: selectedTab)
        hostingView.frame = NSRect(origin: .zero, size: NSSize(width: Self.windowWidth, height: fallbackHeight))
        hostingView.layoutSubtreeIfNeeded()
        let measured = measuredScrollDocumentHeight(in: hostingView)
        let targetHeight = min(760, max(fallbackHeight, measured ?? fallbackHeight))
        let currentFrame = window.frame
        let contentRect = NSRect(x: 0, y: 0, width: Self.windowWidth, height: targetHeight)
        let targetSize = window.frameRect(forContentRect: contentRect).size
        let newOriginY = currentFrame.maxY - targetSize.height
        let targetFrame = NSRect(
            x: currentFrame.origin.x,
            y: newOriginY,
            width: targetSize.width,
            height: targetSize.height)
        window.setFrame(targetFrame, display: true, animate: animated && window.isVisible)
        hostingView.frame = NSRect(origin: .zero, size: NSSize(width: Self.windowWidth, height: targetHeight))
        hostingView.layoutSubtreeIfNeeded()
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarIdentifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarIdentifier)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarIdentifier)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = SettingsTab.allCases.first(where: { $0.toolbarIdentifier == itemIdentifier }) else {
            return nil
        }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.title
        item.paletteLabel = tab.title
        item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(toolbarTabClicked(_:))
        return item
    }

    @objc private func toolbarTabClicked(_ sender: NSToolbarItem) {
        guard let tab = SettingsTab.allCases.first(where: { $0.toolbarIdentifier == sender.itemIdentifier }) else {
            return
        }
        selectTab(tab, animated: true)
    }
}

/// Supports ⌘W closing even when Cadence runs as an accessory (LSUIElement) input method without a main menu.
private final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
