import Foundation

/// Speed bucket of a game's time control, for the account page's filters.
///
/// The two platforms report differently: chess.com stores the control as
/// "seconds+increment" ("600+0"), Lichess stores a speed name ("blitz").
/// Both normalize to the same buckets so one filter works across platforms.
enum TimeControlCategory: String, CaseIterable, Identifiable {
    case bullet
    case blitz
    case rapid
    case classical
    case correspondence
    /// No time control on record, or an unparseable one.
    case unknown

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bullet: return "Bullet"
        case .blitz: return "Blitz"
        case .rapid: return "Rapid"
        case .classical: return "Classical"
        case .correspondence: return "Correspondence"
        case .unknown: return "Other"
        }
    }

    /// Classify one record's time control.
    static func category(of game: GameRecord) -> TimeControlCategory {
        guard let control = game.timeControl?.trimmingCharacters(in: .whitespaces),
              !control.isEmpty else { return .unknown }
        // Lichess reports the speed name directly.
        let named = control.lowercased()
        for bucket in Self.allCases where bucket != .unknown {
            if named == bucket.rawValue { return bucket }
        }
        // chess.com: total base seconds + increment ("600+0", "0+1" for
        // ultraBullet-style controls with no base time).
        guard let plus = control.firstIndex(of: "+") else { return .unknown }
        guard let base = Int(control[control.startIndex..<plus]) else { return .unknown }
        // Conventional cutoffs on base time.
        if base < 180 { return .bullet }
        if base < 480 { return .blitz }
        if base < 900 { return .rapid }
        return .classical
    }
}