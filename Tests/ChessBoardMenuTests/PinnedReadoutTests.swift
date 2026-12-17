import AppKit
import XCTest
@testable import ChessBoardMenu

@MainActor
final class PinnedReadoutTests: XCTestCase {
    func testPinRestoresItsSavedPlacementAndUnpinClearsIt() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let point = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.maxY - 48)
        var callbackCount = 0

        let first = PinnedReadoutPanel(defaults: defaults)
        first.onPinChange = { callbackCount += 1 }
        XCTAssertFalse(first.isPinned)
        XCTAssertFalse(first.contains(point))

        first.pin(at: point)

        XCTAssertTrue(first.isPinned)
        let firstWindow = try pinnedWindow(ownedBy: first)
        let savedCenter = CGPoint(
            x: defaults.double(forKey: "PinnedReadoutPanel.centerX"),
            y: defaults.double(forKey: "PinnedReadoutPanel.topY") - firstWindow.frame.height / 2
        )
        XCTAssertTrue(first.contains(savedCenter))
        XCTAssertEqual(firstWindow.frame.midX, defaults.double(forKey: "PinnedReadoutPanel.centerX"), accuracy: 0.5)
        XCTAssertEqual(firstWindow.frame.maxY, defaults.double(forKey: "PinnedReadoutPanel.topY"), accuracy: 0.5)
        XCTAssertTrue(defaults.bool(forKey: "PinnedReadoutPanel.isPinned"))
        XCTAssertEqual(callbackCount, 1)

        let restored = PinnedReadoutPanel(defaults: defaults)
        restored.restore()

        XCTAssertTrue(restored.isPinned)
        let restoredWindow = try pinnedWindow(ownedBy: restored)
        XCTAssertTrue(restored.contains(savedCenter))
        XCTAssertEqual(restoredWindow.frame, firstWindow.frame)

        restored.unpin()
        XCTAssertFalse(restored.isPinned)
        XCTAssertFalse(defaults.bool(forKey: "PinnedReadoutPanel.isPinned"))
        XCTAssertFalse(restored.contains(point))

        first.unpin()
    }

    func testPinClampsAnOffscreenDropToAVisibleScreen() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let screens = NSScreen.screens
        let firstVisibleFrame = try XCTUnwrap(screens.first?.visibleFrame)
        let desktop = screens.dropFirst().reduce(firstVisibleFrame) { $0.union($1.visibleFrame) }
        let panel = PinnedReadoutPanel(defaults: defaults)
        defer { panel.unpin() }

        panel.pin(at: CGPoint(x: desktop.maxX + 2000, y: desktop.maxY + 1200))

        let window = try pinnedWindow(ownedBy: panel)
        let frame = window.frame
        XCTAssertTrue(panel.isPinned)
        XCTAssertTrue(screens.contains { $0.visibleFrame.contains(frame) })
        XCTAssertTrue(panel.contains(CGPoint(x: frame.midX, y: frame.midY)))
        XCTAssertEqual(frame.midX, defaults.double(forKey: "PinnedReadoutPanel.centerX"), accuracy: 0.5)
        XCTAssertEqual(frame.maxY, defaults.double(forKey: "PinnedReadoutPanel.topY"), accuracy: 0.5)
    }

    func testUpdatesVisibleReadoutAndWarningState() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel = PinnedReadoutPanel(defaults: defaults)
        defer { panel.unpin() }
        panel.pin(at: CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.maxY - 48))

        panel.update(title: "f3 → e5", detail: "Selected pawn f3 · cursor on e5", warning: false)
        var window = try pinnedWindow(ownedBy: panel)
        XCTAssertEqual(field("PinnedReadoutPanel.title", in: window.contentView)?.stringValue, "f3 → e5")
        XCTAssertEqual(field("PinnedReadoutPanel.detail", in: window.contentView)?.stringValue,
                       "Selected pawn f3 · cursor on e5")

        panel.update(title: "⚠ f3 → e5", detail: "Double-check your intended move", warning: true)
        window = try pinnedWindow(ownedBy: panel)
        XCTAssertEqual(field("PinnedReadoutPanel.title", in: window.contentView)?.stringValue, "⚠ f3 → e5")
        XCTAssertEqual(field("PinnedReadoutPanel.detail", in: window.contentView)?.stringValue,
                       "Double-check your intended move")
        XCTAssertTrue(window.styleMask.contains(.nonactivatingPanel))
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "local.chessboardmenu.pinned-readout-tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    private func pinnedWindow(ownedBy panel: PinnedReadoutPanel) throws -> NSPanel {
        try XCTUnwrap(NSApp.windows.first { panel.owns($0) } as? NSPanel)
    }

    private func field(_ identifier: String, in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if view.identifier?.rawValue == identifier { return view as? NSTextField }
        for child in view.subviews {
            if let match = field(identifier, in: child) { return match }
        }
        return nil
    }
}
