import Foundation
import ChessAnalyzerCore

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

    func loadGames(platform: Platform, username: String) -> [GameRecord] {
        let directory = gamesDirectory(platform: platform, username: username)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else {
            return []
        }
        var games: [GameRecord] = []
        for url in contents where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url),
               let game = try? JSONDecoder().decode(GameRecord.self, from: data) {
                games.append(game)
            }
        }
        return games.sorted { ($0.endTime ?? .distantPast) > ($1.endTime ?? .distantPast) }
    }

    /// Save games, returning only those that are new (by id) or changed.
    @discardableResult
    func saveGames(platform: Platform, username: String, _ games: [GameRecord]) throws -> Int {
        let directory = gamesDirectory(platform: platform, username: username)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // Existing ids, to count additions.
        var existing = Set<String>()
        if let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in contents {
                if let data = try? Data(contentsOf: url),
                   let game = try? JSONDecoder().decode(GameRecord.self, from: data) {
                    existing.insert(game.id)
                }
            }
        }

        let encoder = JSONEncoder()
        var added = 0
        for game in games {
            let isNew = !existing.contains(game.id)
            let data = try encoder.encode(game)
            try data.write(to: directory.appendingPathComponent(fileName(for: game.id)), options: .atomic)
            if isNew { added += 1 }
        }
        return added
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

    func deleteProfileData(platform: Platform, username: String) throws {
        for directory in [gamesDirectory(platform: platform, username: username),
                          analysisDirectory(platform: platform, username: username)] {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
    }
}