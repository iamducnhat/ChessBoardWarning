import CoreGraphics
import Foundation

/// Detects complete, axis-aligned 8×8 boards. Coordinates are image pixels from the top left.
public struct BoardDetector {
    public init() {}

    public func detect(in image: CGImage) -> [CGRect] {
        guard let thumbnail = Raster(image, limit: 1152) else { return [] }
        let boards = GridSearch(thumbnail).findBoards()
        guard !boards.isEmpty else { return [] }
        if thumbnail.width == image.width && thumbnail.height == image.height {
            return boards.map(thumbnail.snapToSeams)
        }
        guard let full = Raster(image, limit: max(image.width, image.height)) else { return [] }
        let scale = CGAffineTransform(
            scaleX: CGFloat(full.width) / CGFloat(thumbnail.width),
            y: CGFloat(full.height) / CGFloat(thumbnail.height)
        )
        return boards.map { full.snapToSeams($0.applying(scale)) }
    }
}

private struct RGB {
    let red: Int
    let green: Int
    let blue: Int

    func distance(to other: RGB) -> Int {
        abs(red - other.red) + abs(green - other.green) + abs(blue - other.blue)
    }

    static func median(_ colors: [RGB]) -> RGB {
        let middle = colors.count / 2
        return RGB(
            red: colors.map(\.red).sorted()[middle],
            green: colors.map(\.green).sorted()[middle],
            blue: colors.map(\.blue).sorted()[middle]
        )
    }
}

private struct Raster {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init?(_ image: CGImage, limit: Int) {
        let scale = min(1, Double(limit) / Double(max(image.width, image.height)))
        let w = max(1, Int((Double(image.width) * scale).rounded()))
        let h = max(1, Int((Double(image.height) * scale).rounded()))
        guard w >= 40, h >= 40 else { return nil }
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let rendered = data.withUnsafeMutableBytes { ptr in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let ctx = CGContext(
                    data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                    bytesPerRow: w * 4, space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                )
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard rendered else { return nil }
        width = w
        height = h
        pixels = data
    }

    private func difference(_ a: Int, _ b: Int) -> Int {
        abs(Int(pixels[a]) - Int(pixels[b]))
            + abs(Int(pixels[a + 1]) - Int(pixels[b + 1]))
            + abs(Int(pixels[a + 2]) - Int(pixels[b + 2]))
    }

    // Around an interior grid crossing, diagonally opposite quadrants have the same color.
    func isJunction(x: Int, y: Int) -> Bool {
        let nw = ((y - 2) * width + x - 2) * 4
        let ne = nw + 16
        let sw = nw + 16 * width
        let se = sw + 16
        let contrast = difference(nw, ne)
        guard contrast >= 33 else { return false }
        let tolerance = max(14, contrast / 2)
        return difference(nw, se) <= tolerance && difference(ne, sw) <= tolerance && difference(sw, se) >= 33
    }

    func matchesTileColors(_ board: CGRect) -> Bool {
        let cell = board.width / 8
        func color(_ column: Int, _ row: Int, _ fx: Double, _ fy: Double) -> RGB {
            let x = min(width - 1, max(0, Int(board.minX + (Double(column) + fx) * cell)))
            let y = min(height - 1, max(0, Int(board.minY + (Double(row) + fy) * cell)))
            let i = (y * width + x) * 4
            return RGB(red: Int(pixels[i]), green: Int(pixels[i + 1]), blue: Int(pixels[i + 2]))
        }
        // Estimate both tile colors near their corners, away from most piece silhouettes.
        var samples = [[RGB]](repeating: [], count: 2)
        for row in 0..<8 {
            for column in 0..<8 {
                samples[(row + column) % 2].append(color(column, row, 0.14, 0.17))
            }
        }
        let palette = samples.map(RGB.median)
        let contrast = palette[0].distance(to: palette[1])
        guard contrast > 30 else { return false }
        let tolerance = max(26, contrast / 2)
        for parity in 0...1 {
            let matching = samples[parity].filter { $0.distance(to: palette[parity]) < tolerance }
            if matching.count < 22 { return false }
        }
        // Subdivided checker textures can also form a seven-crossing lattice. Verify
        // that most tiles keep their background color across one of their outer rims.
        var solidTiles = 0
        for row in 0..<8 {
            for column in 0..<8 {
                let expected = palette[(row + column) % 2]
                let rimMatches = [0.13, 0.85].contains { fy in
                    [0.14, 0.38, 0.60, 0.84].filter {
                        color(column, row, $0, fy).distance(to: expected) < tolerance
                    }.count >= 3
                }
                if rimMatches { solidTiles += 1 }
            }
        }
        return solidTiles >= 45
    }

    // Fit all seven internal seams at capture resolution. This preserves the size
    // comparison when two boards land differently on the thumbnail's pixel grid.
    func snapToSeams(_ board: CGRect) -> CGRect {
        func fit(horizontal: Bool) -> (Double, Double) {
            let origin = horizontal ? board.minX : board.minY
            let otherOrigin = horizontal ? board.minY : board.minX
            let cell = (horizontal ? board.width : board.height) / 8
            let otherCell = (horizontal ? board.height : board.width) / 8
            let limit = horizontal ? width : height
            let otherLimit = horizontal ? height : width
            let radius = max(4, Int(cell * 0.13))
            var seams = [Double]()
            for n in 1...7 {
                let center = Int((origin + Double(n) * cell).rounded())
                let lower = max(1, center - radius)
                let upper = min(limit - 1, center + radius)
                guard lower <= upper else { return (origin, origin + 8 * cell) }
                var bestScore = -1
                var best = center
                for position in lower...upper {
                    var score = 0
                    for row in 0..<8 {
                        for fraction in [0.12, 0.28, 0.73, 0.88] {
                            let sample = min(otherLimit - 1, max(0, Int(otherOrigin + (Double(row) + fraction) * otherCell)))
                            let pixel = (horizontal ? sample * width + position : position * width + sample) * 4
                            score += min(180, difference(pixel, pixel - (horizontal ? 4 : width * 4)))
                        }
                    }
                    if score > bestScore {
                        bestScore = score
                        best = position
                    }
                }
                seams.append(Double(best))
            }
            // Least-squares line through the seven interior boundary positions.
            let mean = seams.reduce(0, +) / 7
            let pitch = seams.enumerated().reduce(0.0) { $0 + (Double($1.offset) - 3) * $1.element } / 28
            return (max(0, (mean - 4 * pitch).rounded()), min(Double(limit), (mean + 4 * pitch).rounded()))
        }
        let (left, right) = fit(horizontal: true)
        let (top, bottom) = fit(horizontal: false)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

private struct JunctionMap {
    let width: Int
    let height: Int
    let rows: [[Int]]
    let nearby: [UInt8]

    init(_ image: Raster) {
        width = image.width
        height = image.height
        var map = [UInt8](repeating: 0, count: width * height)
        var rows = [[Int]](repeating: [], count: height)
        for y in stride(from: 2, to: height - 2, by: 2) {
            var x = 2
            while x < width - 2 {
                guard image.isJunction(x: x, y: y) else { x += 1; continue }
                let start = x
                repeat { x += 1 } while x < width - 2 && image.isJunction(x: x, y: y)
                guard x - start <= 8 else { continue }
                let center = (start + x) / 2
                rows[y].append(center)
                for dy in -2...2 {
                    for cx in max(0, center - 2)...min(width - 1, center + 2) {
                        map[(y + dy) * width + cx] = 1
                    }
                }
            }
        }
        self.rows = rows
        nearby = map
    }

    func hit(_ x: Double, _ y: Double) -> Int {
        let i = Int(x.rounded())
        let j = Int(y.rounded())
        guard i >= 0, i < width, j >= 0, j < height else { return 0 }
        return Int(nearby[j * width + i])
    }

    func support(left: Double, top: Double, pitch: Double) -> Int {
        // A board has seven interior crossings on each axis. Crossings continuing
        // along its perimeter indicate a larger tiled region or a shifted crop.
        var perimeter = [Int](repeating: 0, count: 4)
        for i in 1...7 {
            let offset = Double(i) * pitch
            perimeter[0] += hit(left, top + offset)
            perimeter[1] += hit(left + 8 * pitch, top + offset)
            perimeter[2] += hit(left + offset, top)
            perimeter[3] += hit(left + offset, top + 8 * pitch)
        }
        guard perimeter.allSatisfy({ $0 < 4 }) else { return 0 }
        var total = 0
        for i in 1...7 {
            for j in 1...7 { total += hit(left + Double(i) * pitch, top + Double(j) * pitch) }
        }
        return total >= 31 ? total - perimeter.reduce(0, +) : 0
    }
}

private struct GridSearch {
    let image: Raster
    let map: JunctionMap

    init(_ image: Raster) {
        self.image = image
        map = JunctionMap(image)
    }

    private struct Key: Hashable { let x: Int; let y: Int; let pitch: Int }
    private struct Candidate { let score: Int; let rect: CGRect }

    func findBoards() -> [CGRect] {
        var seen = Set<Key>()
        var candidates = [Candidate]()
        for y in stride(from: 2, to: image.height - 2, by: 2) where map.rows[y].count >= 4 {
            let xs = map.rows[y]
            for (index, x) in xs.enumerated() {
                for next in xs.dropFirst(index + 1) {
                    let gap = next - x
                    if gap > min(image.width, image.height) / 8 + 1 { break }
                    if gap < 6 { continue }
                    // A distant crossing gives a more accurate pitch than an adjacent pair.
                    for span in stride(from: 6, through: 3, by: -1) {
                        guard let end = nearest(in: xs, to: x + gap * span, tolerance: min(5, span)) else { continue }
                        let pitch = Double(end - x) / Double(span)
                        guard pitch >= 6 else { continue }
                        for column in 1...(7 - span) {
                            let left = Double(x) - Double(column) * pitch
                            if left < -3 || left + 8 * pitch > Double(image.width) + 3 { continue }
                            if map.hit(left, Double(y)) + map.hit(left + 8 * pitch, Double(y)) == 2 { continue }
                            let aligned = (1...7).reduce(0) { $0 + map.hit(left + Double($1) * pitch, Double(y)) }
                            guard aligned >= 5 else { continue }
                            for row in 1...7 {
                                let top = Double(y) - Double(row) * pitch
                                if top < -3 || top + 8 * pitch > Double(image.height) + 3 { continue }
                                let key = Key(x: Int(left.rounded() / 2), y: Int(top.rounded() / 2), pitch: Int((2 * pitch).rounded()))
                                guard seen.insert(key).inserted else { continue }
                                let score = map.support(left: left, top: top, pitch: pitch)
                                guard score > 0 else { continue }
                                let rect = CGRect(x: left, y: top, width: 8 * pitch, height: 8 * pitch)
                                if image.matchesTileColors(rect) { candidates.append(Candidate(score: score, rect: rect)) }
                            }
                        }
                    }
                }
            }
        }
        var boards = [CGRect]()
        for candidate in candidates.sorted(by: { $0.score > $1.score }) {
            let rect = candidate.rect
            let overlaps = boards.contains { board in
                let intersection = rect.intersection(board)
                return !intersection.isNull && intersection.width * intersection.height > rect.width * rect.height * 0.5
            }
            if !overlaps { boards.append(rect) }
        }
        return boards
    }

    private func nearest(in sorted: [Int], to value: Int, tolerance: Int) -> Int? {
        var low = 0
        var high = sorted.count
        while low < high {
            let mid = (low + high) / 2
            if sorted[mid] < value { low = mid + 1 } else { high = mid }
        }
        let right = low < sorted.count ? sorted[low] : Int.max / 2
        let left = low > 0 ? sorted[low - 1] : Int.min / 2
        let best = abs(right - value) < abs(left - value) ? right : left
        return abs(best - value) <= tolerance ? best : nil
    }
}
