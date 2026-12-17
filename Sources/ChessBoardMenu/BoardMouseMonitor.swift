import AppKit

@MainActor
final class BoardMouseMonitor {
    private var global: Any?
    private var local: Any?

    func start(ignoringLocalWindow: @escaping (NSWindow?) -> Bool = { _ in false },
               _ handle: @escaping (NSEvent.EventType, CGPoint, TimeInterval) -> Void) {
        let receive: (NSEvent) -> Void = { event in
            let point: CGPoint
            if let quartz = event.cgEvent?.location, let primary = NSScreen.screens.first {
                // Quartz measures Y downwards. NSEvent.mouseLocation and board frames use AppKit points.
                point = CGPoint(x: quartz.x, y: primary.frame.maxY - quartz.y)
            } else {
                point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
            }
            handle(event.type, point, event.timestamp)
        }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp]
        global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: receive)
        local = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            if !ignoringLocalWindow(event.window) { receive(event) }
            return event
        }
    }

    func stop() {
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        global = nil
        local = nil
    }
}
