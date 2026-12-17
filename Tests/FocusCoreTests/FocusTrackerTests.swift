import XCTest
@testable import FocusCore

final class FocusTrackerTests: XCTestCase {
    func testIntentWarningIsGenericAndOnlyAppliesBeforeCommit() throws {
        let engine = ScriptedEngine()
        let tracker = FocusTracker(engine: engine)
        var board = Placement.start
        XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: true).status, .tracking)

        for move in ["e2e4", "e7e5"] {
            engine.moves(after: board.history, [move])
            board = try XCTUnwrap(board.applying(move))
            let update = try tracker.observe(board.placement, playerIsWhite: true)
            XCTAssertEqual(update.status, .tracking)
        }

        engine.moves(after: board.history, ["d1h5"])
        board = try XCTUnwrap(board.applying("d1h5"))
        engine.moves(after: board.history, ["b8c6"])
        board = try XCTUnwrap(board.applying("b8c6"))
        XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: true).status, .tracking)

        engine.moves(after: board.history, ["h5e5", "h5h6"])
        // The player is already ahead. Evaluations returned for the child
        // position are from Black's side to move and must be negated.
        engine.values(after: board.history, EngineEvaluation(centipawns: 180, mate: nil, line: []))
        engine.values(after: board.history + ["h5e5"],
                      EngineEvaluation(centipawns: 520, mate: nil, line: ["c6e5", "g1f3"]))
        engine.values(after: board.history + ["h5h6"],
                      EngineEvaluation(centipawns: 10, mate: nil, line: ["c6e5", "g1f3"]))

        XCTAssertTrue(try tracker.currentLegalMoves(playerIsWhite: true).contains("h5e5"))
        XCTAssertNil(try tracker.reviewIntent(from: "h5", to: "h6", playerIsWhite: true))
        let warning = try XCTUnwrap(tracker.reviewIntent(from: "h5", to: "e5", playerIsWhite: true))
        XCTAssertEqual(warning.message, "Double-check your intended move")
        XCTAssertFalse(warning.message.localizedCaseInsensitiveContains("c6"))
        XCTAssertFalse(warning.message.localizedCaseInsensitiveContains("e5"))
        XCTAssertEqual(try tracker.reviewIntent(from: "h5", to: "e5", playerIsWhite: true), warning)

        let committed = try XCTUnwrap(board.applying("h5e5"))
        engine.moves(after: board.history, ["h5e5", "h5h6"])
        XCTAssertEqual(try tracker.observe(committed.placement, playerIsWhite: true).status, .tracking)
        XCTAssertEqual(try tracker.currentLegalMoves(playerIsWhite: true), [])
        XCTAssertNil(try tracker.reviewIntent(from: "h5", to: "e5", playerIsWhite: true))
    }

    func testOrdinaryOpeningMoveDoesNotWarn() throws {
        let engine = ScriptedEngine()
        let tracker = FocusTracker(engine: engine)
        var board = Placement.start
        XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: true).status, .tracking)

        engine.moves(after: [], ["e2e4"])
        engine.values(after: [], EngineEvaluation(centipawns: 0, mate: nil, line: []))
        engine.values(after: ["e2e4"], EngineEvaluation(centipawns: 5, mate: nil, line: ["e7e5"]))
        try tracker.warmReview(playerIsWhite: true)
        XCTAssertNil(try tracker.reviewIntent(from: "e2", to: "e4", playerIsWhite: true))
        XCTAssertEqual(try tracker.currentLegalMoves(playerIsWhite: false), [])
        board = try XCTUnwrap(board.applying("e2e4"))
        XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: true).status, .tracking)
    }

    func testImmediateCaptureThatCanBeRepaidIsNotWarnedAsAMaterialLoss() throws {
        let engine = ScriptedEngine()
        let tracker = FocusTracker(engine: engine)
        var board = Placement.start
        XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: true).status, .tracking)
        let moves = ["d2d4", "d7d5", "b1c3", "g8f6", "c1f4", "e7e6", "e2e3", "c7c6", "f1c4", "b8d7"]
        for move in moves {
            engine.moves(after: board.history, [move])
            board = try XCTUnwrap(board.applying(move))
            XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: true).status, .tracking)
        }

        engine.moves(after: board.history, ["c4d5"])
        engine.values(after: board.history, EngineEvaluation(centipawns: 0, mate: nil, line: []))
        engine.values(after: board.history + ["c4d5"],
                      EngineEvaluation(centipawns: 420, mate: nil,
                                      line: ["d8d5", "c3d5", "c6d5", "g1f3"]))
        XCTAssertNil(try tracker.reviewIntent(from: "c4", to: "d5", playerIsWhite: true))
    }

    func testImmediateMateReminderAllowsWinningBaselineAndIgnoresAlreadyLostMateInOne() throws {
        let engine = ScriptedEngine()
        let tracker = FocusTracker(engine: engine)
        XCTAssertEqual(try tracker.observe(Placement.start.placement, playerIsWhite: true).status, .tracking)
        engine.moves(after: [], ["e2e4"])
        engine.values(after: [], EngineEvaluation(centipawns: nil, mate: 3, line: ["e2e4"]))
        engine.values(after: ["e2e4"], EngineEvaluation(centipawns: nil, mate: 1, line: ["d7d5"]))
        XCTAssertNotNil(try tracker.reviewIntent(from: "e2", to: "e4", playerIsWhite: true))

        let losingBaseline = FocusTracker(engine: engine)
        XCTAssertEqual(try losingBaseline.observe(Placement.start.placement, playerIsWhite: true).status, .tracking)
        engine.values(after: [], EngineEvaluation(centipawns: nil, mate: -1, line: []))
        XCTAssertNil(try losingBaseline.reviewIntent(from: "e2", to: "e4", playerIsWhite: true))
    }

    func testMissedMateInOneWarnsOnlyWithClearBaselineAndNoRemainingMatingContinuation() throws {
        let mateLine = EngineEvaluation(centipawns: nil, mate: 1, line: ["d8h4"])
        let safeChild = EngineEvaluation(centipawns: 30, mate: nil, line: ["g1f3", "h4g5"])
        let mateStillAvailable = EngineEvaluation(centipawns: nil, mate: -2, line: ["g1f3", "d8h4"])

        XCTAssertNotNil(try reviewScenario(
            history: ["f2f3", "e7e5", "g2g4"],
            playerIsWhite: false,
            rootMoves: ["d8h4", "d8e7"],
            candidate: "d8e7",
            before: mateLine,
            after: safeChild
        ))
        XCTAssertNil(try reviewScenario(
            history: ["f2f3", "e7e5", "g2g4"],
            playerIsWhite: false,
            rootMoves: ["d8h4", "d8e7"],
            candidate: "d8e7",
            before: mateLine,
            after: mateStillAvailable
        ))
        XCTAssertNil(try reviewScenario(
            history: ["f2f3", "e7e5", "g2g4"],
            playerIsWhite: false,
            rootMoves: ["d8h4", "d8e7"],
            candidate: "d8e7",
            before: mateLine,
            after: EngineEvaluation(centipawns: nil, mate: 0, line: [])
        ))
    }

    func testMissedMateUsesTerminalStalemateAsEvidenceAndSuppressesBestMove() throws {
        let history = ["f2f3", "e7e5", "g2g4"]
        let before = EngineEvaluation(centipawns: nil, mate: 1, line: ["d8h4"])
        let terminalStalemate = EngineEvaluation(centipawns: 0, mate: nil, line: [])

        XCTAssertNotNil(try reviewScenario(
            history: history,
            playerIsWhite: false,
            rootMoves: ["d8h4", "d8e7"],
            candidate: "d8e7",
            before: before,
            after: terminalStalemate
        ))
        XCTAssertNil(try reviewScenario(
            history: history,
            playerIsWhite: false,
            rootMoves: ["d8h4", "d8e7"],
            candidate: "d8h4",
            before: before,
            after: EngineEvaluation(centipawns: nil, mate: 0, line: [])
        ))
        XCTAssertNil(try reviewScenario(
            history: history,
            playerIsWhite: false,
            rootMoves: ["d8h4", "d8e7"],
            candidate: "d8e7",
            before: EngineEvaluation(centipawns: nil, mate: 1, line: []),
            after: EngineEvaluation(centipawns: 30, mate: nil, line: ["g1f3", "h4g5"])
        ))
        XCTAssertNil(try reviewScenario(
            history: history,
            playerIsWhite: false,
            rootMoves: ["d8h4", "d8e7"],
            candidate: "d8e7",
            before: before,
            after: EngineEvaluation(centipawns: nil, mate: nil, line: [])
        ))
    }

    func testFreeKnightMissWarnsForBothColorsAfterOpponentAndSecondReply() throws {
        let whiteCandidate = try reviewScenario(
            history: ["e2e4", "b8c6", "d2d4", "c6d4"],
            playerIsWhite: true,
            rootMoves: ["g1f3", "d1d4", "h2h3"],
            candidate: "h2h3",
            before: EngineEvaluation(centipawns: 0, mate: nil, line: ["g1f3", "g8f6", "e4e5"]),
            after: EngineEvaluation(centipawns: -50, mate: nil, line: ["g8f6", "e4e5"]),
            restricted: EngineEvaluation(centipawns: 300, mate: nil, line: ["d1d4", "g8f6", "e4e5"])
        )
        XCTAssertNotNil(whiteCandidate)

        let blackCandidate = try reviewScenario(
            history: ["e2e4", "b8c6", "g1f3", "e7e5", "f3e5", "d7d6", "c2c3"],
            playerIsWhite: false,
            rootMoves: ["c6e5", "d6e5", "a7a6"],
            candidate: "a7a6",
            before: EngineEvaluation(centipawns: 300, mate: nil, line: ["c6e5", "a2a3", "g8f6"]),
            after: EngineEvaluation(centipawns: -50, mate: nil, line: ["e5f3", "g8f6"]),
            restricted: EngineEvaluation(centipawns: 300, mate: nil, line: ["c6e5", "a2a3", "g8f6"])
        )
        XCTAssertNotNil(blackCandidate)
    }

    func testEquivalentCaptureAndRecapturedOpportunityDoNotWarn() throws {
        let setup = try makeScenario(history: [
            "e2e4", "g8h6",
            "d2d3", "h6g4",
            "h2h3", "a7a6"
        ], playerIsWhite: true)
        let (engine, tracker, board) = setup
        engine.moves(after: board.history, ["d1g4", "h3g4", "a2a3"])
        engine.values(after: board.history, EngineEvaluation(
            centipawns: 450, mate: nil, line: ["d1g4", "b7b6", "a2a3", "a6a5"]
        ))
        engine.values(after: board.history + ["h3g4"], EngineEvaluation(
            // The engine score implies a loss, while the concrete line shows
            // the same free knight capture as the principal variation.
            centipawns: -100, mate: nil, line: ["b7b6", "a2a3", "a6a5"]
        ))
        XCTAssertNil(try tracker.reviewIntent(from: "h3", to: "g4", playerIsWhite: true))

        let recaptured = try reviewScenario(
            history: ["e2e4", "b8c6", "f1b5", "a7a6"],
            playerIsWhite: true,
            rootMoves: ["b5c6", "g1f3"],
            candidate: "g1f3",
            before: EngineEvaluation(centipawns: 300, mate: nil, line: ["b5c6", "b7c6", "g1f3"]),
            after: EngineEvaluation(centipawns: -20, mate: nil, line: ["g8f6", "e4e5"])
        )
        XCTAssertNil(recaptured)
    }

    private func reviewScenario(
        history: [String],
        playerIsWhite: Bool,
        rootMoves: [String],
        candidate: String,
        before: EngineEvaluation,
        after: EngineEvaluation,
        restricted: EngineEvaluation? = nil
    ) throws -> FocusWarning? {
        let (engine, tracker, board) = try makeScenario(history: history, playerIsWhite: playerIsWhite)
        engine.moves(after: board.history, rootMoves)
        engine.values(after: board.history, before)
        engine.values(after: board.history + [candidate], after)
        if let restricted {
            engine.restrictedValues(after: board.history, restricted)
        }
        return try tracker.reviewIntent(
            from: String(candidate.prefix(2)),
            to: String(candidate.suffix(2)),
            playerIsWhite: playerIsWhite
        )
    }

    private func makeScenario(
        history: [String],
        playerIsWhite: Bool
    ) throws -> (engine: ScriptedEngine, tracker: FocusTracker, board: Placement) {
        let engine = ScriptedEngine()
        let tracker = FocusTracker(engine: engine)
        var board = Placement.start
        XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: playerIsWhite).status, .tracking)
        for move in history {
            engine.moves(after: board.history, [move])
            board = try XCTUnwrap(board.applying(move))
            XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: playerIsWhite).status, .tracking)
        }
        return (engine, tracker, board)
    }

    func testQuietPrincipalVariationUsesOneCachedRestrictedCaptureSearch() throws {
        let setup = try makeScenario(history: ["e2e4", "b8c6", "d2d4", "c6d4"], playerIsWhite: true)
        let (engine, tracker, board) = setup
        engine.moves(after: board.history, ["g1f3", "h2h3", "a2a3", "d1d4"])
        engine.values(after: board.history, EngineEvaluation(
            centipawns: 0, mate: nil, line: ["g1f3", "g8f6", "e4e5"]
        ))
        engine.values(after: board.history + ["h2h3"], EngineEvaluation(
            centipawns: -50, mate: nil, line: ["g8f6", "e4e5"]
        ))
        engine.values(after: board.history + ["a2a3"], EngineEvaluation(
            centipawns: -50, mate: nil, line: ["g8f6", "e4e5"]
        ))
        engine.restrictedValues(after: board.history, EngineEvaluation(
            centipawns: 300, mate: nil, line: ["d1d4", "g8f6", "e4e5"]
        ))

        XCTAssertNotNil(try tracker.reviewIntent(from: "h2", to: "h3", playerIsWhite: true))
        XCTAssertNotNil(try tracker.reviewIntent(from: "a2", to: "a3", playerIsWhite: true))
        XCTAssertEqual(engine.restrictedSearchCount, 1)
    }

    func testPromotionHoverIsAmbiguousWithoutChoice() throws {
        let engine = ScriptedEngine()
        let tracker = FocusTracker(engine: engine)
        var board = Placement.start
        XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: true).status, .tracking)
        for move in ["a2a4", "h7h5", "a4a5", "h5h4", "a5a6", "h4h3", "a6b7", "h3g2"] {
            engine.moves(after: board.history, [move])
            board = try XCTUnwrap(board.applying(move))
            XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: true).status, .tracking)
        }

        engine.moves(after: board.history, ["b7a8q", "b7a8r", "b7a8b", "b7a8n"])
        XCTAssertTrue(try tracker.currentLegalMoves(playerIsWhite: true).contains("b7a8q"))
        XCTAssertNil(try tracker.reviewIntent(from: "b7", to: "a8", playerIsWhite: true))
    }

    func testTracksCastlingAndEnPassantAsSingleLegalMoves() throws {
        try assertTracked(
            moves: ["e2e4", "e7e5", "g1f3", "b8c6", "f1c4", "g8f6", "e1g1"]
        )
        try assertTracked(moves: ["e2e4", "a7a6", "e4e5", "d7d5", "e5d6"])
    }

    func testUnmatchedPositionDoesNotAdvanceHistoryOrRepeatRecovery() throws {
        let engine = ScriptedEngine()
        let tracker = FocusTracker(engine: engine)
        let start = Placement.start
        XCTAssertEqual(try tracker.observe(start.placement, playerIsWhite: true).status, .tracking)
        engine.moves(after: [], ["e2e4"])
        let twoMoves = try XCTUnwrap(start.applying("e2e4")).applying("e7e5")
        let stale = try XCTUnwrap(twoMoves).placement

        engine.moves(after: ["e2e4"], ["e7e5"])
        engine.moves(after: ["e2e4", "e7e5"], [])
        XCTAssertEqual(try tracker.observe(stale, playerIsWhite: true).status, .tracking)

        var unexpectedBoard = Array(start.placement)
        let fromE2 = (56 - 50) * 8 + 4
        let toE4 = (56 - 52) * 8 + 4
        let fromD2 = (56 - 50) * 8 + 3
        let toD4 = (56 - 52) * 8 + 3
        unexpectedBoard[fromE2] = "."
        unexpectedBoard[toE4] = "P"
        unexpectedBoard[fromD2] = "."
        unexpectedBoard[toD4] = "P"
        let unknown = String(unexpectedBoard)
        let queryCountBefore = engine.legalMoveQueryCount
        engine.moves(after: [], ["e2e4"])
        XCTAssertEqual(try tracker.observe(unknown, playerIsWhite: true).status, .unmatched)
        let queryCountAfterFirst = engine.legalMoveQueryCount
        XCTAssertEqual(try tracker.observe(unknown, playerIsWhite: true).status, .unmatched)
        XCTAssertEqual(engine.legalMoveQueryCount, queryCountAfterFirst)
        XCTAssertGreaterThanOrEqual(queryCountAfterFirst, queryCountBefore)
        XCTAssertEqual(try tracker.currentLegalMoves(playerIsWhite: true), [])
    }

    private func assertTracked(moves: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let engine = ScriptedEngine()
        let tracker = FocusTracker(engine: engine)
        var board = Placement.start
        XCTAssertEqual(try tracker.observe(board.placement, playerIsWhite: true).status, .tracking, file: file, line: line)

        for move in moves {
            engine.moves(after: board.history, [move])
            board = try XCTUnwrap(board.applying(move), file: file, line: line)
            let update = try tracker.observe(board.placement, playerIsWhite: true)
            XCTAssertEqual(update.status, .tracking, file: file, line: line)
            XCTAssertEqual(update.ply, board.history.count, file: file, line: line)
        }
    }
}

private final class ScriptedEngine: FocusEngineProviding {
    private(set) var legalMoveQueryCount = 0
    private(set) var restrictedSearchCount = 0
    private var moveTable: [[String]: [String]] = [:]
    private var evaluationTable: [[String]: EngineEvaluation] = [:]
    private var restrictedEvaluationTable: [[String]: EngineEvaluation] = [:]

    func moves(after history: [String], _ moves: [String]) {
        moveTable[history] = moves
    }

    func values(after history: [String], _ evaluation: EngineEvaluation) {
        evaluationTable[history] = evaluation
    }

    func restrictedValues(after history: [String], _ evaluation: EngineEvaluation) {
        restrictedEvaluationTable[history] = evaluation
    }

    func legalMoves(history: [String], root: String) throws -> [String] {
        legalMoveQueryCount += 1
        return moveTable[history] ?? []
    }

    func evaluate(history: [String], root: String) throws -> EngineEvaluation {
        evaluationTable[history] ?? EngineEvaluation(centipawns: 0, mate: nil, line: [])
    }

    func evaluate(history: [String], restrictedTo moves: [String], root: String) throws -> EngineEvaluation? {
        restrictedSearchCount += 1
        return restrictedEvaluationTable[history]
    }
}

private struct Placement {
    static let start = Placement(
        board: Array("rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR"),
        whiteToMove: true,
        castling: Set("KQkq"),
        enPassant: nil,
        history: []
    )

    var board: [Character]
    var whiteToMove: Bool
    var castling: Set<Character>
    var enPassant: Int?
    var history: [String]
    var placement: String { String(board) }

    func applying(_ move: String) -> Placement? {
        let bytes = Array(move.utf8)
        guard bytes.count == 4 || bytes.count == 5,
              let from = Self.square(String(decoding: bytes[0...1], as: UTF8.self)),
              let to = Self.square(String(decoding: bytes[2...3], as: UTF8.self)) else { return nil }
        var next = self
        let piece = board[from]
        let captured = board[to]
        if piece.lowercased() == "p", enPassant == to, captured == ".", from % 8 != to % 8 {
            next.board[whiteToMove ? to + 8 : to - 8] = "."
        }
        next.board[from] = "."
        next.board[to] = piece
        if piece.lowercased() == "k", abs(from % 8 - to % 8) == 2 {
            let row = from / 8
            let rookFrom = to % 8 == 6 ? row * 8 + 7 : row * 8
            let rookTo = to % 8 == 6 ? row * 8 + 5 : row * 8 + 3
            next.board[rookTo] = next.board[rookFrom]
            next.board[rookFrom] = "."
        }
        if bytes.count == 5 {
            let promotion = Character(String(UnicodeScalar(UInt32(bytes[4]))!))
            next.board[to] = whiteToMove ? Character(promotion.uppercased()) : promotion
        }
        next.enPassant = nil
        if piece.lowercased() == "p", abs(from - to) == 16 { next.enPassant = (from + to) / 2 }
        next.history.append(move)
        next.whiteToMove.toggle()
        return next
    }

    private static func square(_ value: String) -> Int? {
        let bytes = Array(value.utf8)
        guard bytes.count == 2, (97...104).contains(bytes[0]), (49...56).contains(bytes[1]) else { return nil }
        return (7 - Int(bytes[1] - 49)) * 8 + Int(bytes[0] - 97)
    }
}
