import AppKit
import SwiftUI

final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) {
        HoverTooltipController.shared.hide(immediate: true)
        orderOut(nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = AppStore(enableServices: true)
    var statusItem: NSStatusItem!
    var menuPanel: KeyablePanel!
    var hostingView: NSHostingView<PopoverView>!
    var globalMouseMonitor: Any?
    var localKeyMonitor: Any?
    var prefsWindow: NSWindow?
    var editorWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(toggleMenuPanel)
        }

        setupMenuPanel()

        store.onStatusChanged = { [weak self] in
            self?.updateStatusIcon()
            DispatchQueue.main.async {
                self?.repositionPanelIfVisible()
            }
        }
        store.onLayoutChanged = { [weak self] in
            DispatchQueue.main.async {
                self?.repositionPanelIfVisible()
            }
        }
        store.onOpenPreferences = { [weak self] tab in self?.showPreferences(tab: tab) }
        store.onOpenRecordEditor = { [weak self] in self?.showRecordEditor() }
        updateStatusIcon()

        if store.config.boundPeripheralId == nil {
            showPreferences(tab: .device)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.showMenuPanel()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if prefsWindow?.isVisible == true {
            prefsWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } else if editorWindow?.isVisible == true {
            editorWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } else {
            showMenuPanel()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.flushConfig()
        HoverTooltipController.shared.hide(immediate: true)
        removeMonitors()
    }

    private func setupMenuPanel() {
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: DesignTokens.popoverWidth, height: 340),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.6
        effect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor

        let hv = NSHostingView(rootView: PopoverView(store: store))
        hv.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(hv)
        NSLayoutConstraint.activate([
            hv.topAnchor.constraint(equalTo: effect.topAnchor),
            hv.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            hv.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            hv.trailingAnchor.constraint(equalTo: effect.trailingAnchor)
        ])

        panel.contentView = effect
        self.menuPanel = panel
        self.hostingView = hv
    }

    func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let color: NSColor
        switch store.iconState {
        case .listening: color = .systemGreen
        case .cooldown: color = .systemBlue
        case .missed: color = .systemRed
        case .paused: color = .secondaryLabelColor
        }
        let cfg = NSImage.SymbolConfiguration(paletteColors: [color])
        let img = NSImage(systemSymbolName: "dot.radiowaves.left.and.right", accessibilityDescription: "ETC 桌面开关")?
            .withSymbolConfiguration(cfg)
        img?.isTemplate = false
        button.image = img
    }

    @objc func toggleMenuPanel() {
        if menuPanel.isVisible {
            hideMenuPanel()
        } else {
            showMenuPanel()
        }
    }

    func showMenuPanel() {
        guard let button = statusItem.button else { return }
        positionPanel(below: button)
        menuPanel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        installMonitors()
    }

    func hideMenuPanel() {
        HoverTooltipController.shared.hide(immediate: true)
        removeMonitors()
        menuPanel?.orderOut(nil)
    }

    private func repositionPanelIfVisible() {
        guard menuPanel?.isVisible == true, let button = statusItem.button else { return }
        positionPanel(below: button)
    }

    private func positionPanel(below button: NSStatusBarButton) {
        hostingView.layoutSubtreeIfNeeded()
        let fitted = hostingView.fittingSize
        let size = NSSize(width: DesignTokens.popoverWidth, height: max(240, ceil(fitted.height)))
        let screen = button.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)

        let btnRect: NSRect
        if let bw = button.window {
            btnRect = bw.convertToScreen(button.convert(button.bounds, to: nil))
        } else {
            btnRect = NSRect(x: vis.maxX - 180, y: vis.maxY, width: 28, height: 24)
        }

        let x = min(max(btnRect.midX - size.width / 2, vis.minX + 8), vis.maxX - size.width - 8)
        let anchorTop = min(btnRect.minY, vis.maxY)
        let y = anchorTop - size.height - 6
        menuPanel.setFrame(NSRect(origin: NSPoint(x: round(x), y: round(y)), size: size), display: true)
    }

    private func installMonitors() {
        removeMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hideMenuPanel()
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.hideMenuPanel()
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let gm = globalMouseMonitor {
            NSEvent.removeMonitor(gm)
            globalMouseMonitor = nil
        }
        if let lm = localKeyMonitor {
            NSEvent.removeMonitor(lm)
            localKeyMonitor = nil
        }
    }

    func showPreferences(tab: PreferencesTab = .device) {
        hideMenuPanel()
        store.selectedPreferencesTab = tab
        if prefsWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(origin: .zero, size: DesignTokens.prefsDefaultSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "ETC 桌面开关"
            win.minSize = DesignTokens.prefsMinSize
            win.isReleasedWhenClosed = false
            win.contentViewController = NSHostingController(rootView: PreferencesView(store: store, initialTab: tab))
            win.delegate = self
            win.center()
            prefsWindow = win
        }
        NSApp.setActivationPolicy(.regular)
        prefsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func showRecordEditor() {
        hideMenuPanel()
        if editorWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 440),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "打卡记录"
            win.minSize = NSSize(width: 520, height: 380)
            win.isReleasedWhenClosed = false
            win.contentViewController = NSHostingController(rootView: RecordEditorView(store: store))
            win.delegate = self
            win.center()
            editorWindow = win
        } else {
            editorWindow?.contentViewController = NSHostingController(rootView: RecordEditorView(store: store))
        }
        NSApp.setActivationPolicy(.regular)
        editorWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        HoverTooltipController.shared.hide(immediate: true)
        if (notification.object as? NSWindow) == menuPanel {
            removeMonitors()
            return
        }
        DispatchQueue.main.async { [weak self] in
            let prefsVisible = self?.prefsWindow?.isVisible == true
            let editorVisible = self?.editorWindow?.isVisible == true
            if !prefsVisible && !editorVisible {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}
