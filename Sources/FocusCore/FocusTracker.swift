import Foundation

public enum FocusStatus: Equatable {
    case waitingForStart
    case tracking
    case unmatched
}

public struct FocusUpdate: Equatable {
    public let status: FocusStatus
    public let ply: Int?

    public init(status: FocusStatus, ply: Int?) {
        self.status = status
        self.ply = ply
    }
}

/// A neutral reminder. It contains no move, square, or engine line.
public struct FocusWarning: Equatable {
    public let title: String
    public let message: String

    public init() {
        title = "Check your move"
        message = "Double-check your intended move"
    }
}

protocol FocusEngineProviding {
    func legalMoves(history: [String], root: String) throws -> [String]
    func evaluate(history: [String], root: String) throws -> EngineEvaluation
    func evaluate(history: [String], restrictedTo moves: [String], root: String) throws -> EngineEvaluation?
}

extension FocusEngineProviding {
    func evaluate(history: [String], restrictedTo moves: [String], root: String) throws -> EngineEvaluation? {
        nil
    }
}

extension Stockfish: FocusEngineProviding {}

/// Keeps the game history aligned with confirmed board positions and checks an
/// uncommitted player move when the player is selecting its destination.
///
/// Call these synchronous methods from one serial background queue. Do not call
/// the engine from the menu-bar or screen-capture callback thread.
public final class FocusTracker {
    private let engine: any FocusEngineProviding
    private var engineRoot = "startpos"
    private var snapshotTracker: FocusTracker?
    private var placement: String?
    private var position: ChessPosition?
    private var history: [String] = []
    private var status: FocusStatus = .waitingForStart
    private var legalMoveCache: [String]?
    private var baselineEvaluation: (history: [String], value: EngineEvaluation)?
    private var captureEvaluation: (history: [String], value: EngineEvaluation?)?
    private var warningsByMove: [String: FocusWarning] = [:]
    private var reviewedMoves = Set<String>()
    private var lastUnmatchedPlacement: String?

    public init(engine: Stockfish) {
        self.engine = engine
    }

    init(engine: any FocusEngineProviding) {
        self.engine = engine
    }

    /// Synchronizes to a position observed after it has remained stable across
    /// multiple frames. A newly detected player's move does not raise a warning.
    public func observe(_ newPlacement: String, playerIsWhite: Bool) throws -> FocusUpdate {
        guard ChessPosition.isValidPlacement(newPlacement) else {
            clearReviewCache()
            status = .unmatched
            lastUnmatchedPlacement = newPlacement
            return FocusUpdate(status: status, ply: nil)
        }

        if newPlacement == Self.startingPlacement {
            if placement != Self.startingPlacement {
                history.removeAll(keepingCapacity: true)
                position = .initial
                placement = newPlacement
                clearReviewCache()
                lastUnmatchedPlacement = nil
            }
            status = .tracking
            return FocusUpdate(status: status, ply: history.count)
        }

        guard let currentPosition = position, let currentPlacement = placement else {
            clearReviewCache()
            status = .waitingForStart
            return FocusUpdate(status: status, ply: nil)
        }

        if newPlacement == currentPlacement {
            lastUnmatchedPlacement = nil
            status = .tracking
            return FocusUpdate(status: status, ply: history.count)
        }

        if newPlacement == lastUnmatchedPlacement {
            return FocusUpdate(status: .unmatched, ply: history.count)
        }

        let legalMoves = try cachedLegalMoves()
        var onePlyMatches: [(String, ChessPosition)] = []
        for move in legalMoves {
            guard let next = currentPosition.applying(move), next.placement == newPlacement else { continue }
            onePlyMatches.append((move, next))
        }

        if onePlyMatches.count == 1, let match = onePlyMatches.first {
            history.append(match.0)
            position = match.1
            placement = newPlacement
            clearReviewCache()
            lastUnmatchedPlacement = nil
            status = .tracking
            return FocusUpdate(status: status, ply: history.count)
        }

        if onePlyMatches.isEmpty,
           let recovered = try recoverTwoPlies(from: currentPosition, to: newPlacement) {
            history.append(contentsOf: recovered.moves)
            position = recovered.position
            placement = newPlacement
            clearReviewCache()
            lastUnmatchedPlacement = nil
            status = .tracking
            return FocusUpdate(status: status, ply: history.count)
        }

        clearReviewCache()
        lastUnmatchedPlacement = newPlacement
        status = .unmatched
        return FocusUpdate(status: status, ply: history.count)
    }

    /// Returns the legal UCI move list when the synchronized side to move belongs
    /// to the player. Each string is a source square followed by a target square.
    /// Promotion moves have a fifth character and are intentionally kept explicit.
    public func currentLegalMoves(playerIsWhite: Bool) throws -> [String] {
        guard status == .tracking, let position,
              position.whiteToMove == playerIsWhite else {
            return []
        }
        return try cachedLegalMoves()
    }

    /// Loads and caches the current-position evaluation after a piece is selected.
    /// This moves the slower baseline work out of the target-hover callback.
    public func warmReview(playerIsWhite: Bool) throws {
        guard status == .tracking, let position,
              position.whiteToMove == playerIsWhite else { return }
        _ = try currentBaselineEvaluation()
    }

    /// Analyzes a single confirmed image for the player who clicked their piece.
    /// A snapshot has no repetition history or verified castling/en passant rights.
    public func reviewSnapshot(
        placement: String, from: String, to: String, playerIsWhite: Bool
    ) throws -> FocusWarning? {
        if let cached = snapshotTracker, cached.placement == placement, cached.position?.whiteToMove == playerIsWhite {
            return try cached.reviewIntent(from: from, to: to, playerIsWhite: playerIsWhite)
        }
        guard let position = ChessPosition.snapshot(placement: placement, whiteToMove: playerIsWhite) else { return nil }
        let reviewer = FocusTracker(engine: engine)
        reviewer.engineRoot = "fen " + position.snapshotFEN
        reviewer.position = position
        reviewer.placement = placement
        reviewer.status = .tracking
        snapshotTracker = reviewer
        return try reviewer.reviewIntent(from: from, to: to, playerIsWhite: playerIsWhite)
    }

    /// Reviews a source and hovered target before the move is committed.
    /// Squares use algebraic coordinates such as "e2" and "e4".
    /// Returns a generic warning and never returns a suggested continuation.
    public func reviewIntent(
        from: String,
        to: String,
        playerIsWhite: Bool
    ) throws -> FocusWarning? {
        guard status == .tracking, let currentPosition = position,
              currentPosition.whiteToMove == playerIsWhite,
              let source = ChessPosition.squareIndex(from),
              let target = ChessPosition.squareIndex(to) else {
            return nil
        }

        let keyPrefix = history.joined(separator: " ") + "|"
        let movePrefix = from.lowercased() + to.lowercased()
        let legalMoves = try cachedLegalMoves()
        let candidates = legalMoves.filter { $0 == movePrefix || $0.hasPrefix(movePrefix) }
        guard candidates.count == 1, let move = candidates.first,
              move.count == 4 else {
            // Mouse selection cannot distinguish among promotion choices.
            return nil
        }
        guard currentPosition.squares[source] != ".",
              currentPosition.applying(move)?.squares[target] != nil else {
            return nil
        }

        let cacheKey = keyPrefix + move
        if reviewedMoves.contains(cacheKey) {
            return warningsByMove[cacheKey]
        }

        guard let afterPosition = currentPosition.applying(move) else { return nil }
        let before = try currentBaselineEvaluation()
        let after = try engine.evaluate(history: history + [move], root: engineRoot)
        guard try isElementaryOversight(
            before: before,
            after: after,
            beforeMove: currentPosition,
            starting: afterPosition,
            candidateMove: move,
            playerIsWhite: playerIsWhite
        ) else {
            reviewedMoves.insert(cacheKey)
            return nil
        }

        reviewedMoves.insert(cacheKey)
        let warning = FocusWarning()
        warningsByMove[cacheKey] = warning
        return warning
    }

    private static let startingPlacement =
        "rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR"

    private func cachedLegalMoves() throws -> [String] {
        if let legalMoveCache { return legalMoveCache }
        let moves = try engine.legalMoves(history: history, root: engineRoot)
        legalMoveCache = moves
        return moves
    }

    private func currentBaselineEvaluation() throws -> EngineEvaluation {
        if let cached = baselineEvaluation, cached.history == history {
            return cached.value
        }
        let evaluation = try engine.evaluate(history: history, root: engineRoot)
        baselineEvaluation = (history, evaluation)
        return evaluation
    }

    private func clearReviewCache() {
        legalMoveCache = nil
        baselineEvaluation = nil
        captureEvaluation = nil
        warningsByMove.removeAll(keepingCapacity: true)
        reviewedMoves.removeAll(keepingCapacity: true)
    }

    private func recoverTwoPlies(
        from current: ChessPosition,
        to targetPlacement: String
    ) throws -> (moves: [String], position: ChessPosition)? {
        var matches: [(String, String, ChessPosition)] = []
        for firstMove in try cachedLegalMoves() {
            guard let intermediate = current.applying(firstMove) else { continue }
            let pseudoMoves = intermediate.pseudoLegalMoves()
            var secondMoveCandidates: [String] = []
            for secondMove in pseudoMoves {
                guard let final = intermediate.applying(secondMove),
                      final.placement == targetPlacement else { continue }
                secondMoveCandidates.append(secondMove)
            }
            guard !secondMoveCandidates.isEmpty else { continue }

            let replies = try engine.legalMoves(history: history + [firstMove], root: engineRoot)
            for secondMove in secondMoveCandidates where replies.contains(secondMove) {
                guard let final = intermediate.applying(secondMove) else { continue }
                matches.append((firstMove, secondMove, final))
                if matches.count > 1 { return nil }
            }
        }
        guard let match = matches.first else { return nil }
        return ([match.0, match.1], match.2)
    }

    private func isElementaryOversight(
        before: EngineEvaluation,
        after: EngineEvaluation,
        beforeMove: ChessPosition,
        starting: ChessPosition,
        candidateMove: String,
        playerIsWhite: Bool
    ) throws -> Bool {
        if let mate = after.mate, (1...2).contains(mate) {
            if let earlierMate = before.mate, earlierMate < 0 { return false }
            return true
        }
        if after.mate == 0 { return false }

        if before.mate == 1,
           let bestMove = before.line.first,
           bestMove != candidateMove {
            if let childMate = after.mate { return childMate > 0 }
            if after.line.first != nil { return after.centipawns != nil }
            guard after.centipawns == 0,
                  try engine.legalMoves(history: history + [candidateMove], root: engineRoot).isEmpty else {
                return false
            }
            return true
        }

        guard let beforeScore = before.centipawns,
              let afterScore = after.centipawns else { return false }
        let scoreForMover = -afterScore

        if beforeScore - scoreForMover >= 200,
           Self.candidateLosesImportantPiece(
            after: after,
            beforeMove: beforeMove,
            starting: starting,
            playerIsWhite: playerIsWhite
        ) {
            return true
        }

        return try missesFreeCapture(
            before: before,
            after: after,
            beforeMove: beforeMove,
            candidateMove: candidateMove,
            playerIsWhite: playerIsWhite
        )
    }

    private static func candidateLosesImportantPiece(
        after: EngineEvaluation,
        beforeMove: ChessPosition,
        starting: ChessPosition,
        playerIsWhite: Bool
    ) -> Bool {
        guard let firstReply = after.line.first,
              let capturedPiece = starting.capturedPiece(by: firstReply),
              capturedPiece.isWhitePiece == playerIsWhite else {
            return false
        }

        let beforeBalance = beforeMove.materialBalance(forWhite: playerIsWhite)
        var position = starting
        for (ply, move) in after.line.prefix(5).enumerated() {
            guard let next = position.applying(move) else { break }
            position = next
            if ply.isMultiple(of: 2) == false,
               beforeBalance - position.materialBalance(forWhite: playerIsWhite) >= 3 {
                return true
            }
        }
        return false
    }

    private func missesFreeCapture(
        before: EngineEvaluation,
        after: EngineEvaluation,
        beforeMove: ChessPosition,
        candidateMove: String,
        playerIsWhite: Bool
    ) throws -> Bool {
        guard before.line.first != candidateMove,
              after.line.count >= 2,
              let afterScore = after.centipawns else { return false }
        let moverScoreAfterCandidate = -afterScore
        let legalMoves = try cachedLegalMoves()
        let captureMoves = legalMoves.filter { move in
            guard let captured = beforeMove.capturedPiece(by: move) else { return false }
            return captured.isWhitePiece != playerIsWhite
                && (beforeMove.materialValue(of: captured) ?? 0) >= 3
        }
        guard !captureMoves.isEmpty else { return false }

        let baselineCapture: EngineEvaluation
        if let bestMove = before.line.first,
           captureMoves.contains(bestMove),
           before.line.count >= 2 {
            baselineCapture = before
        } else {
            guard before.line.first != nil,
                  let restricted = try bestCaptureEvaluation(moves: captureMoves) else {
                return false
            }
            baselineCapture = restricted
        }

        guard let bestMove = baselineCapture.line.first,
              captureMoves.contains(bestMove),
              let captureScore = baselineCapture.centipawns,
              captureScore - moverScoreAfterCandidate >= 200,
              baselineCapture.line.count >= 2 else {
            return false
        }
        let firstCapture = [bestMove] + Array(baselineCapture.line.dropFirst().prefix(3))
        let captureDepth = firstCapture.count
        guard after.line.count >= captureDepth - 1 else { return false }
        guard captureDepth >= 2,
              let bestOutcome = Self.materialBalance(
                  after: firstCapture,
                  from: beforeMove,
                  forWhite: playerIsWhite
              ),
              let candidateOutcome = Self.materialBalance(
                  after: [candidateMove] + Array(after.line.prefix(captureDepth - 1)),
                  from: beforeMove,
                  forWhite: playerIsWhite
              ) else {
            return false
        }

        let afterOneReply = Self.materialBalance(
            after: Array(firstCapture.prefix(2)),
            from: beforeMove,
            forWhite: playerIsWhite
        )
        guard let afterOneReply,
              afterOneReply - beforeMove.materialBalance(forWhite: playerIsWhite) >= 3,
              bestOutcome - beforeMove.materialBalance(forWhite: playerIsWhite) >= 3,
              bestOutcome - candidateOutcome >= 3 else {
            return false
        }

        return true
    }

    private func bestCaptureEvaluation(moves: [String]) throws -> EngineEvaluation? {
        if let cached = captureEvaluation, cached.history == history {
            return cached.value
        }
        let evaluation = try engine.evaluate(history: history, restrictedTo: moves, root: engineRoot)
        captureEvaluation = (history, evaluation)
        return evaluation
    }

    private static func materialBalance(
        after moves: [String],
        from startingPosition: ChessPosition,
        forWhite playerIsWhite: Bool
    ) -> Int? {
        var position = startingPosition
        for move in moves {
            guard let next = position.applying(move) else { return nil }
            position = next
        }
        return position.materialBalance(forWhite: playerIsWhite)
    }
}

private struct ChessPosition {
    var squares: [Character]
    var whiteToMove: Bool
    var castling: Set<Character>
    var enPassant: Int?

    static let initial = ChessPosition(
        squares: Array("rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR"),
        whiteToMove: true,
        castling: Set("KQkq"),
        enPassant: nil
    )

    var placement: String { String(squares) }

    static func snapshot(placement: String, whiteToMove: Bool) -> ChessPosition? {
        guard isValidPlacement(placement) else { return nil }
        let cells = Array(placement)
        let backRanks = cells.prefix(8) + cells.suffix(8)
        guard !backRanks.contains(where: { $0 == "p" || $0 == "P" }),
              cells.filter({ $0 == "p" }).count <= 8, cells.filter({ $0 == "P" }).count <= 8,
              cells.filter({ $0.isUppercase }).count <= 16, cells.filter({ $0.isLowercase }).count <= 16 else { return nil }
        let board = ChessPosition(squares: cells, whiteToMove: whiteToMove, castling: [], enPassant: nil)
        // If the side assumed to move is already attacking the enemy king, the
        // image/turn combination is impossible and must never reach Stockfish.
        let enemyKing: Character = whiteToMove ? "k" : "K"
        guard !board.pseudoLegalMoves().contains(where: { board.capturedPiece(by: $0) == enemyKing }) else { return nil }
        return board
    }

    var snapshotFEN: String {
        var ranks = [String]()
        for row in 0..<8 {
            var rank = ""
            var empty = 0
            for piece in squares[(row * 8)..<(row * 8 + 8)] {
                if piece == "." {
                    empty += 1
                } else {
                    if empty > 0 { rank += String(empty); empty = 0 }
                    rank.append(piece)
                }
            }
            if empty > 0 { rank += String(empty) }
            ranks.append(rank)
        }
        return ranks.joined(separator: "/") + (whiteToMove ? " w" : " b") + " - - 0 1"
    }

    static func isValidPlacement(_ placement: String) -> Bool {
        guard placement.utf8.count == 64 else { return false }
        let pieces = Array(placement)
        guard pieces.allSatisfy({ ".pnbrqkPNBRQK".contains($0) }) else { return false }
        return pieces.filter({ $0 == "K" }).count == 1
            && pieces.filter({ $0 == "k" }).count == 1
    }

    static func squareIndex(_ square: String) -> Int? {
        let bytes = Array(square.lowercased().utf8)
        guard bytes.count == 2, (97...104).contains(bytes[0]), (49...56).contains(bytes[1]) else {
            return nil
        }
        let file = Int(bytes[0] - 97)
        let rank = Int(bytes[1] - 49)
        return (7 - rank) * 8 + file
    }

    func applying(_ move: String) -> ChessPosition? {
        let bytes = Array(move.utf8)
        guard bytes.count == 4 || bytes.count == 5,
              let from = Self.squareIndex(String(decoding: bytes[0...1], as: UTF8.self)),
              let to = Self.squareIndex(String(decoding: bytes[2...3], as: UTF8.self)) else {
            return nil
        }

        var next = self
        let piece = squares[from]
        guard piece != ".", piece.isWhitePiece == whiteToMove else { return nil }
        let targetPiece = squares[to]
        next.enPassant = nil

        if piece.lowercased() == "p",
           let enPassant, enPassant == to, targetPiece == ".",
           from % 8 != to % 8 {
            let capturedPawn = whiteToMove ? to + 8 : to - 8
            next.squares[capturedPawn] = "."
        }

        next.squares[from] = "."
        next.squares[to] = piece

        if piece.lowercased() == "k", abs(to % 8 - from % 8) == 2 {
            let row = from / 8
            let rookFrom = to % 8 == 6 ? row * 8 + 7 : row * 8
            let rookTo = to % 8 == 6 ? row * 8 + 5 : row * 8 + 3
            next.squares[rookTo] = next.squares[rookFrom]
            next.squares[rookFrom] = "."
        }

        if bytes.count == 5 {
            let promoted = Character(UnicodeScalar(bytes[4]))
            next.squares[to] = whiteToMove ? Character(String(promoted).uppercased()) : Character(String(promoted).lowercased())
        }

        if piece.lowercased() == "p", abs(to - from) == 16 {
            next.enPassant = (to + from) / 2
        }
        next.updateCastlingRights(piece: piece, from: from, captured: targetPiece, at: to)
        next.whiteToMove.toggle()
        return next
    }

    func materialBalance(forWhite white: Bool) -> Int {
        squares.reduce(into: 0) { total, piece in
            guard let value = Self.values[piece.lowercased().first ?? "."] else { return }
            total += piece.isWhitePiece == white ? value : -value
        }
    }

    func materialValue(of piece: Character) -> Int? {
        Self.values[piece.lowercased().first ?? "."]
    }

    func capturedPiece(by move: String) -> Character? {
        let bytes = Array(move.utf8)
        guard bytes.count == 4 || bytes.count == 5,
              let target = Self.squareIndex(String(decoding: bytes[2...3], as: UTF8.self)),
              let source = Self.squareIndex(String(decoding: bytes[0...1], as: UTF8.self)) else {
            return nil
        }
        if squares[target] != "." { return squares[target] }
        if squares[source].lowercased() == "p",
           enPassant == target,
           source % 8 != target % 8 {
            return whiteToMove ? "p" : "P"
        }
        return nil
    }

    func pseudoLegalMoves() -> [String] {
        var moves = [String]()
        for from in squares.indices where squares[from] != "." && squares[from].isWhitePiece == whiteToMove {
            let piece = squares[from].lowercased()
            let row = from / 8
            let column = from % 8
            switch piece {
            case "p":
                let direction = whiteToMove ? -1 : 1
                let startRow = whiteToMove ? 6 : 1
                let nextRow = row + direction
                if (0..<8).contains(nextRow) {
                    let advance = nextRow * 8 + column
                    if squares[advance] == "." {
                        appendPawnMoves(from: from, to: advance, into: &moves)
                        if row == startRow {
                            let doubleStep = (row + direction * 2) * 8 + column
                            if squares[doubleStep] == "." { moves.append(Self.move(from, doubleStep)) }
                        }
                    }
                    for targetColumn in [column - 1, column + 1] where (0..<8).contains(targetColumn) {
                        let target = nextRow * 8 + targetColumn
                        if squares[target] != ".", squares[target].isWhitePiece != whiteToMove {
                            appendPawnMoves(from: from, to: target, into: &moves)
                        } else if enPassant == target {
                            moves.append(Self.move(from, target))
                        }
                    }
                }
            case "n":
                for (dr, dc) in [(2, 1), (2, -1), (-2, 1), (-2, -1), (1, 2), (1, -2), (-1, 2), (-1, -2)] {
                    appendMove(from: from, row: row + dr, column: column + dc, into: &moves)
                }
            case "k":
                for dr in -1...1 {
                    for dc in -1...1 where dr != 0 || dc != 0 {
                        appendMove(from: from, row: row + dr, column: column + dc, into: &moves)
                    }
                }
                appendCastlingMoves(from: from, into: &moves)
            case "b":
                appendRays(from: from, directions: [(1, 1), (1, -1), (-1, 1), (-1, -1)], into: &moves)
            case "r":
                appendRays(from: from, directions: [(1, 0), (-1, 0), (0, 1), (0, -1)], into: &moves)
            case "q":
                appendRays(from: from, directions: [(1, 1), (1, -1), (-1, 1), (-1, -1), (1, 0), (-1, 0), (0, 1), (0, -1)], into: &moves)
            default:
                continue
            }
        }
        return moves
    }

    private func appendPawnMoves(from: Int, to: Int, into moves: inout [String]) {
        let lastRow = whiteToMove ? 0 : 7
        if to / 8 == lastRow {
            for promotion in ["q", "r", "b", "n"] { moves.append(Self.move(from, to) + promotion) }
        } else {
            moves.append(Self.move(from, to))
        }
    }

    private func appendMove(from: Int, row: Int, column: Int, into moves: inout [String]) {
        guard (0..<8).contains(row), (0..<8).contains(column) else { return }
        let to = row * 8 + column
        if squares[to] == "." || squares[to].isWhitePiece != whiteToMove {
            moves.append(Self.move(from, to))
        }
    }

    private func appendRays(from: Int, directions: [(Int, Int)], into moves: inout [String]) {
        for (dr, dc) in directions {
            var row = from / 8 + dr
            var column = from % 8 + dc
            while (0..<8).contains(row), (0..<8).contains(column) {
                let to = row * 8 + column
                if squares[to] == "." {
                    moves.append(Self.move(from, to))
                } else {
                    if squares[to].isWhitePiece != whiteToMove { moves.append(Self.move(from, to)) }
                    break
                }
                row += dr
                column += dc
            }
        }
    }

    private func appendCastlingMoves(from: Int, into moves: inout [String]) {
        if whiteToMove, from == 60 {
            if castling.contains("K"), squares[61] == ".", squares[62] == ".", squares[63] == "R" {
                moves.append("e1g1")
            }
            if castling.contains("Q"), squares[59] == ".", squares[58] == ".", squares[57] == ".", squares[56] == "R" {
                moves.append("e1c1")
            }
        } else if !whiteToMove, from == 4 {
            if castling.contains("k"), squares[5] == ".", squares[6] == ".", squares[7] == "r" {
                moves.append("e8g8")
            }
            if castling.contains("q"), squares[3] == ".", squares[2] == ".", squares[1] == ".", squares[0] == "r" {
                moves.append("e8c8")
            }
        }
    }

    private mutating func updateCastlingRights(piece: Character, from: Int, captured: Character, at target: Int) {
        if piece == "K" { castling.remove("K"); castling.remove("Q") }
        if piece == "k" { castling.remove("k"); castling.remove("q") }
        if piece == "R" {
            if from == 56 { castling.remove("Q") }
            if from == 63 { castling.remove("K") }
        }
        if piece == "r" {
            if from == 0 { castling.remove("q") }
            if from == 7 { castling.remove("k") }
        }
        if captured == "R" {
            if target == 56 { castling.remove("Q") }
            if target == 63 { castling.remove("K") }
        }
        if captured == "r" {
            if target == 0 { castling.remove("q") }
            if target == 7 { castling.remove("k") }
        }
    }

    private static func move(_ from: Int, _ to: Int) -> String {
        let fromFile = Character(UnicodeScalar(97 + from % 8)!)
        let fromRank = Character(UnicodeScalar(56 - from / 8)!)
        let toFile = Character(UnicodeScalar(97 + to % 8)!)
        let toRank = Character(UnicodeScalar(56 - to / 8)!)
        return String([fromFile, fromRank, toFile, toRank])
    }

    private static let values: [Character: Int] = [
        "p": 1, "n": 3, "b": 3, "r": 5, "q": 9
    ]
}

private extension Character {
    var isWhitePiece: Bool {
        guard let scalar = unicodeScalars.first else { return false }
        return CharacterSet.uppercaseLetters.contains(scalar)
    }
}
