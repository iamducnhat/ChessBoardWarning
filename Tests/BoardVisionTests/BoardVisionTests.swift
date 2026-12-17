import CoreGraphics
import XCTest
@testable import BoardVision

final class BoardVisionTests: XCTestCase {
    func testSizePrecedesHorizontalPosition() throws {
        let left = CGRect(x: -312, y: 400, width: 256, height: 256)
        let right = CGRect(x: 404, y: 20, width: 512, height: 512)
        XCTAssertEqual(BoardSelection.preferred(in: [left, right]), right)
        XCTAssertEqual(BoardSelection.preferred(in: [right, left]), right)
    }

    func testEqualSizeUsesGlobalLeftEdge() {
        let left = CGRect(x: -480, y: 20, width: 344, height: 344)
        let right = CGRect(x: 32, y: 600, width: 344, height: 344)
        XCTAssertEqual(BoardSelection.preferred(in: [right, left]), left)
        XCTAssertEqual(BoardSelection.preferred(in: [left, right]), left)
        XCTAssertNil(BoardSelection.preferred(in: [.zero]))
    }

    func testTwoOccupiedBoardsReturnTopLeftPixelBounds() throws {
        let expected = [
            CGRect(x: 31, y: 26, width: 224, height: 224),
            CGRect(x: 519, y: 172, width: 416, height: 416)
        ]
        let image = try makeScene(grids: [(expected[0], 8), (expected[1], 8)])
        let found = BoardDetector().detect(in: image).sorted { $0.minX < $1.minX }
        XCTAssertEqual(found.count, 2)
        for (board, target) in zip(found, expected) {
            XCTAssertEqual(board.minX, target.minX, accuracy: 4)
            XCTAssertEqual(board.minY, target.minY, accuracy: 4)
            XCTAssertEqual(board.maxX, target.maxX, accuracy: 4)
            XCTAssertEqual(board.maxY, target.maxY, accuracy: 4)
        }
    }

    func testSixBySixGridAndPlainBackgroundHaveNoBoard() throws {
        let grid = CGRect(x: 81, y: 23, width: 408, height: 408)
        XCTAssertTrue(BoardDetector().detect(in: try makeScene(grids: [(grid, 6)])).isEmpty)
        XCTAssertTrue(BoardDetector().detect(in: try makeScene(grids: [])).isEmpty)
    }

    private func makeScene(grids: [(CGRect, Int)]) throws -> CGImage {
        let w = 1032
        let h = 640
        let context = try XCTUnwrap(CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(CGColor(gray: 0.16, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for (rect, count) in grids {
            let cell = rect.width / CGFloat(count)
            for row in 0..<count {
                for col in 0..<count {
                    let tile = CGRect(x: rect.minX + CGFloat(col) * cell, y: rect.minY + CGFloat(row) * cell, width: cell, height: cell)
                    let dark = (row + col) % 2 == 1
                    let highlighted = col == 4 && (row == 4 || row == 6)
                    let color = highlighted ? CGColor(red: 0.83, green: 0.82, blue: 0.36, alpha: 1) : (
                        dark ? CGColor(red: 0.45, green: 0.59, blue: 0.33, alpha: 1) :
                            CGColor(red: 0.92, green: 0.93, blue: 0.81, alpha: 1))
                    context.setFillColor(color)
                    context.fill(tile)
                    if row < 2 || row >= count - 2 {
                        context.setFillColor(CGColor(gray: row < 2 ? 0.14 : 0.99, alpha: 1))
                        context.fillEllipse(in: CGRect(x: tile.minX + cell * 0.23, y: tile.minY + cell * 0.11, width: cell * 0.54, height: cell * 0.62))
                        context.fill(CGRect(x: tile.minX + cell * 0.13, y: tile.minY + cell * 0.67, width: cell * 0.74, height: cell * 0.19))
                    }
                }
            }
        }
        return try XCTUnwrap(context.makeImage())
    }
}
