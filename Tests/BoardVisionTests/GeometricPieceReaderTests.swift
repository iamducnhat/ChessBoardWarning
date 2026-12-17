import CoreGraphics
import XCTest
@testable import BoardVision

final class GeometricPieceReaderTests: XCTestCase {
    // Deliberately simple outlines. These boards never need a screenshot or a font.
    private func board(_ pieces: [Int: Character], gray: Bool = false) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 320, height: 320, bitsPerComponent: 8, bytesPerRow: 320 * 4,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: 0, y: 320)
        context.scaleBy(x: 1, y: -1)
        for index in 0..<64 {
            let row = index / 8, column = index % 8
            let value: CGFloat = (row + column).isMultiple(of: 2) ? 0.65 : 0.42
            context.saveGState()
            context.translateBy(x: CGFloat(column * 40), y: CGFloat(row * 40))
            context.setFillColor(red: gray ? value : value - 0.24, green: value, blue: value, alpha: 1)
            func rect(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
                context.fill(CGRect(x: x, y: y, width: width, height: height))
            }
            rect(0, 0, 40, 40)
            if let piece = pieces[index] {
                context.setFillColor(gray: piece.isUppercase ? 0.97 : 0.09, alpha: 1)
                switch piece.lowercased() {
                case "k":
                    rect(16, 4, 8, 31)
                    rect(6, 11, 28, 7)
                    rect(7, 30, 26, 5)
                case "p":
                    rect(14, 10, 12, 22)
                    rect(8, 29, 24, 6)
                case "r":
                    rect(8, 6, 24, 8)
                    rect(12, 12, 16, 18)
                    rect(7, 29, 26, 6)
                case "q":
                    for x in [8, 15, 22, 29] { rect(x, 5, 3, 8) }
                    rect(8, 12, 24, 5)
                    rect(13, 17, 14, 13)
                    rect(8, 30, 24, 5)
                case "b":
                    rect(15, 4, 10, 28)
                    rect(8, 29, 24, 6)
                case "n":
                    rect(6, 5, 16, 12)
                    rect(15, 10, 12, 23)
                    rect(7, 28, 26, 7)
                case "?":
                    rect(4, 4, 32, 32)
                default:
                    XCTFail("Unknown piece")
                }
            }
            context.restoreGState()
        }
        return try XCTUnwrap(context.makeImage())
    }

    func testReadsAllPiecesWithoutAnOpeningFrame() throws {
        let pieces: [Int: Character] = [1: "n", 3: "q", 4: "k", 5: "b", 7: "r", 11: "p",
                                       48: "P", 56: "R", 57: "N", 58: "B", 59: "Q", 60: "K"]
        let image = try board(pieces)
        let expected = String((0..<64).map { pieces[$0] ?? "." })
        XCTAssertEqual(GeometricPieceReader.position(in: image, whiteAtBottom: true), expected)
        XCTAssertEqual(GeometricPieceReader.position(in: image, whiteAtBottom: false), String(expected.reversed()))
        var reader = PieceReader()
        XCTAssertNil(reader.readCurrentPosition(image))
        XCTAssertEqual(reader.readCurrentPosition(image), expected)
    }

    func testRejectsUncertainSquaresAndUnsupportedColors() throws {
        let unclear = try board([4: "k", 30: "?", 60: "K"])
        XCTAssertNil(GeometricPieceReader.position(in: unclear, whiteAtBottom: true))
        let neutral = try board([4: "k", 60: "K"], gray: true)
        XCTAssertNil(GeometricPieceReader.position(in: neutral, whiteAtBottom: true))
    }

    func testRejectsImpossiblePositions() throws {
        let positions: [[Int: Character]] = [
            [:], [4: "k"], [4: "k", 24: "k", 60: "K"], [21: "k", 30: "K"],
            [4: "k", 60: "K", 63: "p"], [4: "k", 60: "K", 0: "P"]
        ]
        for pieces in positions {
            XCTAssertNil(GeometricPieceReader.position(in: try board(pieces), whiteAtBottom: true))
        }
    }
}
