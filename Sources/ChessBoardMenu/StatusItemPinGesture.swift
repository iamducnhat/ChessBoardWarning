import AppKit

/// Distinguishes a click from a drag on a menu-bar status item and lets a drag
/// leave the menu-bar process without losing its mouse-up event.
@MainActor
final class StatusItemPinGesture {
    private let item: NSStatusItem
    private let menu: NSMenu
    private let button: NSStatusBarButton
    private let onPinDrag: (CGPoint) -> Void

    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var fallbackTimer: Timer?
    private var press: Press?
    private var installed = false
    private var previousTarget: AnyObject?
    private var previousAction: Selector?
    private var previousHelp: String?
    private var previousActionMask = 0

    private struct Press {
        let origin: CGPoint
        let button: MouseButton
        let source: Source
    }

    private enum MouseButton {
        case left
        case right
    }

    private enum Source {
        case localMonitor
        case buttonActionFallback
    }

    private static let dragThreshold: CGFloat = 8

    init(item: NSStatusItem, menu: NSMenu, onPinDrag: @escaping (CGPoint) -> Void) {
        self.item = item
        self.menu = menu
        self.onPinDrag = onPinDrag
        guard let button = item.button else {
            preconditionFailure("Create the status-item button before installing its pin gesture.")
        }
        self.button = button
    }

    /// Call once after the NSStatusItem button and menu have been created.
    /// Keep this object alive for as long as drag-to-pin should work.
    func install() {
        guard !installed else { return }
        installed = true

        // NSStatusItem.menu begins tracking on mouse-down, which prevents a
        // normal drag from leaving the status item. We open it after a click.
        previousTarget = button.target as AnyObject?
        previousAction = button.action
        previousHelp = button.accessibilityHelp()
        item.menu = nil
        button.target = self
        button.action = #selector(handleButtonAction)
        // If AppKit does not route the hosted status-bar mouse-down through our
        // local monitor, the button action starts a short-lived pointer poll.
        previousActionMask = button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        button.setAccessibilityHelp("Click to open the menu. Drag the icon onto the desktop to pin the readout.")

        let localMask: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseDragged, .rightMouseUp
        ]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: localMask) { [weak self] event in
            guard let self else { return event }
            return self.handleLocal(event)
        }
    }

    /// Remove monitors and restore the status item if its owner is replaced.
    func invalidate() {
        guard installed else { return }
        installed = false
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        stopTracking()

        button.highlight(false)
        button.sendAction(on: NSEvent.EventTypeMask(rawValue: UInt64(previousActionMask)))
        button.target = previousTarget
        button.action = previousAction
        button.setAccessibilityHelp(previousHelp)
        item.menu = menu
    }

    @objc private func handleButtonAction() {
        // This action is configured for mouse-down as a fallback. The local
        // monitor normally consumes that event; accessibility and keyboard
        // actions still call this method directly and open the menu.
        if let event = NSApp.currentEvent,
           event.type == .leftMouseDown || event.type == .rightMouseDown {
            let mouseButton: MouseButton = event.type == .rightMouseDown ? .right : .left
            guard !(mouseButton == .left && event.modifierFlags.contains(.command)), press == nil else { return }
            press = Press(origin: NSEvent.mouseLocation, button: mouseButton, source: .buttonActionFallback)
            button.highlight(true)
            startGlobalMonitor()
            startFallbackPolling()
            return
        }
        showMenu()
    }

    private func handleLocal(_ event: NSEvent) -> NSEvent? {
        switch event.type {
        case .leftMouseDown:
            guard isInsideButton(event) else { return event }
            guard !event.modifierFlags.contains(.command) else { return event }
            press = Press(origin: locationOnScreen(event), button: .left, source: .localMonitor)
            button.highlight(true)
            startGlobalMonitor()
            return nil

        case .leftMouseDragged:
            guard let press, press.button == .left else { return event }
            button.highlight(buttonFrameOnScreen.contains(locationOnScreen(event)))
            return nil

        case .leftMouseUp:
            guard let press, press.button == .left else { return event }
            finishLeftPress(at: locationOnScreen(event), press: press)
            return nil

        case .rightMouseDown:
            guard isInsideButton(event) else { return event }
            press = Press(origin: locationOnScreen(event), button: .right, source: .localMonitor)
            button.highlight(true)
            startGlobalMonitor()
            return nil

        case .rightMouseDragged:
            guard let press, press.button == .right else { return event }
            button.highlight(buttonFrameOnScreen.contains(locationOnScreen(event)))
            return nil

        case .rightMouseUp:
            guard let press, press.button == .right else { return event }
            finishRightPress(at: locationOnScreen(event), press: press)
            return nil

        default:
            return event
        }
    }

    private func handleGlobal(_ event: NSEvent) {
        guard let press else { return }
        let point = NSEvent.mouseLocation

        switch event.type {
        case .leftMouseDragged where press.button == .left:
            button.highlight(buttonFrameOnScreen.contains(point))

        case .rightMouseDragged where press.button == .right:
            button.highlight(buttonFrameOnScreen.contains(point))

        case .leftMouseUp where press.button == .left:
            finishLeftPress(at: point, press: press)

        case .rightMouseUp where press.button == .right:
            finishRightPress(at: point, press: press)

        default:
            break
        }
    }

    private func finishLeftPress(at point: CGPoint, press: Press) {
        let moved = distance(point, press.origin)
        stopTracking()
        button.highlight(false)

        // Returning to the source cancels pinning and behaves as an ordinary
        // click. A horizontal drag within the menu bar simply cancels.
        let releasedOnButton = buttonFrameOnScreen.contains(point)
        if moved < Self.dragThreshold,
           releasedOnButton || press.source == .buttonActionFallback {
            showMenu(at: press.source == .buttonActionFallback ? point : nil)
        } else if moved >= Self.dragThreshold, isBelowMenuBar(point) {
            onPinDrag(point)
        }
    }

    private func finishRightPress(at point: CGPoint, press: Press) {
        let moved = distance(point, press.origin)
        let releasedOnButton = buttonFrameOnScreen.contains(point)
        stopTracking()
        button.highlight(false)
        if moved < Self.dragThreshold,
           releasedOnButton || press.source == .buttonActionFallback {
            showMenu(at: press.source == .buttonActionFallback ? point : nil)
        }
    }

    private func showMenu(at physicalPoint: CGPoint? = nil) {
        if let window = button.window, window.frame.height > 0 {
            let x = button.userInterfaceLayoutDirection == .rightToLeft
                ? button.bounds.maxX : button.bounds.minX
            let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
            menu.popUp(positioning: nil, at: CGPoint(x: x, y: y), in: button)
            return
        }

        // Hosted status-bar windows can report zero-sized screen geometry.
        // Use the physical click point in screen coordinates in that case.
        let point = physicalPoint ?? NSEvent.mouseLocation
        menu.popUp(positioning: nil, at: point, in: nil)
    }

    private func startGlobalMonitor() {
        guard globalMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [
            .leftMouseDragged, .leftMouseUp,
            .rightMouseDragged, .rightMouseUp
        ]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleGlobal(event)
        }
    }

    private func startFallbackPolling() {
        guard fallbackTimer == nil else { return }
        let timer = Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollFallbackPress() }
        }
        fallbackTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func pollFallbackPress() {
        guard let press, press.source == .buttonActionFallback else { return }
        let point = NSEvent.mouseLocation
        let buttonMask = press.button == .left ? 1 : 2
        guard NSEvent.pressedMouseButtons & buttonMask == 0 else {
            button.highlight(buttonFrameOnScreen.contains(point))
            return
        }
        switch press.button {
        case .left: finishLeftPress(at: point, press: press)
        case .right: finishRightPress(at: point, press: press)
        }
    }

    private func stopTracking() {
        press = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        globalMonitor = nil
    }

    private func isInsideButton(_ event: NSEvent) -> Bool {
        if let eventWindow = event.window,
           let contentView = eventWindow.contentView,
           eventWindow == button.window {
            let point = event.locationInWindow
            guard eventWindow.contentLayoutRect.contains(point) else { return false }
            return button.convert(button.bounds, to: contentView).contains(point)
        }
        return buttonFrameOnScreen.contains(locationOnScreen(event))
    }

    private func locationOnScreen(_ event: NSEvent) -> CGPoint {
        guard let window = event.window else { return NSEvent.mouseLocation }
        return window.convertToScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
    }

    private var buttonFrameOnScreen: CGRect {
        guard let window = button.window else { return .zero }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private func isBelowMenuBar(_ point: CGPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return false }
        return point.y < screen.visibleFrame.maxY - Self.dragThreshold
    }

    private func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
        hypot(first.x - second.x, first.y - second.y)
    }
}
