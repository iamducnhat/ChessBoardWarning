import Foundation
import ImageIO
import XCTest
@testable import BoardVision

final class BoardMarksTests: XCTestCase {
    func testInfersSideAndOccupantsFromTheWalnutBoard() throws {
        let board = try walnutBoard()
        let marks = try XCTUnwrap(BoardMarks(board))

        XCTAssertEqual(marks.inferredWhiteAtBottom, true)
        XCTAssertEqual(marks.occupant(at: "f3", whiteAtBottom: true), .white)
        XCTAssertEqual(marks.occupant(at: "e4", whiteAtBottom: true), .black)
        XCTAssertEqual(marks.occupant(at: "a3", whiteAtBottom: true), .empty)
        XCTAssertEqual(marks.occupant(at: "i3", whiteAtBottom: true), .unknown)
    }

    func testInfersBlackAtBottomAfterBoardIsRotated() throws {
        let original = try walnutBoard()
        let rotated = try XCTUnwrap(rotated180(original))
        let marks = try XCTUnwrap(BoardMarks(rotated))

        XCTAssertEqual(marks.inferredWhiteAtBottom, false)
        XCTAssertEqual(marks.occupant(at: "f3", whiteAtBottom: false), .white)
        XCTAssertEqual(marks.occupant(at: "e4", whiteAtBottom: false), .black)
    }

    private func walnutBoard() throws -> CGImage {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Fixtures/Walnut", isDirectory: true)
        let url = directory.appendingPathComponent("selected-f3.png").standardizedFileURL
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func rotated180(_ image: CGImage) -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.translateBy(x: bounds.maxX, y: bounds.maxY)
        context.rotate(by: .pi)
        context.draw(image, in: bounds)
        return context.makeImage()
    }
}
