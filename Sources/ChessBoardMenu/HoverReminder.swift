import AppKit
import BoardVision

/// Tracks clicked piece selection independently of board image capture.
@MainActor
final class HoverReminder {
    struct Readout: Equatable {
        var title = ""
        var detail = "Hover over the board"
        var warning = false
    }

    private let badge = ReminderBadge()
    private var frame: CGRect?
    private var display: CGDirectDisplayID?
    private var capturedAt = 0.0
    private var selectionCapturedAt = 0.0
    private var marks: BoardMarks?
    private var selection = VisibleSelection()
    private var session: FocusSession
    private var white: Bool
    private let executable: URL?
    private var selectedSource: String?
    private var selectedAt = 0.0
    private var sourcePlacement: String?
    private var sourceEmptyReads = 0
    private var pointerDownSquare: String?
    private var pointerDownPoint: CGPoint?
    private var pointerDownTime = 0.0
    private var buttonIsDown = false
    private var generation = 0
    private var intentRevision = 0
    private var lastIntent: HoverIntent?
    private var enteredAt = 0.0
    private var inFlight = false
    private var decision: (intent: HoverIntent, warns: Bool, requestedAt: Double)?
    private let captureFreshness = 1.8
    private(set) var status = "Waiting for a board"
    var enabled = true

    init(white: Bool, executable: URL? = nil) {
        self.white = white
        self.executable = executable
        session = FocusSession(white: white, executable: executable)
    }

    func clear(white: Bool? = nil) {
        if let white { self.white = white }
        generation += 1
        session = FocusSession(white: self.white, executable: executable)
        forgetFrame()
        display = nil
        inFlight = false
    }

    func forgetFrame() {
        generation += 1
        frame = nil
        capturedAt = 0
        selectionCapturedAt = 0
        marks = nil
        selection = VisibleSelection()
        selectedSource = nil
        selectedAt = 0
        sourcePlacement = nil
        sourceEmptyReads = 0
        pointerDownSquare = nil
        pointerDownPoint = nil
        buttonIsDown = false
        inFlight = false
        status = "Searching for a board"
        lastIntent = nil
        decision = nil
        badge.hide()
    }

    func inspect(_ board: CapturedBoard, capturedAt: Double) async {
        if display != nil && (display != board.displayID || frame.map({ !$0.intersects(board.frame) }) == true) {
            clear()
        }
        display = board.displayID
        frame = board.frame
        self.capturedAt = capturedAt
        marks = board.marks
        let interactionTicket = intentRevision
        let source = selectedSource
        let ticket = generation
        let result = await session.inspect(board)
        guard ticket == generation else { return }
        guard selectedAt <= capturedAt || selectedAt == 0 else { return }
        if interactionTicket == intentRevision, let source {
            if sourcePlacement == nil {
                sourcePlacement = result.placement
            } else if let selectedPlacement = sourcePlacement,
                      let nextPlacement = result.placement,
                      selectedPlacement != nextPlacement {
                clearClickedSource()
            } else if board.marks?.occupant(at: source, whiteAtBottom: white) == .empty {
                sourceEmptyReads += 1
                if sourceEmptyReads >= 2 { clearClickedSource() }
            } else {
                sourceEmptyReads = 0
            }
        }
        selection = result
        selectionCapturedAt = capturedAt
        status = result.status
    }

    func pointerDown(at point: CGPoint, time: Double) {
        buttonIsDown = true
        pointerDownPoint = point
        pointerDownTime = time
        intentRevision += 1
        lastIntent = nil
        decision = nil
        badge.hide()
        guard let frame, time - capturedAt <= captureFreshness,
              let square = BoardCoordinates.square(at: point, in: frame, whiteAtBottom: white) else {
            clearClickedSource()
            pointerDownSquare = nil
            return
        }
        pointerDownSquare = square
    }

    func pointerUp(at point: CGPoint, time: Double) {
        defer {
            buttonIsDown = false
            pointerDownSquare = nil
            pointerDownPoint = nil
            pointerDownTime = 0
        }

        guard let frame,
              let downPoint = pointerDownPoint,
              let downSquare = pointerDownSquare,
              let upSquare = BoardCoordinates.square(at: point, in: frame, whiteAtBottom: white),
              time >= pointerDownTime,
              time - capturedAt <= captureFreshness,
              downSquare == upSquare,
              hypot(point.x - downPoint.x, point.y - downPoint.y) < 8 else {
            clearClickedSource()
            return
        }

        if selectedSource == upSquare {
            clearClickedSource()
            return
        }

        switch occupant(at: upSquare) {
        case .empty:
            clearClickedSource()
        case .white where !white, .black where white:
            clearClickedSource()
        case .white, .black:
            let isTrackedTarget = selectedSource.map { source in
                selection.legalMoves.contains { $0 == source + upSquare }
            } ?? false
            if selectedSource != nil && isTrackedTarget {
                clearClickedSource()
            } else {
                selectClickedSource(upSquare, time: time)
            }
        case .unknown:
            if selectedSource != nil {
                clearClickedSource()
            } else {
                selectClickedSource(upSquare, time: time)
            }
        }
    }

    func readPointer(
        at point: CGPoint? = NSEvent.mouseLocation,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) -> Readout {
        guard let frame, now - capturedAt <= captureFreshness else { return idle() }
        let hover = point.flatMap { BoardCoordinates.square(at: $0, in: frame, whiteAtBottom: white) }
        let source = buttonIsDown ? nil : selectedSource
        var readout = Readout()
        if let source {
            let pieceName = selection.placement
                .flatMap { FocusSession.piece(at: source, in: $0) }
                .flatMap(FocusSession.pieceName)
            let name = [pieceName, source].compactMap { $0 }.joined(separator: " ")
            readout.detail = "Selected " + name
            readout.title = source
        }
        if let hover {
            readout.detail = source == nil ? "Cursor on " + hover : readout.detail + " · cursor on " + hover
            readout.title = source.map { $0 == hover ? hover : $0 + " → " + hover } ?? hover
        }
        guard enabled, let source, let hover, let position = selection.placement,
              !selection.isTracking || selection.legalMoves.contains(where: {
                  $0 == source + hover || $0.hasPrefix(source + hover)
              }) else {
            lastIntent = nil
            decision = nil
            badge.hide()
            return readout
        }

        let intent = HoverIntent(placement: position, source: source, target: hover)
        if intent != lastIntent {
            lastIntent = intent
            enteredAt = now
            decision = nil
            badge.hide()
            intentRevision += 1
        }
        if let decision, decision.intent == intent {
            // Show a result only after a subsequent capture reconfirms the same board and source.
            if decision.warns && capturedAt > decision.requestedAt {
                badge.show(near: frame)
                readout.warning = true
            }
        } else if !inFlight && now - enteredAt >= 0.08 {
            inFlight = true
            let ticket = generation
            let interactionTicket = intentRevision
            let worker = session
            Task {
                do {
                    let warns = try await worker.review(intent)
                    guard ticket == generation, interactionTicket == intentRevision else {
                        if ticket == generation { inFlight = false }
                        return
                    }
                    if lastIntent == intent { decision = (intent, warns, now) }
                } catch {
                    if ticket == generation, interactionTicket == intentRevision {
                        enteredAt = ProcessInfo.processInfo.systemUptime + 0.75
                        status = "Reconnecting to Stockfish"
                    }
                }
                if ticket == generation { inFlight = false }
            }
        }
        return readout
    }

    private func idle() -> Readout {
        clearClickedSource()
        lastIntent = nil
        decision = nil
        badge.hide()
        return Readout()
    }

    private func clearClickedSource() {
        if selectedSource != nil || lastIntent != nil {
            intentRevision += 1
        }
        selectedSource = nil
        selectedAt = 0
        sourcePlacement = nil
        sourceEmptyReads = 0
        lastIntent = nil
        decision = nil
        badge.hide()
    }

    private func selectClickedSource(_ square: String, time: Double) {
        selectedSource = square
        selectedAt = time
        sourcePlacement = selectionCapturedAt == capturedAt && time <= capturedAt
            ? selection.placement : nil
        sourceEmptyReads = 0
        intentRevision += 1
        lastIntent = nil
        decision = nil
        badge.hide()
    }

    private func occupant(at square: String) -> BoardOccupant {
        if selectionCapturedAt == capturedAt, let placement = selection.placement {
            guard let piece = FocusSession.piece(at: square, in: placement) else { return .empty }
            return FocusSession.isWhite(piece) ? .white : .black
        }
        return marks?.occupant(at: square, whiteAtBottom: white) ?? .unknown
    }
}
