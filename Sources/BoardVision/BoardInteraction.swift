import CoreGraphics
import Foundation
import Vision

public enum BoardOccupant: Equatable, Sendable {
    case white
    case black
    case empty
    case unknown
}

public enum BoardCoordinates {
    public static func square(at point: CGPoint, in frame: CGRect, whiteAtBottom: Bool) -> String? {
        guard frame.width > 0, frame.height > 0, point.x >= frame.minX, point.x < frame.maxX,
            point.y >= frame.minY, point.y < frame.maxY else { return nil }
        let file = min(7, Int((point.x - frame.minX) * 8 / frame.width))
        let rank = min(7, Int((point.y - frame.minY) * 8 / frame.height))
        return name(screenIndex: (7 - rank) * 8 + file, whiteAtBottom: whiteAtBottom)
    }

    static func name(screenIndex: Int, whiteAtBottom: Bool) -> String {
        let index = whiteAtBottom ? screenIndex : 63 - screenIndex
        return String(UnicodeScalar(97 + index % 8)!) + String(8 - index / 8)
    }
}

private struct ColorSample: Sendable {
    let r: Int, g: Int, b: Int

    func distance(_ other: Self) -> Int {
        max(abs(r - other.r), abs(g - other.g), abs(b - other.b))
    }

    static func median(_ values: [Self]) -> Self {
        let m = values.count / 2
        return Self(r: values.map(\.r).sorted()[m], g: values.map(\.g).sorted()[m], b: values.map(\.b).sorted()[m])
    }

    // A green selection overlay with CSS rgba(20, 85, 30, 0.5).
    var greenSelection: Self {
        Self(r: (r + 20) / 2, g: (g + 85) / 2, b: (b + 30) / 2)
    }
}

/// Reads square fills and legal-move dots independently of the system pointer.
public struct BoardMarks: Sendable {
    private struct Tile: Sendable {
        let fill: ColorSample
        let hasDot: Bool
        let hasPiece: Bool
        let pieceTone: Int
    }
    private let tiles: [Tile]
    private let backgrounds: [ColorSample]

    /// Inferred from piece distribution, then printed rank labels when needed.
    public let inferredWhiteAtBottom: Bool?

    public init?(_ board: CGImage) {
        let side = 256, cell = 32
        var data = [UInt8](repeating: 0, count: side * side * 4)
        let ok = data.withUnsafeMutableBytes { ptr in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(data: ptr.baseAddress, width: side, height: side, bitsPerComponent: 8,
                    bytesPerRow: side * 4, space: space, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(board, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard ok else { return nil }
        var tiles = [Tile]()
        var colors = [[ColorSample]](repeating: [], count: 2)
        for i in 0..<64 {
            let ox = (i % 8) * cell, oy = (i / 8) * cell
            func pixel(_ x: Int, _ y: Int) -> ColorSample {
                let k = ((oy + y) * side + ox + x) * 4
                return ColorSample(r: Int(data[k]), g: Int(data[k + 1]), b: Int(data[k + 2]))
            }
            let fill = ColorSample.median([(3,5),(3,12),(3,20),(28,5),(28,13),(28,21),(11,3),(21,3)].map(pixel))
            let inside = [(16,16),(14,16),(18,16),(16,14),(16,18)].map(pixel)
            let outside = [(7,16),(24,16),(16,7),(16,24)].map(pixel)
            let center = inside[0]
            let dot = center.distance(fill) >= 16 && inside.allSatisfy { $0.distance(center) <= 10 }
                && outside.allSatisfy { $0.distance(fill) <= 14 }
            var ink = 0
            var pieceTones = [Int]()
            for y in stride(from: 6, through: 26, by: 4) {
                for x in stride(from: 7, through: 25, by: 3) {
                    let sample = pixel(x, y)
                    guard sample.distance(fill) > 38 else { continue }
                    ink += 1
                    pieceTones.append((sample.r * 2126 + sample.g * 7152 + sample.b * 722) / 10_000)
                }
            }
            let pieceTone = pieceTones.isEmpty ? 0 : pieceTones.sorted()[pieceTones.count / 2]
            tiles.append(Tile(fill: fill, hasDot: dot, hasPiece: ink >= 8 && !dot, pieceTone: pieceTone))
            colors[(i / 8 + i % 8) % 2].append(fill)
        }
        self.tiles = tiles
        backgrounds = colors.map(ColorSample.median)

        let pieceCount = tiles.filter(\.hasPiece).count
        let inferredFromPieces = Self.orientationFromPieces(tiles)
        let inferredFromLabels = pieceCount < 12
            ? Self.orientationFromRankLabels(data, image: board)
            : nil
        inferredWhiteAtBottom = inferredFromLabels ?? inferredFromPieces
            ?? Self.orientationFromRankLabels(data, image: board)
    }

    /// Returns the piece occupying an algebraic square when its silhouette and color are clear.
    public func occupant(at square: String, whiteAtBottom: Bool) -> BoardOccupant {
        let characters = Array(square.utf8)
        guard characters.count == 2,
              (97...104).contains(characters[0]),
              (49...56).contains(characters[1]) else { return .unknown }

        let algebraicIndex = (8 - Int(characters[1] - 48)) * 8 + Int(characters[0] - 97)
        let screenIndex = whiteAtBottom ? algebraicIndex : 63 - algebraicIndex
        let tile = tiles[screenIndex]
        if tile.hasDot { return .unknown }
        guard tile.hasPiece else { return .empty }
        let tones = tiles.filter(\.hasPiece).map(\.pieceTone)
        guard let split = Self.pieceToneSplit(tones), abs(tile.pieceTone - split) >= 12 else { return .unknown }
        return tile.pieceTone > split ? .white : .black
    }

    /// A known selected tint or a unique highlighted legal source with matching move dots.
    /// Legal last-move fills alone cannot identify a selected piece.
    public func selectedSquare(whiteAtBottom: Bool, placement: String?, legalMoves: [String]) -> String? {
        let pieces = Array((placement ?? "").utf8)
        let known = pieces.count == 64
        var knownStyle = [String]()
        var generic = [String]()
        var highlightedPieces = [(square: String, tile: Tile)]()
        var dots = Set<String>()
        let moves = Dictionary(grouping: legalMoves, by: { String($0.prefix(2)) })
        for (i, tile) in tiles.enumerated() {
            let name = BoardCoordinates.name(screenIndex: i, whiteAtBottom: whiteAtBottom)
            let index = whiteAtBottom ? i : 63 - i
            if tile.hasDot && (!known || pieces[index] == 46) { dots.insert(name) }
            guard tile.hasPiece, !known || pieces[index] != 46 else { continue }
            let base = backgrounds[(i / 8 + i % 8) % 2]
            guard tile.fill.distance(base) > 18 else { continue }
            highlightedPieces.append((name, tile))
            if tile.fill.distance(base.greenSelection) <= 11 { knownStyle.append(name) }
            if moves[name] != nil { generic.append(name) }
        }
        if knownStyle.count == 1 { return knownStyle.first }
        guard !dots.isEmpty else { return nil }
        if !known, legalMoves.isEmpty {
            let pieceTones = tiles.filter(\.hasPiece).map(\.pieceTone)
            guard Self.matchesBoardOrientation(tiles, whiteAtBottom: whiteAtBottom),
                  let toneSplit = Self.pieceToneSplit(pieceTones) else { return nil }
            let candidates = highlightedPieces.filter { candidate in
                let isLightPiece = candidate.tile.pieceTone > toneSplit
                guard isLightPiece == whiteAtBottom else { return false }
                return dots.allSatisfy { Self.couldReach(from: candidate.square, to: $0) }
            }
            return candidates.count == 1 ? candidates[0].square : nil
        }
        let consistent = generic.filter { name in
            let destinations = Set((moves[name] ?? []).map { String($0.dropFirst(2).prefix(2)) })
            return dots.isSubset(of: destinations)
        }
        return consistent.count == 1 ? consistent[0] : nil
    }

    private static func pieceToneSplit(_ tones: [Int]) -> Int? {
        guard tones.count >= 4 else { return nil }
        let sorted = tones.sorted()
        let gaps = sorted.indices.dropFirst().map { index in
            (size: sorted[index] - sorted[index - 1], split: (sorted[index] + sorted[index - 1]) / 2)
        }
        guard let largest = gaps.max(by: { $0.size < $1.size }), largest.size >= 28 else { return nil }
        return largest.split
    }

    private static func orientationFromPieces(_ tiles: [Tile]) -> Bool? {
        let tones = tiles.filter(\.hasPiece).map(\.pieceTone)
        guard let split = pieceToneSplit(tones) else { return nil }

        var whiteRanks = [Int]()
        var blackRanks = [Int]()
        for (index, tile) in tiles.enumerated() where tile.hasPiece {
            let rankFromTop = index / 8
            if tile.pieceTone > split {
                whiteRanks.append(rankFromTop)
            } else {
                blackRanks.append(rankFromTop)
            }
        }

        guard let whiteMean = whiteRanks.average,
              let blackMean = blackRanks.average else { return nil }
        let separation = whiteMean - blackMean
        guard abs(separation) >= 1.5 else { return nil }
        return separation > 0
    }

    private static func orientationFromRankLabels(_ pixels: [UInt8], image: CGImage) -> Bool? {
        guard let key = rankLabelFingerprint(pixels, width: 256) else { return nil }
        if let cached = OrientationCache.value(for: key) {
            switch cached {
            case .whiteAtBottom(let value): return value
            case .unavailable: return nil
            }
        }

        let cropWidth = max(1, image.width / 10)
        guard let crop = image.cropping(to: CGRect(x: 0, y: 0, width: cropWidth, height: image.height)) else {
            OrientationCache.store(.unavailable, for: key)
            return nil
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.customWords = (1...8).map(String.init)

        let recognizedRanks: [(rank: Double, height: Double)]
        do {
            try VNImageRequestHandler(cgImage: crop).perform([request])
            recognizedRanks = (request.results ?? []).compactMap { observation in
                guard let text = observation.topCandidates(1).first?.string,
                      text.count == 1,
                      let digit = Int(text), (1...8).contains(digit),
                      observation.boundingBox.midX < 0.45 else { return nil }
                return (Double(digit), observation.boundingBox.midY)
            }
        } catch {
            OrientationCache.store(.unavailable, for: key)
            return nil
        }

        guard recognizedRanks.count >= 4 else {
            OrientationCache.store(.unavailable, for: key)
            return nil
        }
        let meanRank = recognizedRanks.map(\.rank).reduce(0, +) / Double(recognizedRanks.count)
        let meanHeight = recognizedRanks.map(\.height).reduce(0, +) / Double(recognizedRanks.count)
        let covariance = recognizedRanks.reduce(0.0) {
            $0 + ($1.rank - meanRank) * ($1.height - meanHeight)
        }
        let rankVariance = recognizedRanks.reduce(0.0) { $0 + pow($1.rank - meanRank, 2) }
        guard rankVariance > 0 else {
            OrientationCache.store(.unavailable, for: key)
            return nil
        }
        let slope = covariance / rankVariance
        let residual = recognizedRanks.reduce(0.0) {
            let predictedHeight = meanHeight + ($1.rank - meanRank) * slope
            return $0 + pow($1.height - predictedHeight, 2)
        } / Double(recognizedRanks.count)
        guard abs(slope) >= 0.08, residual <= 0.012 else {
            OrientationCache.store(.unavailable, for: key)
            return nil
        }
        let whiteAtBottom = slope > 0
        OrientationCache.store(.whiteAtBottom(whiteAtBottom), for: key)
        return whiteAtBottom
    }

    private static func rankLabelFingerprint(_ pixels: [UInt8], width: Int) -> UInt64? {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for rank in 0..<8 {
            for y in (rank * 32 + 3)..<(rank * 32 + 15) {
                for x in 0..<8 {
                    let offset = (y * width + x) * 4
                    for channel in 0..<3 {
                        hash ^= UInt64(pixels[offset + channel])
                        hash &*= 1_099_511_628_211
                    }
                }
            }
        }
        return hash == 0 ? nil : hash
    }

    private static func matchesBoardOrientation(_ tiles: [Tile], whiteAtBottom: Bool) -> Bool {
        let top = tiles.enumerated().compactMap { index, tile in index < 16 && tile.hasPiece ? tile.pieceTone : nil }
        let bottom = tiles.enumerated().compactMap { index, tile in index >= 48 && tile.hasPiece ? tile.pieceTone : nil }
        guard top.count >= 4, bottom.count >= 4 else { return false }
        let topTone = top.sorted()[top.count / 2]
        let bottomTone = bottom.sorted()[bottom.count / 2]
        return whiteAtBottom ? bottomTone > topTone + 24 : topTone > bottomTone + 24
    }

    private static func couldReach(from source: String, to target: String) -> Bool {
        let sourceBytes = Array(source.utf8)
        let targetBytes = Array(target.utf8)
        guard sourceBytes.count == 2, targetBytes.count == 2 else { return false }
        let fileDistance = abs(Int(sourceBytes[0]) - Int(targetBytes[0]))
        let rankDistance = abs(Int(sourceBytes[1]) - Int(targetBytes[1]))
        return fileDistance == 0 || rankDistance == 0 || fileDistance == rankDistance
            || (fileDistance == 1 && rankDistance == 2)
            || (fileDistance == 2 && rankDistance == 1)
    }
}

private extension Array where Element == Int {
    var average: Double? {
        guard !isEmpty else { return nil }
        return Double(reduce(0, +)) / Double(count)
    }
}

private enum OrientationCache {
    enum Value {
        case whiteAtBottom(Bool)
        case unavailable
    }

    private static let lock = NSLock()
    private static var values = [UInt64: Value]()

    static func value(for key: UInt64) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return values[key]
    }

    static func store(_ value: Value, for key: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        values[key] = value
        if values.count > 32, let oldest = values.keys.first(where: { $0 != key }) {
            values.removeValue(forKey: oldest)
        }
    }
}
