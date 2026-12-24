import AppKit
import SwiftUI

final class HoverTooltipController {
    static let shared = HoverTooltipController()

    private var panel: NSPanel?
    private var label: NSTextField?
    private var showWorkItem: DispatchWorkItem?
    private var hideWorkItem: DispatchWorkItem?
    private weak var currentAnchor: NSView?
    private var resignObserver: NSObjectProtocol?

    private init() {
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.hide(immediate: true)
        }
    }

    deinit {
        if let obs = resignObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func scheduleShow(text: String, anchorView: NSView, delay: TimeInterval = 0.08) {
        hideWorkItem?.cancel()
        showWorkItem?.cancel()
        currentAnchor = anchorView

        let work = DispatchWorkItem { [weak self] in
            self?.display(text: text, anchorView: anchorView, autoHideAfter: nil)
        }
        showWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func showNow(text: String, anchorView: NSView, autoHideAfter: TimeInterval? = 3.5) {
        hideWorkItem?.cancel()
        showWorkItem?.cancel()
        currentAnchor = anchorView
        display(text: text, anchorView: anchorView, autoHideAfter: autoHideAfter)
    }

    func scheduleHide(delay: TimeInterval = 0.06) {
        showWorkItem?.cancel()
        hideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.panel?.orderOut(nil)
            self?.currentAnchor = nil
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func hide(immediate: Bool = true) {
        showWorkItem?.cancel()
        hideWorkItem?.cancel()
        if immediate {
            panel?.orderOut(nil)
            currentAnchor = nil
        } else {
            scheduleHide(delay: 0.05)
        }
    }

    func ensurePanelCreated() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.ignoresMouseEvents = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 5)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 8
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.6
        effect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor

        let tf = NSTextField(wrappingLabelWithString: "")
        tf.font = .systemFont(ofSize: 12)
        tf.textColor = .labelColor
        tf.alignment = .left
        tf.lineBreakMode = .byWordWrapping
        tf.maximumNumberOfLines = 0
        tf.preferredMaxLayoutWidth = 240
        tf.translatesAutoresizingMaskIntoConstraints = false

        effect.addSubview(tf)
        NSLayoutConstraint.activate([
            tf.topAnchor.constraint(equalTo: effect.topAnchor, constant: 8),
            tf.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -8),
            tf.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 10),
            tf.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10)
        ])

        p.contentView = effect
        self.panel = p
        self.label = tf
        return p
    }

    private func display(text: String, anchorView: NSView, autoHideAfter: TimeInterval?) {
        guard let window = anchorView.window else { return }
        let p = ensurePanelCreated()
        guard let tf = label else { return }

        tf.stringValue = text
        tf.preferredMaxLayoutWidth = 240
        p.appearance = window.effectiveAppearance
        p.contentView?.layoutSubtreeIfNeeded()

        let measured = tf.sizeThatFits(NSSize(width: 240, height: 1000))
        let tipSize = NSSize(
            width: min(260, max(96, ceil(measured.width) + 22)),
            height: max(30, ceil(measured.height) + 16)
        )

        let anchorRect = window.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first
        let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)

        let rawX = anchorRect.midX - tipSize.width / 2
        let x = min(max(rawX, vis.minX + 8), vis.maxX - tipSize.width - 8)

        let aboveY = anchorRect.maxY + 6
        let belowY = anchorRect.minY - tipSize.height - 6
        let y: CGFloat
        if aboveY + tipSize.height <= vis.maxY - 6 {
            y = aboveY
        } else {
            y = max(vis.minY + 8, belowY)
        }

        p.setFrame(NSRect(origin: NSPoint(x: round(x), y: round(y)), size: tipSize), display: true)
        p.orderFrontRegardless()

        if let autoHideAfter = autoHideAfter {
            hideWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                if self?.currentAnchor === anchorView {
                    self?.hide(immediate: true)
                }
            }
            hideWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + autoHideAfter, execute: item)
        }
    }
}

final class TooltipTriggerNSView: NSView {
    var tooltipText: String = ""
    private let iconView = NSImageView()
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false {
        didSet { updateIconAppearance() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        let symConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        iconView.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: "说明")?
            .withSymbolConfiguration(symConfig)
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14)
        ])
        updateIconAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateIconAppearance() {
        iconView.contentTintColor = isHovered ? .controlAccentColor : .secondaryLabelColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        HoverTooltipController.shared.scheduleShow(text: tooltipText, anchorView: self, delay: 0.08)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        HoverTooltipController.shared.scheduleHide(delay: 0.06)
    }

    override func mouseDown(with event: NSEvent) {
        HoverTooltipController.shared.showNow(text: tooltipText, anchorView: self, autoHideAfter: 3.5)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            isHovered = false
            HoverTooltipController.shared.hide(immediate: true)
        }
        super.viewWillMove(toWindow: newWindow)
    }
}

struct InfoTip: View {
    let text: String

    var body: some View {
        InfoTipRepresentable(text: text)
            .frame(width: 18, height: 18)
            .accessibilityElement()
            .accessibilityLabel("说明")
            .accessibilityValue(text)
            .accessibilityHint("鼠标悬浮或点击查看详细说明")
    }
}

private struct InfoTipRepresentable: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> TooltipTriggerNSView {
        let view = TooltipTriggerNSView(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        view.tooltipText = text
        return view
    }

    func updateNSView(_ nsView: TooltipTriggerNSView, context: Context) {
        nsView.tooltipText = text
    }
}
