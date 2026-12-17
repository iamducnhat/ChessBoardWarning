import Foundation
import ImageIO
import XCTest
@testable import BoardVision

final class PieceReaderTests: XCTestCase {
    func testReadsTheClassicMoveSequenceWithSelectionOverlays() throws {
        let frames = try interactionFrames()
        var reader = PieceReader()
        let expected = [
            "rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR",
            "rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR",
            "rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR",
            "rnbqkbnrpppppppp....................P...........PPPP.PPPRNBQKBNR",
            "rnbqkbnrpppp.ppp............p.......P...........PPPP.PPPRNBQKBNR",
            "rnbqkbnrpppp.ppp............p..Q....P...........PPPP.PPPRNB.KBNR",
            "r.bqkbnrpppp.ppp..n.........p..Q....P...........PPPP.PPPRNB.KBNR",
            "r.bqkbnrpppp.ppp..n.........p..Q....P...........PPPP.PPPRNB.KBNR",
            "r.bqkbnrpppp.ppp..n.........p..Q....P...........PPPP.PPPRNB.KBNR",
            "r.bqkbnrpppp.ppp..n.........p..Q....P...........PPPP.PPPRNB.KBNR"
        ]

        let selections = [1: "e2", 7: "h5", 8: "h5"]
        for (index, pair) in zip(frames, expected).enumerated() {
            let (frame, placement) = pair
            XCTAssertEqual(BoardMarks(frame)?.selectedSquare(whiteAtBottom: true, placement: placement, legalMoves: []), selections[index])
            // The reader waits for the same placement on a second capture to
            // ignore animation frames and transient move feedback.
            _ = reader.read(frame, whiteAtBottom: true)
            XCTAssertEqual(reader.read(frame, whiteAtBottom: true), placement)
        }
    }

    func testDoesNotLearnTheOpeningWithTheWrongBoardOrientation() throws {
        let opening = try interactionFrames()[0]
        var reader = PieceReader()
        _ = reader.read(opening, whiteAtBottom: false)
        XCTAssertNil(reader.read(opening, whiteAtBottom: false))
    }

    func testReadsUncalibratedPositionsAcrossShippedPieceSets() throws {
        let woodDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/Walnut", isDirectory: true)
        let wood = try image(named: "selected-f3.png", in: woodDirectory)
        let woodPosition = "rnbqkb.rpppp.ppp............p......Pn........P..PPP...PPRNBQKBNR"
        var woodReader = PieceReader()
        XCTAssertNil(woodReader.readCurrentPosition(wood, whiteAtBottom: true))
        XCTAssertEqual(woodReader.readCurrentPosition(wood, whiteAtBottom: true), woodPosition)

        let frames = try interactionFrames()
        let classic = frames[6]
        let classicPosition = "r.bqkbnrpppp.ppp..n.........p..Q....P...........PPPP.PPPRNB.KBNR"
        var classicReader = PieceReader()
        XCTAssertNil(classicReader.readCurrentPosition(classic, whiteAtBottom: true))
        XCTAssertEqual(classicReader.readCurrentPosition(classic, whiteAtBottom: true), classicPosition)

        let secondClassicPosition = "rnbqkbnrpppp.ppp............p..Q....P...........PPPP.PPPRNB.KBNR"
        var secondClassicReader = PieceReader()
        XCTAssertNil(secondClassicReader.readCurrentPosition(frames[5], whiteAtBottom: true))
        XCTAssertEqual(
            secondClassicReader.readCurrentPosition(frames[5], whiteAtBottom: true),
            secondClassicPosition
        )
    }

    func testReadsUncalibratedRotatedPositionWithBlackAtBottom() throws {
        let board = try interactionFrames()[6]
        let rotated = try flipBoardKeepingPieceUpright(board)
        let expected = "r.bqkbnrpppp.ppp..n.........p..Q....P...........PPPP.PPPRNB.KBNR"
        var reader = PieceReader()
        XCTAssertNil(reader.readCurrentPosition(rotated, whiteAtBottom: false))
        XCTAssertEqual(reader.readCurrentPosition(rotated, whiteAtBottom: false), expected)
    }

    func testFindsSelectedPawnWhenWalnutLastMoveUsesTheSameHighlightColor() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/Walnut", isDirectory: true)
        let url = directory.appendingPathComponent("selected-f3.png")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let board = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let placement = "rnbqkb.rpppp.ppp............p......Pn........P..PPP...PPRNBQKBNR"

        // The tan last-move squares e7 and e5 share a color with the selected
        // pawn on f3. Only f3 is a legal source for the visible f3-f4 move.
        XCTAssertEqual(
            BoardMarks(board)?.selectedSquare(
                whiteAtBottom: true,
                placement: placement,
                legalMoves: ["f3f4", "d4d5"]
            ),
            "f3"
        )

        // Before the game is synchronized, the f4 move dot is enough to find
        // the selected source without misreading the opponent's last move.
        XCTAssertEqual(
            BoardMarks(board)?.selectedSquare(
                whiteAtBottom: true,
                placement: nil,
                legalMoves: []
            ),
            "f3"
        )

        // Treating e5 as the source for Black's move must not make it look
        // selected when the visible legal destination is f4 instead.
        var withoutF3 = Array(placement.utf8)
        withoutF3[45] = 46
        XCTAssertNil(
            BoardMarks(board)?.selectedSquare(
                whiteAtBottom: true,
                placement: String(decoding: withoutF3, as: UTF8.self),
                legalMoves: ["e5e4"]
            )
        )

        // With the opposite orientation, the apparent source is not a legal
        // source for the supplied position and must not be reported.
        XCTAssertNil(
            BoardMarks(board)?.selectedSquare(
                whiteAtBottom: false,
                placement: placement,
                legalMoves: ["f3f4"]
            )
        )

        let lastMoveOnlyURL = directory.appendingPathComponent("last-move-only.png")
        let lastMoveOnlySource = try XCTUnwrap(CGImageSourceCreateWithURL(lastMoveOnlyURL as CFURL, nil))
        let lastMoveOnly = try XCTUnwrap(CGImageSourceCreateImageAtIndex(lastMoveOnlySource, 0, nil))
        XCTAssertNil(BoardMarks(lastMoveOnly)?.selectedSquare(
            whiteAtBottom: true,
            placement: nil,
            legalMoves: []
        ))
    }

    private func interactionFrames() throws -> [CGImage] {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/Classic", isDirectory: true)

        let names = [
            "00-start.png", "01-e2-hover-e4.png", "02-deselected.png",
            "03-after-e4.png", "04-after-e5.png", "05-after-qh5.png",
            "06-after-nc6.png", "07-h5-hover-e5.png", "08-h5-hover-f3.png",
            "09-deselected.png"
        ]
        return try names.map { try image(named: $0, in: directory) }
    }

    func testReadsGeneratedMidgamesWithEitherSideAtTheBottom() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/Midgame", isDirectory: true)
        let cases = [
            ("free-queen", true, "....k..r.....Rp.p....p.p.N........p...bb.....N.PP.P..Q......KB.R"),
            ("mate-in-one", false, ".nbq...rppp..pp..........N..kr...B....K...N.....PP.P.PPP.R......"),
            ("move-17", true, ".n..kb.rp....ppp....q.......p.B.....P...........PPP..PPP..KR....")
        ]
        for (name, whiteAtBottom, expected) in cases {
            let board = try image(named: name + ".png", in: directory)
            var reader = PieceReader()
            XCTAssertNil(reader.readCurrentPosition(board, whiteAtBottom: whiteAtBottom))
            XCTAssertEqual(reader.readCurrentPosition(board, whiteAtBottom: whiteAtBottom), expected, name)
        }
    }

    private func image(named name: String, in directory: URL) throws -> CGImage {
        let url = directory.appendingPathComponent(name)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func flipBoardKeepingPieceUpright(_ image: CGImage) throws -> CGImage {
        let width = image.width
        let height = image.height
        guard width == height, width.isMultiple(of: 8) else {
            throw XCTSkip("The test board must have eight equal square rows and columns.")
        }
        var sourcePixels = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = sourcePixels.withUnsafeMutableBytes { bytes in
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: bytes.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { throw XCTSkip("Could not render a flipped test board.") }

        var flippedPixels = [UInt8](repeating: 0, count: sourcePixels.count)
        let tile = width / 8
        for row in 0..<8 {
            for column in 0..<8 {
                let sourceRow = 7 - row
                let sourceColumn = 7 - column
                for y in 0..<tile {
                    let sourceOffset = ((sourceRow * tile + y) * width + sourceColumn * tile) * 4
                    let destinationOffset = ((row * tile + y) * width + column * tile) * 4
                    let byteCount = tile * 4
                    flippedPixels[destinationOffset..<(destinationOffset + byteCount)] =
                        sourcePixels[sourceOffset..<(sourceOffset + byteCount)]
                }
            }
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(flippedPixels) as CFData),
              let flipped = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else { throw XCTSkip("Could not create a rotated test image.") }
        return flipped
    }
}
