import BoardVision
import CoreGraphics
import FocusCore
import Foundation

struct CapturedBoard: @unchecked Sendable {
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let image: CGImage
    let marks: BoardMarks?

    init(displayID: CGDirectDisplayID, frame: CGRect, image: CGImage) {
        self.displayID = displayID
        self.frame = frame
        self.image = image
        marks = BoardMarks(image)
    }

    static func largest(on screens: [CapturedScreen]) -> Self? {
        let detector = BoardDetector()
        let candidates = screens.flatMap { screen in
            detector.detect(in: screen.image).map { pixels in
                (screen: screen, pixels: pixels, frame: screen.globalRect(forImageRect: pixels))
            }
        }
        guard let winner = BoardSelection.preferred(in: candidates.map(\.frame)),
            let item = candidates.first(where: { $0.frame == winner }),
            let crop = item.screen.image.cropping(to: item.pixels) else { return nil }
        return CapturedBoard(displayID: item.screen.displayID, frame: winner, image: crop)
    }
}

struct VisibleSelection: Sendable {
    var source: String?
    var piece: String?
    var placement: String?
    var legalTargets: Set<String> = []
    var legalMoves: [String] = []
    var isTracking = false
    var status = "Reading the current position"
}

struct HoverIntent: Equatable, Sendable {
    let placement: String
    let source: String
    let target: String
}

actor FocusSession {
    private var reader = PieceReader()
    private var currentPositionReader = PieceReader()
    private let tracker: FocusTracker?
    private var confirmed: String?
    private var moves: [String] = []
    private var status = FocusStatus.waitingForStart
    private var current = VisibleSelection()
    private let white: Bool

    init(white: Bool, executable: URL? = nil) {
        self.white = white
        let engine = executable ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Stockfish/stockfish")
        tracker = FileManager.default.isExecutableFile(atPath: engine.path)
            ? FocusTracker(engine: Stockfish(executable: engine)) : nil
    }

    func inspect(_ board: CapturedBoard) -> VisibleSelection {
        let placement = reader.read(board.image, whiteAtBottom: white)
            ?? currentPositionReader.readCurrentPosition(board.image, whiteAtBottom: white)
        let marks = board.marks
        var view = VisibleSelection()
        view.source = marks?.selectedSquare(whiteAtBottom: white, placement: placement, legalMoves: [])
        defer { current = view }
        guard let tracker else { view.status = "Could not start Stockfish"; return view }
        guard let placement else {
            if confirmed != nil { view.status = "Rechecking the pieces" }
            else { view.status = "Reading the pieces" }
            return view
        }
        view.placement = placement
        do {
            if placement != confirmed {
                status = try tracker.observe(placement, playerIsWhite: white).status
                confirmed = placement
                if status == .tracking {
                    moves = try tracker.currentLegalMoves(playerIsWhite: white)
                } else {
                    moves = []
                }
            }
            guard status == .tracking else {
                view.status = "Turn unknown · assuming your turn"
                return view
            }
            view.source = marks?.selectedSquare(whiteAtBottom: white, placement: placement, legalMoves: moves)
            view.legalMoves = moves
            view.isTracking = true
            view.status = moves.isEmpty ? "Synced · waiting for your turn" : "Synced · your turn"
            if let source = view.source {
                let bytes = Array(source.utf8)
                let index = (56 - Int(bytes[1])) * 8 + Int(bytes[0]) - 97
                view.piece = Self.pieceName(Array(placement.utf8)[index])
                view.legalTargets = Set(moves.filter { $0.hasPrefix(source) && $0.count == 4 }.map { String($0.suffix(2)) })
                if !view.legalTargets.isEmpty && (source != current.source || placement != current.placement) {
                    try tracker.warmReview(playerIsWhite: white)
                }
            }
        } catch {
            confirmed = nil
            moves = []
            view.placement = nil
            view.legalTargets.removeAll()
            view.status = "Reconnecting to Stockfish"
        }
        return view
    }

    func review(_ intent: HoverIntent) throws -> Bool {
        guard current.placement == intent.placement, let tracker,
              let piece = Self.piece(at: intent.source, in: intent.placement) else { return false }
        guard Self.isWhite(piece) == white else { return false }
        if status == .tracking {
            let candidate = intent.source + intent.target
            guard current.legalMoves.contains(where: { $0 == candidate || $0.hasPrefix(candidate) }) else {
                return false
            }
            return try tracker.reviewIntent(from: intent.source, to: intent.target, playerIsWhite: white) != nil
        }
        return try tracker.reviewSnapshot(
            placement: intent.placement,
            from: intent.source,
            to: intent.target,
            playerIsWhite: white
        ) != nil
    }

    static func pieceName(_ piece: UInt8) -> String? {
        switch piece | 32 {
        case 112: return "pawn"
        case 110: return "knight"
        case 98: return "bishop"
        case 114: return "rook"
        case 113: return "queen"
        case 107: return "king"
        default: return nil
        }
    }

    static func piece(at square: String, in placement: String) -> UInt8? {
        let squareBytes = Array(square.utf8)
        let pieces = Array(placement.utf8)
        guard squareBytes.count == 2, pieces.count == 64,
              (97...104).contains(Int(squareBytes[0])),
              (49...56).contains(Int(squareBytes[1])) else { return nil }
        let index = (56 - Int(squareBytes[1])) * 8 + Int(squareBytes[0]) - 97
        let piece = pieces[index]
        return piece == 46 ? nil : piece
    }

    static func isWhite(_ piece: UInt8) -> Bool {
        (65...90).contains(piece)
    }
}
