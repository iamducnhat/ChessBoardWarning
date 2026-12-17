import FocusCore
import AppKit

@MainActor
final class ReminderBadge {
    static let message = FocusWarning().message
    private let panel: NSPanel

    init() {
        let size = NSSize(width: 292, height: 38)
        panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        let label = NSTextField(labelWithString: Self.message)
        label.alignment = .center
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = NSColor(srgbRed: 0.16, green: 0.11, blue: 0.05, alpha: 1)
        let container = NSView(frame: CGRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.cornerRadius = 9
        container.layer?.backgroundColor = NSColor(srgbRed: 1, green: 0.84, blue: 0.48, alpha: 0.98).cgColor
        label.frame = CGRect(x: 8, y: 8, width: size.width - 16, height: 22)
        container.addSubview(label)
        panel.contentView = container
    }

    func show(near board: CGRect) {
        guard let screen = NSScreen.screens.max(by: {
            Self.area(board.intersection($0.frame)) < Self.area(board.intersection($1.frame))
        }), screen.frame.intersects(board) else { hide(); return }
        let bounds = screen.visibleFrame
        let size = panel.frame.size
        let x = max(bounds.minX, min(board.midX - size.width / 2, bounds.maxX - size.width))
        let above = board.maxY + 6
        let y = above + size.height <= bounds.maxY ? above : max(bounds.minY, board.minY - size.height - 6)
        let origin = CGPoint(x: x, y: y)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() { if panel.isVisible { panel.orderOut(nil) } }
    private static func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
}
