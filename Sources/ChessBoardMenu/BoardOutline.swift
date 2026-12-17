import AppKit

@MainActor
final class BoardOutline {
    private let panel: NSPanel

    init() {
        panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.contentView = OutlineView()
    }

    func show(_ board: CGRect) {
        // Draw the stroke around the board so the edge squares remain unobscured.
        let frame = board.insetBy(dx: -3, dy: -3)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() { panel.orderOut(nil) }
}

private final class OutlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        NSColor.black.withAlphaComponent(0.8).setStroke()
        outline.lineWidth = 3
        outline.stroke()
        NSColor(srgbRed: 0.23, green: 0.96, blue: 0.73, alpha: 1).setStroke()
        outline.lineWidth = 1.5
        outline.stroke()
    }
}
