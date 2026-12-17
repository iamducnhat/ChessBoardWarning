import Foundation

enum PlayerSide: String, CaseIterable {
    case automatic, white, black

    static func load(from defaults: UserDefaults) -> PlayerSide {
        if let stored = defaults.string(forKey: "playerSide"), let side = PlayerSide(rawValue: stored) {
            return side
        }
        let side: PlayerSide
        if defaults.object(forKey: "blackAtBottom") != nil {
            side = defaults.bool(forKey: "blackAtBottom") ? .black : .white
        } else {
            side = .automatic
        }
        side.save(to: defaults)
        return side
    }

    func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: "playerSide")
    }

    var whiteAtBottom: Bool? {
        switch self {
        case .automatic: return nil
        case .white: return true
        case .black: return false
        }
    }
}

struct AutomaticBoardSide {
    private(set) var whiteAtBottom: Bool?
    private var pendingFlip: Bool?

    mutating func observe(_ evidence: Bool?) -> Bool? {
        guard let evidence else { return pendingFlip == nil ? whiteAtBottom : nil }
        if whiteAtBottom != nil, whiteAtBottom != evidence, pendingFlip != evidence {
            pendingFlip = evidence
            return nil
        }
        whiteAtBottom = evidence
        pendingFlip = nil
        return evidence
    }
}
