import CoreGraphics

/// Identifies upright black and white pieces by their outlines on a colored board.
enum GeometricPieceReader {
    private static let tile = 40
    private static let side = tile * 8

    static func position(in source: CGImage, whiteAtBottom: Bool) -> String? {
        guard let pixels = rasterize(source) else { return nil }
        var result = [Character](repeating: ".", count: 64)

        for row in 0..<8 {
            for column in 0..<8 {
                let square = Square(pixels: pixels, row: row, column: column)
                // A neutral board or an set with colored pieces needs the template
                // reader. Treat it as unsupported here.
                guard square.backgroundChroma >= 28 else { return nil }
                switch square.read() {
                case .empty:
                    continue
                case .unknown:
                    return nil
                case .piece(let symbol):
                    let index = whiteAtBottom
                        ? row * 8 + column
                        : (7 - row) * 8 + (7 - column)
                    result[index] = symbol
                }
            }
        }

        guard result.filter({ $0 == "K" }).count == 1,
              result.filter({ $0 == "k" }).count == 1,
              result.filter({ $0.isUppercase }).count <= 16,
              result.filter({ $0.isLowercase }).count <= 16,
              result.filter({ $0 == "P" }).count <= 8,
              result.filter({ $0 == "p" }).count <= 8,
              let whiteKing = result.firstIndex(of: "K"),
              let blackKing = result.firstIndex(of: "k") else { return nil }
        for rank in [0..<8, 56..<64] where result[rank].contains("P") || result[rank].contains("p") {
            return nil
        }
        guard max(abs(whiteKing / 8 - blackKing / 8), abs(whiteKing % 8 - blackKing % 8)) > 1 else {
            return nil
        }
        return String(result)
    }

    private static func rasterize(_ source: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let rendered = pixels.withUnsafeMutableBytes { storage -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: storage.baseAddress, width: side, height: side,
                    bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                        CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return rendered ? pixels : nil
    }

    private enum Reading {
        case empty
        case unknown
        case piece(Character)
    }

    private struct Square {
        let pixels: [UInt8]
        let row: Int
        let column: Int

        private func rgb(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
            let i = ((row * tile + y) * side + column * tile + x) * 4
            return (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
        }

        private func chroma(_ color: (r: Int, g: Int, b: Int)) -> Int {
            max(color.r, color.g, color.b) - min(color.r, color.g, color.b)
        }

        private var background: (r: Int, g: Int, b: Int) {
            var red = [Int](), green = [Int](), blue = [Int]()
            func sample(_ x: Int, _ y: Int) {
                let c = rgb(x, y)
                red.append(c.r); green.append(c.g); blue.append(c.b)
            }
            for i in 5..<35 {
                sample(i, 2); sample(i, 37); sample(2, i); sample(37, i)
            }
            let middle = red.count / 2
            return (red.sorted()[middle], green.sorted()[middle], blue.sorted()[middle])
        }

        var backgroundChroma: Int { chroma(background) }

        private func emptyOrUnknown() -> Reading {
            // A colored or poorly rendered piece can lack a neutral silhouette.
            // Reject a large contrasting object instead of silently calling it empty.
            let base = background
            var contrasting = 0
            for y in 5..<35 {
                for x in 5..<35 {
                    let c = rgb(x, y)
                    let dr = c.r - base.r, dg = c.g - base.g, db = c.b - base.b
                    if dr * dr + dg * dg + db * db > 45 * 45 { contrasting += 1 }
                }
            }
            return contrasting >= 180 ? .unknown : .empty
        }

        func read() -> Reading {
            var mask = [Bool](repeating: false, count: tile * tile)
            for y in 3..<37 {
                for x in 3..<37 {
                    mask[y * tile + x] = chroma(rgb(x, y)) < 25
                }
            }
            let components = connectedComponents(mask)
            guard let largest = components.first else { return emptyOrUnknown() }
            guard largest.count >= 26 else { return emptyOrUnknown() }
            let xs = largest.map { $0 % tile }
            let ys = largest.map { $0 / tile }
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { return .unknown }
            let left = minX - 2, right = maxX + 2, top = minY - 2, bottom = maxY + 2
            var silhouette = [Bool](repeating: false, count: tile * tile)
            for (index, component) in components.enumerated() {
                if index == 0 || (component.count >= 3 && component.allSatisfy({
                    let x = $0 % tile, y = $0 / tile
                    return x >= left && x <= right && y >= top && y <= bottom
                })) {
                    for pixel in component { silhouette[pixel] = true }
                }
            }
            fillHoles(&silhouette)

            var minSX = tile, maxSX = -1, minSY = tile, maxSY = -1, count = 0
            var neutralCount = 0, neutralBrightness = 0
            for y in 0..<tile {
                for x in 0..<tile where silhouette[y * tile + x] {
                    minSX = min(minSX, x); maxSX = max(maxSX, x)
                    minSY = min(minSY, y); maxSY = max(maxSY, y)
                    count += 1
                    let c = rgb(x, y)
                    if chroma(c) < 25 {
                        neutralCount += 1
                        neutralBrightness += (c.r + c.g + c.b) / 3
                    }
                }
            }
            guard count > 0 else { return emptyOrUnknown() }
            let width = maxSX - minSX + 1, height = maxSY - minSY + 1
            // Small marks, coordinate labels and legal-move dots are not pieces.
            guard height >= 20, width >= 15, count >= 192 else { return emptyOrUnknown() }
            guard height <= 37, width <= 38, count <= 960 else { return .unknown }

            func boundary(_ band: Int) -> Int {
                Int((Double(band * height) / 5).rounded(.toNearestOrEven))
            }
            var widths = [Double](), centers = [Double](), runs = [Double]()
            for band in 0..<5 {
                let start = minSY + boundary(band)
                let end = minSY + max(boundary(band) + 1, boundary(band + 1))
                var bandMin = tile, bandMax = -1, totalX = 0, samples = 0, starts = 0
                for y in start..<end {
                    var inRun = false
                    for x in minSX...maxSX {
                        let on = silhouette[y * tile + x]
                        if on {
                            bandMin = min(bandMin, x); bandMax = max(bandMax, x)
                            totalX += x - minSX; samples += 1
                            if !inRun { starts += 1 }
                        }
                        inRun = on
                    }
                }
                widths.append(bandMax >= bandMin ? Double(bandMax - bandMin + 1) / Double(tile) : 0)
                let center = samples > 0
                    ? (Double(totalX) / Double(samples) - Double(width - 1) / 2) / Double(tile)
                    : 0
                centers.append(center)
                runs.append(Double(starts) / Double(end - start))
            }

            // Leave gaps between the geometric classes. A borderline
            // silhouette is safer to reject than to turn into a false board.
            let crownRuns = max(runs[0], runs[1])
            let asymmetry = centers.prefix(4).map { abs($0) }.max() ?? 0
            let kind: Character
            if crownRuns >= 3.1 {
                kind = "q"
            } else if crownRuns > 2.4 {
                return .unknown
            } else if asymmetry >= 0.039 {
                kind = "n"
            } else if asymmetry > 0.029 {
                return .unknown
            } else if widths[0] >= 0.475 {
                kind = "r"
            } else if widths[0] > 0.425 {
                return .unknown
            } else if height < 30 {
                kind = "p"
            } else if height == 30 && widths[1] <= 0.35 {
                kind = "p"
            } else if height == 30 && widths[1] < 0.40 {
                return .unknown
            } else if widths[1] >= 0.65 {
                kind = "k"
            } else {
                guard widths[1] <= 0.50 else { return .unknown }
                kind = "b"
            }
            // The average of neutral pixels separates light and dark pieces
            // more consistently than a single bright highlight after resampling.
            guard neutralCount >= count / 3 else { return .unknown }
            let meanBrightness = Double(neutralBrightness) / Double(neutralCount)
            guard meanBrightness <= 94 || meanBrightness >= 102 else { return .unknown }
            let isWhite = meanBrightness >= 102
            return .piece(isWhite ? Character(String(kind).uppercased()) : kind)
        }

        private func connectedComponents(_ mask: [Bool]) -> [[Int]] {
            var seen = [Bool](repeating: false, count: tile * tile)
            var result = [[Int]]()
            for i in mask.indices where mask[i] && !seen[i] {
                seen[i] = true
                var stack = [i], component = [Int]()
                while let p = stack.popLast() {
                    component.append(p)
                    let x = p % tile, y = p / tile
                    for ny in max(0, y - 1)...min(tile - 1, y + 1) {
                        for nx in max(0, x - 1)...min(tile - 1, x + 1) {
                            let n = ny * tile + nx
                            if mask[n] && !seen[n] {
                                seen[n] = true
                                stack.append(n)
                            }
                        }
                    }
                }
                result.append(component)
            }
            return result.sorted { $0.count > $1.count }
        }

        private func fillHoles(_ mask: inout [Bool]) {
            var outside = [Bool](repeating: false, count: tile * tile)
            outside[0] = true
            var stack = [0]
            while let p = stack.popLast() {
                let x = p % tile, y = p / tile
                let adjacent = [
                    x > 0 ? p - 1 : -1, x + 1 < tile ? p + 1 : -1,
                    y > 0 ? p - tile : -1, y + 1 < tile ? p + tile : -1
                ]
                for n in adjacent where n >= 0 && !mask[n] && !outside[n] {
                    outside[n] = true
                    stack.append(n)
                }
            }
            for i in mask.indices where !outside[i] { mask[i] = true }
        }
    }
}
