import CoreGraphics

public enum BoardSelection {
    /// All rectangles must be in the same global AppKit coordinate space, in points.
    public static func preferred(in rectangles: [CGRect]) -> CGRect? {
        rectangles.filter { !$0.isEmpty && !$0.isInfinite && !$0.isNull }
            .min { lhs, rhs in
                let leftArea = lhs.width * lhs.height
                let rightArea = rhs.width * rhs.height
                if leftArea != rightArea { return leftArea > rightArea }
                if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
                return lhs.maxY > rhs.maxY
            }
    }
}
