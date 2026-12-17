import CoreGraphics
import XCTest
@testable import BoardVision

final class BoardCoordinatesTests: XCTestCase {
    func testHoverUsesAppKitCoordinatesAcrossDisplaysAndFlips() {
        let frame = CGRect(x: -780, y: 120, width: 560, height: 560)
        let e4 = CGPoint(x: -465, y: 365)
        XCTAssertEqual(BoardCoordinates.square(at: e4, in: frame, whiteAtBottom: true), "e4")
        XCTAssertEqual(BoardCoordinates.square(at: e4, in: frame, whiteAtBottom: false), "d5")
        XCTAssertEqual(BoardCoordinates.square(at: frame.origin, in: frame, whiteAtBottom: false), "h8")
        XCTAssertNil(BoardCoordinates.square(at: CGPoint(x: frame.maxX, y: frame.midY), in: frame, whiteAtBottom: true))
    }
}
