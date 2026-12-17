import AppKit
import ImageIO
import XCTest
@testable import ChessBoardMenu

final class MidgameClickTests: XCTestCase {
    @MainActor
    func testClickAndHoverBeforePlayingAnyMove() async throws {
        let board = try load("Walnut/selected-f3")
        let hover = HoverReminder(white: true)
        await hover.inspect(board, capturedAt: 100)
        func point(_ square: String) -> CGPoint { center(square, in: board.frame, white: true) }
        func click(_ square: String, time: Double) {
            hover.pointerDown(at: point(square), time: time)
            hover.pointerUp(at: point(square), time: time + 0.01)
        }
        // d4 is our other pawn. There is no selection overlay on it in the image.
        click("d4", time: 100.15)
        XCTAssertEqual(hover.readPointer(at: point("d5"), now: 100.2).title, "d4 → d5")
        click("f3", time: 100.3)
        let pointerOverPanel = hover.readPointer(at: nil, now: 100.35)
        XCTAssertEqual(pointerOverPanel.title, "f3")
        XCTAssertFalse(pointerOverPanel.warning)
        XCTAssertEqual(hover.readPointer(at: point("f4"), now: 100.4).title, "f3 → f4")
        click("f3", time: 100.5)
        XCTAssertEqual(hover.readPointer(at: point("f4"), now: 100.6).title, "f4")
        click("f3", time: 100.7)
        click("f4", time: 100.8)
        XCTAssertEqual(hover.readPointer(at: point("d5"), now: 100.9).title, "d5")
    }

    @MainActor
    func testColdMidgameWarningsFromClicksWithStockfish() async throws {
        guard let path = ProcessInfo.processInfo.environment["CHESSBOARD_TEST_ENGINE"] else {
            throw XCTSkip("Set CHESSBOARD_TEST_ENGINE to run the integrated Stockfish check.")
        }
        guard FileManager.default.isExecutableFile(atPath: path) else {
            return XCTFail("CHESSBOARD_TEST_ENGINE must point to an executable Stockfish binary.")
        }
        for (file, white, source, mistake, safe) in [
            ("free-queen", true, "f3", "e5", "h4"),
            ("mate-in-one", false, "d8", "f6", "h4"),
            ("move-17", true, "d1", "d3", "d8")
        ] {
            let board = try load("Midgame/" + file)
            XCTAssertEqual(board.marks?.inferredWhiteAtBottom, white)
            let engine = URL(fileURLWithPath: path)
            let session = FocusSession(white: white, executable: engine)
            var view = VisibleSelection()
            for _ in 0..<3 { view = await session.inspect(board) }
            let placement = try XCTUnwrap(view.placement, file + ": " + view.status)
            let safeReview = try await session.review(HoverIntent(placement: placement, source: source, target: safe))
            XCTAssertFalse(safeReview)
            let hover = HoverReminder(white: white, executable: engine)
            func now() -> Double { ProcessInfo.processInfo.systemUptime }
            func point(_ square: String) -> CGPoint { center(square, in: board.frame, white: white) }
            for _ in 0..<3 { await hover.inspect(board, capturedAt: now()) }
            hover.pointerDown(at: point(source), time: now())
            hover.pointerUp(at: point(source), time: now())
            let destination = point(mistake)
            XCTAssertEqual(hover.readPointer(at: destination, now: now()).title, source + " → " + mistake)
            let deadline = now() + 6
            var warned = false
            while !warned && now() < deadline {
                try await Task.sleep(nanoseconds: 100_000_000)
                await hover.inspect(board, capturedAt: now())
                warned = hover.readPointer(at: destination, now: now()).warning
            }
            XCTAssertTrue(warned, "Missing pre-move warning on " + file)
            XCTAssertFalse(hover.readPointer(at: point(safe), now: now()).warning)
            hover.forgetFrame()
        }
    }

    private func load(_ name: String) throws -> CapturedBoard {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures")
        let url = fixtures.appendingPathComponent(name + ".png")
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        let frame = CGRect(x: -100_000, y: -100_000, width: image.width, height: image.height)
        return try XCTUnwrap(CapturedBoard.largest(on: [CapturedScreen(displayID: 1, image: image, screenFrame: frame)]))
    }

    private func center(_ square: String, in frame: CGRect, white: Bool) -> CGPoint {
        let bytes = Array(square.utf8)
        let file = Int(bytes[0] - 97), rank = Int(bytes[1] - 49)
        return CGPoint(x: frame.minX + (CGFloat(white ? file : 7 - file) + 0.5) * frame.width / 8,
                       y: frame.minY + (CGFloat(white ? rank : 7 - rank) + 0.5) * frame.height / 8)
    }
}
