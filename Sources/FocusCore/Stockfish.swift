import Foundation
import Darwin

public struct EngineEvaluation: Equatable, Sendable {
    public let centipawns: Int?
    public let mate: Int?
    public let line: [String]

    public init(centipawns: Int?, mate: Int?, line: [String]) {
        self.centipawns = centipawns
        self.mate = mate
        self.line = line
    }
}

public enum StockfishError: LocalizedError {
    case executableNotFound(URL)
    case launchFailed(String)
    case timedOut
    case engineExited(Int32)
    case invalidHistoryMove(String)
    case malformedResponse(String)

    public var errorDescription: String? {
        switch self {
        case let .executableNotFound(url): return "Stockfish executable not found at \(url.path)."
        case let .launchFailed(message): return "Could not start Stockfish: \(message)"
        case .timedOut: return "Stockfish did not finish within the time limit."
        case let .engineExited(status): return "Stockfish exited with status \(status)."
        case let .invalidHistoryMove(move): return "Invalid UCI chess move in history: \(move)."
        case let .malformedResponse(message): return "Stockfish returned an unexpected response: \(message)"
        }
    }
}

/// One serialized UCI process shared by history-based and single-position analysis.
public final class Stockfish {
    private let executable: URL
    private let lock = NSLock()
    private var process: Process?
    private var input: FileHandle?
    private var output: UCIOutput?
    private let startupTimeout: TimeInterval = 12
    private let searchTimeout: TimeInterval = 0.95
    private let perftTimeout: TimeInterval = 3

    public init(executable: URL) {
        self.executable = executable
    }

    deinit {
        lock.lock()
        stopProcess()
        lock.unlock()
    }

    public func legalMoves(history: [String]) throws -> [String] {
        try legalMoves(history: history, root: "startpos")
    }

    func legalMoves(history: [String], root: String) throws -> [String] {
        try serialized {
            try validate(history: history)
            try ensureStarted()
            guard let input, let output else {
                throw StockfishError.launchFailed("UCI pipes are unavailable.")
            }
            try send("position \(root)\(positionSuffix(history))", to: input)
            try send("go perft 1", to: input)
            var moves = [String]()
            let deadline = Date().addingTimeInterval(perftTimeout)
            while true {
                let line = try output.readLine(until: deadline)
                if line.hasPrefix("Nodes searched:") { return moves }
                if let separator = line.firstIndex(of: ":") {
                    let move = String(line[..<separator])
                    if Self.isMove(move) { moves.append(move) }
                }
                if line.contains("CRITICAL ERROR:") { throw StockfishError.malformedResponse(line) }
            }
        }
    }

    public func evaluate(history: [String]) throws -> EngineEvaluation {
        try evaluate(history: history, root: "startpos")
    }

    func evaluate(history: [String], root: String) throws -> EngineEvaluation {
        try runSearch(history: history, searchMoves: nil, root: root)
            ?? EngineEvaluation(centipawns: nil, mate: nil, line: [])
    }

    public func evaluate(history: [String], restrictedTo moves: [String]) throws -> EngineEvaluation? {
        try evaluate(history: history, restrictedTo: moves, root: "startpos")
    }

    func evaluate(history: [String], restrictedTo moves: [String], root: String) throws -> EngineEvaluation? {
        guard !moves.isEmpty else { return nil }
        return try runSearch(history: history, searchMoves: moves, root: root)
    }

    private func runSearch(history: [String], searchMoves: [String]?, root: String) throws -> EngineEvaluation? {
        return try serialized {
            try validate(history: history)
            for move in searchMoves ?? [] where !Self.isMove(move) {
                throw StockfishError.invalidHistoryMove(move)
            }
            try ensureStarted()
            guard let input, let output else {
                throw StockfishError.launchFailed("UCI pipes are unavailable.")
            }
            try send("position \(root)\(positionSuffix(history))", to: input)
            let rootRestriction = searchMoves.map { " searchmoves " + $0.joined(separator: " ") } ?? ""
            try send("go nodes 60000\(rootRestriction)", to: input)
            var latest: EngineEvaluation?
            let deadline = Date().addingTimeInterval(searchTimeout)
            while true {
                let line = try output.readLine(until: deadline)
                if line.hasPrefix("info ") {
                    if let evaluation = Self.parseInfo(line) { latest = evaluation }
                }
                if line.hasPrefix("bestmove") {
                    return latest
                }
                if line.contains("CRITICAL ERROR:") { throw StockfishError.malformedResponse(line) }
            }
        }
    }

    public func close() {
        lock.lock()
        stopProcess()
        lock.unlock()
    }

    private func serialized<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        do {
            return try body()
        } catch {
            stopProcess()
            throw error
        }
    }

    private func ensureStarted() throws {
        if process?.isRunning == true { return }
        stopProcess()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: executable.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw StockfishError.executableNotFound(executable)
        }
        let child = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        guard fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw StockfishError.launchFailed("Could not disable SIGPIPE for the engine input.")
        }
        child.executableURL = executable
        child.arguments = []
        child.currentDirectoryURL = executable.deletingLastPathComponent()
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        let reader = UCIOutput()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                reader.finish()
            } else {
                reader.append(data)
            }
        }
        child.terminationHandler = { _ in reader.finish() }
        do {
            try child.run()
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            throw StockfishError.launchFailed(error.localizedDescription)
        }
        process = child
        input = stdin.fileHandleForWriting
        output = reader
        try send("uci", to: stdin.fileHandleForWriting)
        try waitFor("uciok", on: reader, timeout: startupTimeout)
        try send("setoption name Threads value 1", to: stdin.fileHandleForWriting)
        try send("setoption name Hash value 16", to: stdin.fileHandleForWriting)
        try send("setoption name MultiPV value 1", to: stdin.fileHandleForWriting)
        try send("isready", to: stdin.fileHandleForWriting)
        try waitFor("readyok", on: reader, timeout: startupTimeout)
    }

    private func waitFor(_ expected: String, on reader: UCIOutput, timeout: TimeInterval) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let line = try reader.readLine(until: deadline)
            if line == expected { return }
            if line.contains("CRITICAL ERROR:") { throw StockfishError.malformedResponse(line) }
        }
    }

    private func send(_ command: String, to file: FileHandle) throws {
        try file.write(contentsOf: Data((command + "\n").utf8))
    }

    private func validate(history: [String]) throws {
        for move in history where !Self.isMove(move) {
            throw StockfishError.invalidHistoryMove(move)
        }
    }

    private func positionSuffix(_ history: [String]) -> String {
        history.isEmpty ? "" : " moves " + history.joined(separator: " ")
    }

    private func stopProcess() {
        guard let process else {
            input = nil
            output = nil
            return
        }
        if process.isRunning {
            try? input?.write(contentsOf: Data("quit\n".utf8))
            process.terminate()
            let deadline = Date().addingTimeInterval(0.35)
            while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
                let killDeadline = Date().addingTimeInterval(0.2)
                while process.isRunning && Date() < killDeadline { Thread.sleep(forTimeInterval: 0.01) }
            }
        }
        if let stdout = process.standardOutput as? Pipe {
            stdout.fileHandleForReading.readabilityHandler = nil
            try? stdout.fileHandleForReading.close()
            output?.finish()
        }
        try? input?.close()
        input = nil
        output = nil
        self.process = nil
    }

    private static func isMove(_ move: String) -> Bool {
        let bytes = Array(move.utf8)
        guard bytes.count == 4 || bytes.count == 5,
              (97...104).contains(bytes[0]), (49...56).contains(bytes[1]),
              (97...104).contains(bytes[2]), (49...56).contains(bytes[3]) else { return false }
        return bytes.count == 4 || [113, 114, 98, 110].contains(bytes[4])
    }

    private static func parseInfo(_ line: String) -> EngineEvaluation? {
        let fields = line.split(separator: " ").map(String.init)
        guard let scoreIndex = fields.firstIndex(of: "score"),
              scoreIndex + 2 < fields.count,
              !fields.contains("lowerbound"),
              !fields.contains("upperbound"),
              let rawScore = Int(fields[scoreIndex + 2]) else { return nil }
        let centipawns: Int?
        let mate: Int?
        switch fields[scoreIndex + 1] {
        case "cp": centipawns = rawScore; mate = nil
        case "mate": centipawns = nil; mate = rawScore
        default: return nil
        }
        let pvIndex = fields.firstIndex(of: "pv")
        let moves = pvIndex.map {
            fields.dropFirst($0 + 1).filter { isMove($0) }
        } ?? []
        let depthIndex = fields.firstIndex(of: "depth")
        let zeroDepth = depthIndex.map { $0 + 1 < fields.count && fields[$0 + 1] == "0" } ?? false
        guard !moves.isEmpty || (zeroDepth && rawScore == 0) else { return nil }
        return EngineEvaluation(centipawns: centipawns, mate: mate, line: moves)
    }
}

private final class UCIOutput {
    private let condition = NSCondition()
    private var bytes = Data()
    private var lines = [String]()
    private var finished = false

    func append(_ data: Data) {
        condition.lock()
        bytes.append(data)
        while let newline = bytes.firstIndex(of: 10) {
            let lineData = bytes[..<newline]
            bytes.removeSubrange(...newline)
            lines.append(String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .newlines))
        }
        condition.broadcast()
        condition.unlock()
    }

    func readLine(until deadline: Date) throws -> String {
        condition.lock()
        defer { condition.unlock() }
        while lines.isEmpty {
            guard !finished else { throw StockfishError.engineExited(-1) }
            if !condition.wait(until: deadline) { throw StockfishError.timedOut }
        }
        return lines.removeFirst()
    }

    func finish() {
        condition.lock()
        finished = true
        condition.broadcast()
        condition.unlock()
    }
}
