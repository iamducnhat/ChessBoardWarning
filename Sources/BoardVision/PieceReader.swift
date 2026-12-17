import CoreGraphics
import Foundation
import ImageIO

/// Reads stable positions using a learned piece set or the bundled visual examples.
public struct PieceReader {
    private var templates: [TemplateKey: PieceTemplate] = [:]
    private var calibrationSide: Bool?
    private var lastPosition: String?
    private var stableReads = 0

    public init() {}

    /// Reads a board crop in top-left screen order and returns 64 FEN-ordered squares.
    /// Returns nil while the position is unclear or still changing.
    public mutating func read(_ board: CGImage, whiteAtBottom: Bool = true) -> String? {
        guard let image = BoardImage(board) else {
            resetPositionStability()
            return nil
        }

        if let calibrationSide, calibrationSide != whiteAtBottom {
            reset()
        }

        if image.isCleanStartingPosition(whiteAtBottom: whiteAtBottom) {
            guard let learned = PieceTemplate.learn(from: image, whiteAtBottom: whiteAtBottom) else {
                resetPositionStability()
                return nil
            }
            templates = learned
            calibrationSide = whiteAtBottom
            return stablePosition(image.startingFEN(whiteAtBottom: whiteAtBottom))
        }

        if templates.isEmpty { return nil }

        guard let position = image.readPosition(templates: templates, whiteAtBottom: whiteAtBottom) else {
            resetPositionStability()
            return nil
        }
        return stablePosition(position)
    }

    /// Checks the bundled templates first, then tries piece outlines if the game is already in progress.
    public mutating func readCurrentPosition(_ board: CGImage, whiteAtBottom: Bool = true) -> String? {
        guard let image = BoardImage(board) else {
            resetPositionStability()
            return nil
        }
        guard let position = image.bestPosition(whiteAtBottom: whiteAtBottom)
            ?? GeometricPieceReader.position(in: board, whiteAtBottom: whiteAtBottom) else {
            resetPositionStability()
            return nil
        }
        return stablePosition(position)
    }

    /// Clears learned shapes and the frame history before reading another board.
    public mutating func reset() {
        templates.removeAll(keepingCapacity: true)
        calibrationSide = nil
        resetPositionStability()
    }

    private mutating func stablePosition(_ position: String) -> String? {
        if position == lastPosition {
            stableReads += 1
        } else {
            lastPosition = position
            stableReads = 1
        }
        return stableReads >= 2 ? position : nil
    }

    private mutating func resetPositionStability() {
        lastPosition = nil
        stableReads = 0
    }
}

private struct TemplateKey: Hashable {
    let symbol: Character
    let parity: Int
}

private struct PieceTemplate {
    let shape: [Float]
    let tone: [Float]
    let toneWeight: Float

    static func learn(from image: BoardImage, whiteAtBottom: Bool) -> [TemplateKey: PieceTemplate]? {
        guard image.hasStartingOccupancy(whiteAtBottom: whiteAtBottom),
              image.isCleanStartingPosition(whiteAtBottom: whiteAtBottom)
        else { return nil }

        var examples: [TemplateKey: [SquareFeature]] = [:]
        for row in 0..<8 {
            for column in 0..<8 {
                guard let symbol = image.expectedStartPiece(row: row, column: column, whiteAtBottom: whiteAtBottom) else { continue }
                let key = TemplateKey(symbol: symbol, parity: (row + column) & 1)
                examples[key, default: []].append(image.features[row][column])
            }
        }

        return makeTemplates(from: examples)
    }

    private static func makeTemplates(
        from examples: [TemplateKey: [SquareFeature]]
    ) -> [TemplateKey: PieceTemplate]? {
        var result: [TemplateKey: PieceTemplate] = [:]
        for (key, samples) in examples {
            guard !samples.isEmpty else { continue }
            let count = Float(samples.count)
            let shape = samples[0].shape.indices.map { index in
                samples.reduce(Float.zero) { $0 + $1.shape[index] } / count
            }
            let tone = samples[0].tone.indices.map { index in
                samples.reduce(Float.zero) { $0 + $1.tone[index] } / count
            }
            result[key] = PieceTemplate(shape: shape, tone: tone, toneWeight: 0.42)
        }
        // The king and queen each occupy only one tile color in the initial
        // position. Their silhouette still identifies them after crossing colors.
        for symbol: Character in "KQkq" {
            for parity in 0...1 where result[TemplateKey(symbol: symbol, parity: parity)] == nil {
                guard let other = result[TemplateKey(symbol: symbol, parity: 1 - parity)] else { return nil }
                result[TemplateKey(symbol: symbol, parity: parity)] = other
            }
        }
        return result.count == 24 ? result : nil
    }

    func similarity(to feature: SquareFeature) -> Float {
        guard shape.count == feature.shape.count,
              tone.count == feature.tone.count else { return 0 }
        var intersection: Float = 0
        var predictedArea: Float = 0
        var actualArea: Float = 0
        var toneError: Float = 0
        for index in shape.indices {
            let expected = shape[index]
            let actual = feature.shape[index]
            intersection += min(expected, actual)
            predictedArea += expected
            actualArea += actual
            toneError += abs(tone[index] - feature.tone[index])
        }
        let denominator = predictedArea + actualArea
        guard denominator > 0 else { return 0 }
        let shapeScore = 2 * intersection / denominator
        let toneScore = 1 - min(1, toneError / (Float(feature.tone.count) * 1.2))
        return (1 - toneWeight) * shapeScore + toneWeight * toneScore
    }
}

private struct SquareFeature {
    let shape: [Float]
    let tone: [Float]
    let coverage: Float
    let neutralMask: [Float]
    let neutralGray: [Float]
    let neutralMass: Float
}

private struct PositionClassification {
    let placement: String
    let quality: Float
    let minimumMargin: Float
    let maximumDistance: Float
}

private struct PiecePrototype {
    let label: Character
    let neutralMask: [Float]
    let neutralGray: [Float]

    func distance(to feature: SquareFeature) -> Float {
        var intersection: Float = 0
        var maskError: Float = 0
        var grayError: Float = 0
        for index in neutralMask.indices {
            let expectedMask = neutralMask[index]
            let actualMask = feature.neutralMask[index]
            intersection += max(expectedMask, actualMask)
            maskError += abs(expectedMask - actualMask)
            grayError += abs(neutralGray[index] - feature.neutralGray[index])
        }
        guard intersection > 0 else { return .infinity }
        return (maskError + 0.62 * grayError) / intersection
    }
}

private struct PieceTemplateBank {
    let prototypes: [Character: [PiecePrototype]]

    init(_ samples: [PiecePrototype]) {
        prototypes = Dictionary(grouping: samples, by: \.label)
    }

    var labels: [Character] { prototypes.keys.sorted() }

    func distance(of label: Character, to feature: SquareFeature) -> Float? {
        prototypes[label]?.map { $0.distance(to: feature) }.min()
    }
}

private func squareName(row: Int, column: Int, whiteAtBottom: Bool) -> String {
    let screenIndex = row * 8 + column
    let boardIndex = whiteAtBottom ? screenIndex : 63 - screenIndex
    let file = UnicodeScalar(97 + boardIndex % 8)!
    let rank = UnicodeScalar(49 + (7 - boardIndex / 8))!
    return String(Character(file)) + String(Character(rank))
}

private enum ShippedPieceTemplates {
    private struct TrainingManifest: Decodable {
        struct Board: Decodable {
            let theme: String
            let image: String
            let placement: String
            let whiteAtBottom: Bool
            let excludedSquares: [String]
        }

        let boards: [Board]
    }

    static let banks: [PieceTemplateBank] = load()

    private static func load() -> [PieceTemplateBank] {
        guard let bundle = resourceBundle,
              let manifestURL = bundle.url(forResource: "PieceTemplateTraining", withExtension: "json"),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(TrainingManifest.self, from: data) else {
            return []
        }

        var themes: [String: [PiecePrototype]] = [:]
        var themeOrder = [String]()
        for board in manifest.boards {
            guard let imageURL = bundle.url(forResource: board.image, withExtension: "png"),
                  let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let image = BoardImage(cgImage) else {
                return []
            }
            if themes[board.theme] == nil { themeOrder.append(board.theme) }
            let pieces = Array(board.placement.utf8)
            guard pieces.count == 64 else { return [] }
            for row in 0..<8 {
                for column in 0..<8 {
                    let placementIndex = board.whiteAtBottom
                        ? row * 8 + column
                        : (7 - row) * 8 + (7 - column)
                    let label = Character(UnicodeScalar(pieces[placementIndex]))
                    guard label != "." else { continue }
                    let square = squareName(row: row, column: column, whiteAtBottom: board.whiteAtBottom)
                    guard !board.excludedSquares.contains(square) else { continue }
                    let feature = image.features[row][column]
                    guard feature.neutralMass >= 110 else { continue }
                    themes[board.theme, default: []].append(PiecePrototype(
                        label: label,
                        neutralMask: feature.neutralMask,
                        neutralGray: feature.neutralGray
                    ))
                }
            }
        }
        return themeOrder.compactMap { themes[$0] }.map(PieceTemplateBank.init)
    }

    private static var resourceBundle: Bundle? {
        if let resourceURL = Bundle.main.resourceURL?.appendingPathComponent(
            "ChessBoardMenu_BoardVision.bundle",
            isDirectory: true
        ), let bundle = Bundle(url: resourceURL) {
            return bundle
        }
        return Bundle.module
    }
}

private struct BoardImage {
    private static let side = 320
    private static let tile = 40
    private static let inset = 5
    private static let featureSide = tile - inset * 2
    private static let featureCount = featureSide * featureSide

    let features: [[SquareFeature]]
    private let backgrounds: [[RGB]]
    private let deltas: [[Float]]

    init?(_ source: CGImage) {
        var pixels = [UInt8](repeating: 0, count: Self.side * Self.side * 4)
        let rendered = pixels.withUnsafeMutableBytes { storage in
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: storage.baseAddress,
                    width: Self.side,
                    height: Self.side,
                    bitsPerComponent: 8,
                    bytesPerRow: Self.side * 4,
                    space: colorSpace,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return false
            }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
            return true
        }
        guard rendered else { return nil }

        func rgb(x: Int, y: Int) -> RGB {
            let i = (y * Self.side + x) * 4
            return RGB(red: Float(pixels[i]), green: Float(pixels[i + 1]), blue: Float(pixels[i + 2]))
        }

        var allFeatures = [[SquareFeature]]()
        var allBackgrounds = [[RGB]]()
        var allDeltas = [[Float]]()
        for row in 0..<8 {
            var rowFeatures = [SquareFeature]()
            var rowBackgrounds = [RGB]()
            var rowDeltas = [Float]()
            for column in 0..<8 {
                let x = column * Self.tile
                let y = row * Self.tile
                let patchCenters = [
                    (x + 6, y + 6), (x + 33, y + 6),
                    (x + 6, y + 33), (x + 33, y + 33)
                ]
                var cornerColors = [RGB]()
                for (cx, cy) in patchCenters {
                    for dy in -1...1 {
                        for dx in -1...1 {
                            cornerColors.append(rgb(x: cx + dx, y: cy + dy))
                        }
                    }
                }
                let background = RGB.median(cornerColors)
                let backgroundLuminance = background.luminance
                var shape = [Float]()
                var tone = [Float]()
                var neutralMask = [Float]()
                var neutralGray = [Float]()
                var activePixels = 0
                var neutralMass: Float = 0
                shape.reserveCapacity(Self.featureCount)
                tone.reserveCapacity(Self.featureCount)
                neutralMask.reserveCapacity(Self.featureCount)
                neutralGray.reserveCapacity(Self.featureCount)
                for py in (y + Self.inset)..<(y + Self.tile - Self.inset) {
                    for px in (x + Self.inset)..<(x + Self.tile - Self.inset) {
                        let pixel = rgb(x: px, y: py)
                        let luminance = pixel.luminance
                        let difference = luminance - backgroundLuminance
                        tone.append(max(-1, min(1, difference / 112)))
                        if abs(difference) >= 25 {
                            shape.append(1)
                            activePixels += 1
                        } else {
                            shape.append(0)
                        }

                        let channels = [pixel.red, pixel.green, pixel.blue]
                        let chroma = (channels.max()! - channels.min()!) / 255
                        let mask = max(0, min(1, (0.10 - chroma) / 0.055))
                        neutralMask.append(mask)
                        neutralGray.append(mask * (pixel.red + pixel.green + pixel.blue) / (3 * 255))
                        neutralMass += mask
                    }
                }
                let coverage = Float(activePixels) / Float(Self.featureCount)
                rowFeatures.append(SquareFeature(
                    shape: shape,
                    tone: tone,
                    coverage: coverage,
                    neutralMask: neutralMask,
                    neutralGray: neutralGray,
                    neutralMass: neutralMass
                ))
                rowBackgrounds.append(background)
                rowDeltas.append(Self.meanLuminance(pixels, x: x + 8, y: y + 8, width: 24, height: 24) - backgroundLuminance)
            }
            allFeatures.append(rowFeatures)
            allBackgrounds.append(rowBackgrounds)
            allDeltas.append(rowDeltas)
        }
        features = allFeatures
        backgrounds = allBackgrounds
        deltas = allDeltas
    }

    private static func meanLuminance(_ pixels: [UInt8], x: Int, y: Int, width: Int, height: Int) -> Float {
        var total: Float = 0
        for row in y..<(y + height) {
            for column in x..<(x + width) {
                let index = (row * side + column) * 4
                total += 0.2126 * Float(pixels[index]) + 0.7152 * Float(pixels[index + 1]) + 0.0722 * Float(pixels[index + 2])
            }
        }
        return total / Float(width * height)
    }

    func expectedStartPiece(row: Int, column: Int, whiteAtBottom: Bool) -> Character? {
        let screenIndex = whiteAtBottom ? row * 8 + column : (7 - row) * 8 + (7 - column)
        let symbols = Array("rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR")
        let symbol = symbols[screenIndex]
        return symbol == "." ? nil : symbol
    }

    func hasStartingOccupancy(whiteAtBottom: Bool) -> Bool {
        for row in 0..<8 {
            for column in 0..<8 {
                let expectedPiece = expectedStartPiece(row: row, column: column, whiteAtBottom: whiteAtBottom) != nil
                let coverage = features[row][column].coverage
                if expectedPiece && coverage < 0.20 { return false }
                if !expectedPiece && coverage >= 0.20 { return false }
            }
        }
        return true
    }

    func isCleanStartingPosition(whiteAtBottom: Bool) -> Bool {
        let occupancy = hasStartingOccupancy(whiteAtBottom: whiteAtBottom)
        let brightness = hasExpectedSideBrightness(whiteAtBottom: whiteAtBottom)
        let clean = noMoveDotsOrHighlights
        guard occupancy, brightness, clean else { return false }
        return true
    }

    private var noMoveDotsOrHighlights: Bool {
        for row in 0..<8 {
            for column in 0..<8 {
                let coverage = features[row][column].coverage
                if coverage > 0.025 && coverage < 0.20 { return false }
            }
        }
        let tolerance: Float = 64
        for parity in 0...1 {
            let palette = backgrounds.enumerated().flatMap { row, cells in
                cells.enumerated().compactMap { column, color in
                    (row + column) & 1 == parity ? color : nil
                }
            }
            let center = RGB.median(palette)
            for row in 0..<8 {
                for column in 0..<8 where (row + column) & 1 == parity {
                    if backgrounds[row][column].distance(to: center) > tolerance { return false }
                }
            }
        }
        return true
    }

    private func hasExpectedSideBrightness(whiteAtBottom: Bool) -> Bool {
        let whiteRows = whiteAtBottom ? [6, 7] : [0, 1]
        let blackRows = whiteAtBottom ? [0, 1] : [6, 7]
        let whiteValues = whiteRows.flatMap { deltas[$0] }
        let blackValues = blackRows.flatMap { deltas[$0] }
        let whiteMean = whiteValues.reduce(0, +) / Float(whiteValues.count)
        let blackMean = blackValues.reduce(0, +) / Float(blackValues.count)
        return whiteMean > blackMean + 12
    }

    func startingFEN(whiteAtBottom: Bool) -> String {
        _ = whiteAtBottom
        return "rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR"
    }

    func readPosition(templates: [TemplateKey: PieceTemplate], whiteAtBottom: Bool) -> String? {
        var result = [Character](repeating: ".", count: 64)
        for row in 0..<8 {
            for column in 0..<8 {
                let feature = features[row][column]
                let squareIndex = whiteAtBottom ? row * 8 + column : (7 - row) * 8 + (7 - column)
                if feature.coverage < 0.20 {
                    // Legal move dots and light move highlights sit below a piece's
                    // silhouette threshold and leave the square empty.
                    result[squareIndex] = "."
                    continue
                }
                let parity = (row + column) & 1
                var ranking: [(Character, Float)] = []
                for symbol: Character in "KQRBNPkqrbnp" {
                    guard let template = templates[TemplateKey(symbol: symbol, parity: parity)] else { continue }
                    ranking.append((symbol, template.similarity(to: feature)))
                }
                ranking.sort { $0.1 > $1.1 }
                guard ranking.count > 1,
                      ranking[0].1 >= 0.61,
                      ranking[0].1 - ranking[1].1 >= 0.035
                else { return nil }
                result[squareIndex] = ranking[0].0
            }
        }
        return String(result)
    }

    func bestPosition(whiteAtBottom: Bool) -> String? {
        let candidates = ShippedPieceTemplates.banks.compactMap {
            classifyPosition(using: $0, whiteAtBottom: whiteAtBottom)
        }.sorted { $0.quality < $1.quality }
        guard let best = candidates.first,
              best.quality <= 0.16,
              best.minimumMargin >= 0.12,
              best.maximumDistance <= 0.22,
              isCredible(best.placement) else { return nil }
        if candidates.count > 1,
           candidates[1].placement != best.placement,
           candidates[1].quality - best.quality < 0.08 {
            return nil
        }
        return best.placement
    }

    private func classifyPosition(
        using bank: PieceTemplateBank,
        whiteAtBottom: Bool
    ) -> PositionClassification? {
        var placement = [Character](repeating: ".", count: 64)
        var totalDistance: Float = 0
        var minimumMargin = Float.infinity
        var maximumDistance: Float = 0
        var recognizedPieces = 0

        for row in 0..<8 {
            for column in 0..<8 {
                let feature = features[row][column]
                guard feature.neutralMass >= 110 else { continue }
                let ranking = bank.labels.compactMap { label -> (Character, Float)? in
                    guard let distance = bank.distance(of: label, to: feature) else { return nil }
                    return (label, distance)
                }.sorted { $0.1 < $1.1 }
                guard ranking.count >= 2 else { return nil }
                let distance = ranking[0].1
                let margin = ranking[1].1 - distance
                guard distance <= 0.22, margin >= 0.12 else { return nil }

                let index = whiteAtBottom
                    ? row * 8 + column
                    : (7 - row) * 8 + (7 - column)
                placement[index] = ranking[0].0
                totalDistance += distance
                minimumMargin = min(minimumMargin, margin)
                maximumDistance = max(maximumDistance, distance)
                recognizedPieces += 1
            }
        }

        guard recognizedPieces > 0 else { return nil }
        return PositionClassification(
            placement: String(placement),
            quality: totalDistance / Float(recognizedPieces),
            minimumMargin: minimumMargin,
            maximumDistance: maximumDistance
        )
    }

    private func isCredible(_ placement: String) -> Bool {
        let pieces = Array(placement)
        guard pieces.count == 64,
              pieces.filter({ $0 == "K" }).count == 1,
              pieces.filter({ $0 == "k" }).count == 1 else { return false }

        let whiteCount = pieces.filter { $0.isUppercase }.count
        let blackCount = pieces.filter { $0.isLowercase }.count
        guard whiteCount <= 16, blackCount <= 16 else { return false }
        guard !pieces[0..<8].contains("P"), !pieces[56..<64].contains("p") else { return false }
        return true
    }
}

private struct RGB {
    let red: Float
    let green: Float
    let blue: Float

    var luminance: Float {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    func distance(to other: RGB) -> Float {
        abs(red - other.red) + abs(green - other.green) + abs(blue - other.blue)
    }

    static func median(_ colors: [RGB]) -> RGB {
        RGB(
            red: colors.map(\.red).sorted()[colors.count / 2],
            green: colors.map(\.green).sorted()[colors.count / 2],
            blue: colors.map(\.blue).sorted()[colors.count / 2]
        )
    }
}
