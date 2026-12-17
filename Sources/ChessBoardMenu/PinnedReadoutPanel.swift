import AppKit

private final class ReadoutSurface: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        var view: NSView? = hit
        while let current = view, current !== self {
            if let button = current as? NSButton { return button }
            view = current.superview
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

@MainActor
final class PinnedReadoutPanel {
    private enum PreferenceKey {
        static let pinned = "PinnedReadoutPanel.isPinned"
        static let centerX = "PinnedReadoutPanel.centerX"
        static let topY = "PinnedReadoutPanel.topY"
    }

    private let defaults: UserDefaults
    private let panel: NSPanel
    private let titleField: NSTextField
    private let detailField: NSTextField
    private let symbolView: NSImageView
    private var moveObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var pendingLocationSave: Timer?
    private var pinned = false

    var isPinned: Bool { pinned }
    var onPinChange: (() -> Void)?

    private let panelSize = NSSize(width: 360, height: 88)

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let frame = CGRect(origin: .zero, size: panelSize)
        panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.identifier = NSUserInterfaceItemIdentifier("PinnedReadoutPanel")
        panel.title = "Chess Board Warning · Pinned Readout"
        panel.setAccessibilityLabel("Chess Board Warning · Pinned Readout")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]

        let material = ReadoutSurface(frame: frame)
        material.material = .hudWindow
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 14
        material.layer?.borderWidth = 1
        material.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        material.layer?.masksToBounds = true
        material.autoresizingMask = [.width, .height]

        symbolView = NSImageView()
        symbolView.identifier = NSUserInterfaceItemIdentifier("PinnedReadoutPanel.symbol")
        symbolView.imageScaling = .scaleProportionallyDown
        symbolView.setContentHuggingPriority(.required, for: .horizontal)

        titleField = NSTextField(labelWithString: "")
        titleField.identifier = NSUserInterfaceItemIdentifier("PinnedReadoutPanel.title")
        titleField.font = .systemFont(ofSize: 16, weight: .semibold)
        titleField.textColor = .labelColor
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.usesSingleLineMode = true
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailField = NSTextField(wrappingLabelWithString: "")
        detailField.identifier = NSUserInterfaceItemIdentifier("PinnedReadoutPanel.detail")
        detailField.font = .systemFont(ofSize: 12, weight: .regular)
        detailField.textColor = .secondaryLabelColor
        detailField.lineBreakMode = .byTruncatingTail
        detailField.maximumNumberOfLines = 2
        detailField.isHidden = true

        let closeButton = NSButton(
            image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Unpin readout")!,
            target: self,
            action: #selector(closePanel)
        )
        closeButton.identifier = NSUserInterfaceItemIdentifier("PinnedReadoutPanel.unpin")
        closeButton.setAccessibilityLabel("Unpin readout")
        closeButton.toolTip = "Unpin readout"
        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.setContentHuggingPriority(.required, for: .horizontal)

        let heading = NSStackView(views: [symbolView, titleField, closeButton])
        heading.orientation = .horizontal
        heading.alignment = .centerY
        heading.distribution = .fill
        heading.spacing = 9
        heading.translatesAutoresizingMaskIntoConstraints = false
        heading.setContentHuggingPriority(.required, for: .vertical)
        heading.setContentCompressionResistancePriority(.required, for: .vertical)

        let body = NSStackView(views: [heading, detailField])
        body.orientation = .vertical
        body.alignment = .leading
        body.distribution = .fill
        body.spacing = 7
        body.translatesAutoresizingMaskIntoConstraints = false
        body.setContentHuggingPriority(.required, for: .vertical)
        body.setContentCompressionResistancePriority(.required, for: .vertical)

        material.addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 15),
            body.trailingAnchor.constraint(equalTo: material.trailingAnchor, constant: -11),
            body.centerYAnchor.constraint(equalTo: material.centerYAnchor),
            body.topAnchor.constraint(greaterThanOrEqualTo: material.topAnchor, constant: 11),
            body.bottomAnchor.constraint(lessThanOrEqualTo: material.bottomAnchor, constant: -11),
            heading.widthAnchor.constraint(equalTo: body.widthAnchor),
            detailField.leadingAnchor.constraint(equalTo: titleField.leadingAnchor),
            detailField.trailingAnchor.constraint(equalTo: closeButton.trailingAnchor),
            symbolView.widthAnchor.constraint(equalToConstant: 19),
            symbolView.heightAnchor.constraint(equalToConstant: 21),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22)
        ])

        panel.contentView = material
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.scheduleLocationSave() }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.clampToConnectedScreens() }
        }
        update(title: "", detail: "", warning: false)
    }

    deinit {
        pendingLocationSave?.invalidate()
        if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    func restore() {
        guard defaults.bool(forKey: PreferenceKey.pinned) else {
            unpin()
            return
        }
        pinned = true
        panel.setFrame(restoredFrame(), display: false)
        panel.orderFrontRegardless()
    }

    /// Pins the readout around the given AppKit screen point.
    /// The point is the horizontal center of the panel's top edge.
    func pin(at point: CGPoint? = nil) {
        if point == nil, pinned, panel.isVisible {
            panel.orderFrontRegardless()
            return
        }
        let wasPinned = pinned
        pinned = true
        defaults.set(true, forKey: PreferenceKey.pinned)

        let target = point ?? savedTopCenter() ?? defaultTopCenter()
        panel.setFrame(clampedFrame(topCenter: target), display: true)
        panel.orderFrontRegardless()
        saveLocation()
        if !wasPinned { onPinChange?() }
    }

    func unpin() {
        guard pinned else {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        saveLocation()
        pinned = false
        defaults.set(false, forKey: PreferenceKey.pinned)
        pendingLocationSave?.invalidate()
        pendingLocationSave = nil
        panel.orderOut(nil)
        onPinChange?()
    }

    func update(title: String, detail: String, warning: Bool) {
        titleField.stringValue = title.isEmpty ? "Chess Board Warning" : title
        titleField.textColor = warning ? .systemOrange : .labelColor
        titleField.setAccessibilityLabel(title.isEmpty ? "Chess Board Warning" : title)

        detailField.stringValue = detail
        detailField.isHidden = detail.isEmpty
        detailField.setAccessibilityLabel(detail)

        let symbol = warning ? "exclamationmark.triangle.fill" : "arrow.left.arrow.right"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: warning ? "Warning" : "Move under review")
        symbolView.image = image
        symbolView.contentTintColor = warning ? .systemOrange : .controlAccentColor
        symbolView.setAccessibilityLabel(warning ? "Warning" : "Move under review")
    }

    func contains(_ point: CGPoint) -> Bool {
        pinned && panel.isVisible && panel.frame.contains(point)
    }

    func owns(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return panel === window
    }

    func flushPlacement() {
        pendingLocationSave?.invalidate()
        pendingLocationSave = nil
        if pinned { saveLocation() }
    }

    @objc private func closePanel() {
        unpin()
    }

    private func scheduleLocationSave() {
        guard pinned else { return }
        pendingLocationSave?.invalidate()
        let timer = Timer(timeInterval: 0.3, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.saveLocation() }
        }
        pendingLocationSave = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func saveLocation() {
        let frame = clampedFrame(panel.frame)
        defaults.set(Double(frame.midX), forKey: PreferenceKey.centerX)
        defaults.set(Double(frame.maxY), forKey: PreferenceKey.topY)
    }

    private func clampToConnectedScreens() {
        guard pinned else { return }
        let frame = clampedFrame(panel.frame)
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
        saveLocation()
    }

    private func savedTopCenter() -> CGPoint? {
        guard defaults.object(forKey: PreferenceKey.centerX) != nil,
              defaults.object(forKey: PreferenceKey.topY) != nil else { return nil }
        return CGPoint(
            x: defaults.double(forKey: PreferenceKey.centerX),
            y: defaults.double(forKey: PreferenceKey.topY)
        )
    }

    private func restoredFrame() -> CGRect {
        clampedFrame(topCenter: savedTopCenter() ?? defaultTopCenter())
    }

    private func defaultTopCenter() -> CGPoint {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let area = screen?.visibleFrame ?? .zero
        return CGPoint(x: area.maxX - panelSize.width / 2 - 18, y: area.maxY - 18)
    }

    private func clampedFrame(topCenter: CGPoint) -> CGRect {
        let screen = nearestScreen(to: topCenter)
        let area = screen?.visibleFrame ?? .zero
        let proposed = CGRect(
            x: topCenter.x - panelSize.width / 2,
            y: topCenter.y - panelSize.height,
            width: panelSize.width,
            height: panelSize.height
        )
        return clamp(proposed, to: area)
    }

    private func clampedFrame(_ frame: CGRect) -> CGRect {
        let screen = nearestScreen(to: CGPoint(x: frame.midX, y: frame.midY))
        return clamp(frame, to: screen?.visibleFrame ?? .zero)
    }

    private func nearestScreen(to point: CGPoint) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        if let containing = screens.first(where: { $0.frame.contains(point) }) { return containing }
        return screens.min { distanceSquared(from: point, to: $0.visibleFrame) < distanceSquared(from: point, to: $1.visibleFrame) }
    }

    private func clamp(_ frame: CGRect, to bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return frame }
        let x = min(max(frame.minX, bounds.minX), max(bounds.minX, bounds.maxX - frame.width))
        let y = min(max(frame.minY, bounds.minY), max(bounds.minY, bounds.maxY - frame.height))
        return CGRect(origin: CGPoint(x: x, y: y), size: frame.size)
    }

    private func distanceSquared(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(max(rect.minX - point.x, 0), point.x - rect.maxX)
        let dy = max(max(rect.minY - point.y, 0), point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}
