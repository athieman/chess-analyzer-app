import AVFoundation

/// One selectable text-to-speech voice.
struct SpeechVoiceOption: Identifiable, Hashable {
    /// The AVFoundation voice identifier.
    let id: String
    /// Friendly display name — a common first name, no surname.
    let displayName: String
}

/// The selectable voice catalog: real human-sounding English voices only
/// (novelty voices like Zarvox or Boing are excluded), deduplicated to the
/// best quality available per name — Enhanced/Premium wins over Compact on
/// devices that have them.
enum VoiceCatalog {
    /// Common first names of Apple's English voices, mapped to gender for
    /// future grouping. Names not on this list are never offered.
    private static let knownHumans: Set<String> = [
        // feminine
        "samantha", "ava", "serena", "susan", "allison", "victoria", "karen",
        "moira", "tessa", "zoe", "evie", "ellen", "joanna", "kathy", "mila",
        "sarah", "nora", "alice",
        // masculine
        "alex", "daniel", "aaron", "arthur", "albert", "fred", "junior",
        "jack", "matt", "michael", "tom", "rishi", "ralph", "oliver",
        "george", "william", "charlie", "henry",
    ]

    /// Canonical display casing for a known name.
    private static let displayNames: [String: String] = [
        "samantha": "Samantha", "ava": "Ava", "serena": "Serena", "susan": "Susan",
        "allison": "Allison", "victoria": "Victoria", "karen": "Karen", "moira": "Moira",
        "tessa": "Tessa", "zoe": "Zoe", "evie": "Evie", "ellen": "Ellen",
        "joanna": "Joanna", "kathy": "Kathy", "mila": "Mila", "sarah": "Sarah",
        "nora": "Nora", "alice": "Alice",
        "alex": "Alex", "daniel": "Daniel", "aaron": "Aaron", "arthur": "Arthur",
        "albert": "Albert", "fred": "Fred", "junior": "Junior", "jack": "Jack",
        "matt": "Matt", "michael": "Michael", "tom": "Tom", "rishi": "Rishi",
        "ralph": "Ralph", "oliver": "Oliver", "george": "George", "william": "William",
        "charlie": "Charlie", "henry": "Henry",
    ]

    static let options: [SpeechVoiceOption] = {
        var best: [String: AVSpeechSynthesisVoice] = [:]
        for voice in AVSpeechSynthesisVoice.speechVoices()
        where voice.language.hasPrefix("en") {
            guard let key = knownKey(for: voice) else { continue }
            if let current = best[key], qualityRank(voice) <= qualityRank(current) { continue }
            best[key] = voice
        }
        return best
            .map { SpeechVoiceOption(id: $0.value.identifier,
                                     displayName: displayNames[$0.key] ?? $0.key.capitalized) }
            .sorted { $0.displayName < $1.displayName }
    }()

    /// The whitelisted first-name key of a voice, if its name matches one.
    private static func knownKey(for voice: AVSpeechSynthesisVoice) -> String? {
        let firstToken = voice.name
            .prefix { $0.isLetter || $0 == "'" }
            .lowercased()
        return knownHumans.contains(firstToken) ? firstToken : nil
    }

    private static func qualityRank(_ voice: AVSpeechSynthesisVoice) -> Int {
        switch voice.quality {
        case .premium: return 3
        case .enhanced: return 2
        case .default: return 1
        @unknown default: return 0
        }
    }
}

/// Speaks training feedback with the user's selected voice. Selection lives
/// in UserDefaults ("speechVoiceId"; empty = silent) so the settings picker
/// and this manager stay in sync without shared state.
final class SpeechManager {
    static let shared = SpeechManager()

    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        stop()
        let id = UserDefaults.standard.string(forKey: "speechVoiceId") ?? ""
        guard !id.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: id) else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = 0.5
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}