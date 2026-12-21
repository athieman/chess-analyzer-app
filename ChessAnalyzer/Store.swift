import Foundation

/// JSON-file persistence: profiles in one index file, one file per game and
/// per game analysis underneath platform/user directories. Simple, auditable,
/// and good enough for thousands of games with lazy loading.
actor Store {
    let baseURL: URL

    init(baseURL: URL? = nil) {
        if let baseURL {
            self.baseURL = baseURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.baseURL = appSupport.appendingPathComponent("ChessAnalyzer", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.baseURL, withIntermediateDirectories: true)
    }

    // MARK: Profiles

    private var profilesURL: URL { baseURL.appendingPathComponent("profiles.json") }

    func loadProfiles() -> [PlayerProfile] {
        guard let data = try? Data(contentsOf: profilesURL),
              let profiles = try? JSONDecoder().decode([PlayerProfile].self, from: data) else {
            return []
        }
        return profiles
    }

    func saveProfiles(_ profiles: [PlayerProfile]) throws {
        let data = try JSONEncoder().encode(profiles)
        try data.write(to: profilesURL, options: .atomic)
    }

    // MARK: Games

    private func gamesDirectory(platform: Platform, username: String) -> URL {
        baseURL
            .appendingPathComponent("games", isDirectory: true)
            .appendingPathComponent(platform.rawValue, isDirectory: true)
            .appendingPathComponent(Self.slug(username), isDirectory: true)
    }

    private func analysisDirectory(platform: Platform, username: String) -> URL {
        baseURL
            .appendingPathComponent("analysis", isDirectory: true)
            .appendingPathComponent(platform.rawValue, isDirectory: true)
            .appendingPathComponent(Self.slug(username), isDirectory: true)
    }

    /// Filesystem-safe stand-in for a username.
    static func slug(_ username: String) -> String {
        let lowered = username.lowercased()
        return String(lowered.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }

    /// Game ids can contain URL characters (chess.com); sanitise for filenames.
    private func fileName(for id: String) -> String {
        Self.slug(id) + ".json"
    }

    /// All stored games, newest first. Files are read and decoded in
    /// parallel: an archive-sized account is tens of thousands of small
    /// JSON files, and decoding them one at a time took ten-plus seconds
    /// on launch, during which the account page looked empty.
    func loadGames(platform: Platform, username: String) async -> [GameRecord] {
        let directory = gamesDirectory(platform: platform, username: username)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else {
            return []
        }
        let urls = contents.filter { $0.pathExtension == "json" }
        return await withTaskGroup(of: GameRecord?.self) { group in
            for url in urls {
                group.addTask {
                    guard let data = try? Data(contentsOf: url) else { return nil }
                    return try? JSONDecoder().decode(GameRecord.self, from: data)
                }
            }
            var games: [GameRecord] = []
            for await game in group {
                if let game { games.append(game) }
            }
            return games.sorted { ($0.endTime ?? .distantPast) > ($1.endTime ?? .distantPast) }
        }
    }

    /// Save games, overwriting records with the same id.
    ///
    /// This used to scan and decode every existing file first, to count how
    /// many games were "new" — a number no caller read. For a large account
    /// that was tens of thousands of file reads and decodes on every sync,
    /// for nothing.
    func saveGames(platform: Platform, username: String, _ games: [GameRecord]) throws {
        let directory = gamesDirectory(platform: platform, username: username)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        for game in games {
            let data = try encoder.encode(game)
            try data.write(to: directory.appendingPathComponent(fileName(for: game.id)), options: .atomic)
        }
    }

    // MARK: Analysis

    func loadAnalysis(platform: Platform, username: String, gameId: String) -> GameAnalysis? {
        let url = analysisDirectory(platform: platform, username: username)
            .appendingPathComponent(fileName(for: gameId))
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(GameAnalysis.self, from: data)
    }

    func saveAnalysis(platform: Platform, username: String, gameId: String, analysis: GameAnalysis) throws {
        let directory = analysisDirectory(platform: platform, username: username)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(analysis)
        try data.write(to: directory.appendingPathComponent(fileName(for: gameId)), options: .atomic)
    }

    /// Delete analysis files that a different engine build produced
    /// (their `engineInfo` stamp differs) or that are older than `maxAge`
    /// seconds by file modification time. Runs at launch so caches that are
    /// logically invalidated still occupy disk forever otherwise. Returns
    /// the number of files removed.
    func pruneAnalyses(engineStamp: String, maxAge: TimeInterval) -> Int {
        let root = baseURL.appendingPathComponent("analysis", isDirectory: true)
        guard let platformDirs = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil
        ) else { return 0 }
        var removed = 0
        let now = Date().timeIntervalSince1970
        for platformDir in platformDirs {
            guard let userDirs = try? FileManager.default.contentsOfDirectory(
                at: platformDir, includingPropertiesForKeys: nil
            ) else { continue }
            for userDir in userDirs {
                guard let files = try? FileManager.default.contentsOfDirectory(
                    at: userDir, includingPropertiesForKeys: [.contentModificationDateKey]
                ) else { continue }
                for url in files where url.pathExtension == "json" {
                    var stale = false
                    if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                       let modified = values.contentModificationDate,
                       now - modified.timeIntervalSince1970 > maxAge {
                        stale = true
                    }
                    if !stale, let data = try? Data(contentsOf: url),
                       let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let info = object["engineInfo"] as? String {
                        // Same rule as GameAnalysis.isStaleForBuild: the
                        // stamp is everything before the '/' separator.
                        let stamp = info.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
                        stale = stamp != engineStamp
                    }
                    if stale {
                        try? FileManager.default.removeItem(at: url)
                        removed += 1
                    }
                }
            }
        }
        return removed
    }

    func deleteProfileData(platform: Platform, username: String) throws {
        for directory in [gamesDirectory(platform: platform, username: username),
                          analysisDirectory(platform: platform, username: username)] {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
    }
}

// MARK: - Codable conformance for the UniFFI-generated analysis types
//
// The bindings are compiled into the app target and don't conform to Codable,
// so persistence gets hand-written conformance here. Analyses on disk are
// kept forward-compatible: unknown classification keys decode to nil rather
// than failing the whole file.

/// Parse a stored classification key; nil for keys from a newer engine build.
private func lenientClassification(_ key: String) -> MoveClassification? {
    switch key {
    case "book": return .book
    case "brilliant": return .brilliant
    case "best": return .best
    case "excellent": return .excellent
    case "good": return .good
    case "inaccuracy": return .inaccuracy
    case "mistake": return .mistake
    case "blunder": return .blunder
    default: return nil
    }
}

extension MoveClassification: Codable {
    public init(from decoder: Decoder) throws {
        let key = try decoder.singleValueContainer().decode(String.self)
        guard let classification = lenientClassification(key) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath,
                                      debugDescription: "Unknown move classification '\(key)'"))
        }
        self = classification
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(key)
    }
}

extension MoveAssessment: Codable {
    private enum CodingKeys: String, CodingKey {
        case ply, color, uci, san
        case evalBeforeCp, evalAfterCp, cpLoss
        case classification, bestUci, bestSan, explanation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Tolerate unknown classifications from a newer engine build.
        let classification = (try? c.decode(String.self, forKey: .classification))
            .flatMap(lenientClassification)
        self.init(
            ply: try c.decode(UInt32.self, forKey: .ply),
            color: try c.decode(String.self, forKey: .color),
            uci: try c.decode(String.self, forKey: .uci),
            san: try c.decode(String.self, forKey: .san),
            evalBeforeCp: try c.decode(Int32.self, forKey: .evalBeforeCp),
            evalAfterCp: try c.decode(Int32.self, forKey: .evalAfterCp),
            cpLoss: try c.decode(Int32.self, forKey: .cpLoss),
            classification: classification,
            bestUci: try c.decodeIfPresent(String.self, forKey: .bestUci),
            bestSan: try c.decodeIfPresent(String.self, forKey: .bestSan),
            explanation: try c.decodeIfPresent(String.self, forKey: .explanation)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ply, forKey: .ply)
        try c.encode(color, forKey: .color)
        try c.encode(uci, forKey: .uci)
        try c.encode(san, forKey: .san)
        try c.encode(evalBeforeCp, forKey: .evalBeforeCp)
        try c.encode(evalAfterCp, forKey: .evalAfterCp)
        try c.encode(cpLoss, forKey: .cpLoss)
        try c.encodeIfPresent(classification, forKey: .classification)
        try c.encodeIfPresent(bestUci, forKey: .bestUci)
        try c.encodeIfPresent(bestSan, forKey: .bestSan)
        try c.encodeIfPresent(explanation, forKey: .explanation)
    }
}

extension GameAnalysis: Codable {
    private enum CodingKeys: String, CodingKey {
        case engineInfo, analyzedAtMs, plies, accuracyWhite, accuracyBlack
        case countsWhite, countsBlack
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            engineInfo: try c.decode(String.self, forKey: .engineInfo),
            analyzedAtMs: try c.decode(Int64.self, forKey: .analyzedAtMs),
            plies: try c.decode([MoveAssessment].self, forKey: .plies),
            accuracyWhite: try c.decodeIfPresent(Double.self, forKey: .accuracyWhite),
            accuracyBlack: try c.decodeIfPresent(Double.self, forKey: .accuracyBlack),
            countsWhite: try c.decode([String: UInt32].self, forKey: .countsWhite),
            countsBlack: try c.decode([String: UInt32].self, forKey: .countsBlack)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(engineInfo, forKey: .engineInfo)
        try c.encode(analyzedAtMs, forKey: .analyzedAtMs)
        try c.encode(plies, forKey: .plies)
        try c.encodeIfPresent(accuracyWhite, forKey: .accuracyWhite)
        try c.encodeIfPresent(accuracyBlack, forKey: .accuracyBlack)
        try c.encode(countsWhite, forKey: .countsWhite)
        try c.encode(countsBlack, forKey: .countsBlack)
    }
}