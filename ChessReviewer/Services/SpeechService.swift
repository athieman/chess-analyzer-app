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
        "moira", "nicky", "tessa", "zoe", "evie", "ellen", "joanna", "kathy",
        "mila", "sarah", "nora", "alice",
        // masculine
        "alex", "daniel", "aaron", "arthur", "albert", "fred", "junior",
        "jack", "matt", "michael", "tom", "rishi", "ralph", "oliver",
        "george", "william", "charlie", "henry",
    ]

    /// Canonical display casing for a known name.
    private static let displayNames: [String: String] = [
        "samantha": "Samantha", "ava": "Ava", "serena": "Serena", "susan": "Susan",
        "allison": "Allison", "victoria": "Victoria", "karen": "Karen",
        // Tessa (en-ZA) was once replaced by Nicky (en-US) for having a
        // common American name; it is back by request, and the two coexist
        // (distinct names, no display collision).
        "nicky": "Nicky", "tessa": "Tessa", "zoe": "Zoe", "evie": "Evie", "ellen": "Ellen",
        "joanna": "Joanna", "kathy": "Kathy", "mila": "Mila", "sarah": "Sarah",
        "nora": "Nora", "alice": "Alice",
        // Moira is renamed to Molly: display names stay common American
        // first names throughout.
        "moira": "Molly",
        // Daniel is renamed to William: Apple's own William voice is not
        // part of the standard voice set most iPhones ship with, so the
        // name would never appear in the picker otherwise. Daniel is
        // present on every device, guaranteeing a William.
        "alex": "Alex", "daniel": "William", "aaron": "Aaron", "arthur": "Arthur",
        "albert": "Albert", "fred": "Fred", "jack": "Jack",
        "matt": "Matt", "michael": "Michael", "tom": "Tom",
        "ralph": "Ralph", "oliver": "Oliver", "george": "George", "william": "William",
        // Junior → Jim and Rishi → Ryan: same reasoning as Moira → Molly.
        "junior": "Jim", "rishi": "Ryan",
        "charlie": "Charlie", "henry": "Henry",
    ]

    /// Whether the device has any Premium-quality English voice installed.
    /// Premium voices sound markedly more natural than the defaults; they
    /// are downloads (Settings → Accessibility → Spoken Content → Voices),
    /// which no API can trigger, so the settings screen offers guidance
    /// when none are present.
    static let hasPremiumVoices: Bool = {
        AVSpeechSynthesisVoice.speechVoices().contains {
            $0.language.hasPrefix("en") && $0.quality == .premium
        }
    }()

    static let options: [SpeechVoiceOption] = {
        var best: [String: AVSpeechSynthesisVoice] = [:]
        for voice in AVSpeechSynthesisVoice.speechVoices()
        where voice.language.hasPrefix("en") {
            // Catalog names only: user-created Personal Voices are excluded
            // on purpose — an app-wide voice should not be anyone's recorded
            // voice.
            guard let key = knownKey(for: voice) else { continue }
            if let current = best[key], qualityRank(voice) <= qualityRank(current) { continue }
            best[key] = voice
        }
        // Collapse entries that share a display name: a renamed voice can
        // collide with Apple's native voice of that name, and the picker
        // must never offer two "William"s. The native match wins.
        var byDisplay: [String: (key: String, voice: AVSpeechSynthesisVoice)] = [:]
        for (key, voice) in best {
            let display = displayNames[key] ?? key.capitalized
            if let current = byDisplay[display] {
                let native = display.lowercased()
                if key == native && current.key != native {
                    byDisplay[display] = (key, voice)
                }
                continue
            }
            byDisplay[display] = (key, voice)
        }
        return byDisplay
            .map { SpeechVoiceOption(id: $0.value.voice.identifier, displayName: $0.key) }
            .sorted { $0.displayName < $1.displayName }
    }()

    /// Personal Voices are deliberately not offered (an app-wide voice
    /// should not be anyone's recorded voice). Playback also refuses them,
    /// so a selection stored before they were disabled goes silent.
    static func isExcludedPersonalVoice(_ voice: AVSpeechSynthesisVoice) -> Bool {
        voice.name.lowercased().contains("personal voice")
    }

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

/// Renders chess text for speech: SAN tokens become spoken phrases so the
/// voice says "Knight captures f7, checkmate" instead of spelling letters.
/// Tokens are accepted in both notational cases: display code capitalizes
/// pawn moves ("Axb5"), and the voice must still never read an "x".
enum SpeechText {
    /// One SAN token as a spoken phrase: "Nf6" → "Knight to f6",
    /// "Qxf7#" → "Queen captures f7, checkmate", "O-O" → "short castling",
    /// "axb5"/"Axb5" → "pawn captures b5".
    static func spokenForm(of san: String) -> String {
        if san == "O-O" { return "short castling" }
        if san == "O-O-O" { return "long castling" }

        var s = san
        var suffix = ""
        if s.hasSuffix("#") { suffix = ", checkmate"; s.removeLast() }
        else if s.hasSuffix("+") { suffix = ", check"; s.removeLast() }

        // Promotion piece, if any.
        var promotionPiece: String?
        if let eq = s.firstIndex(of: "=") {
            promotionPiece = String(s[s.index(after: eq)...])
            s = String(s[..<eq])
        }
        let promotion = promotionPiece.map { ", promotes to " + pieceName($0) } ?? ""

        // Destination is the trailing file+rank.
        guard s.count >= 2, let last = s.last, last.isNumber else { return san + suffix }
        let destination = String(s.suffix(2))
        let body = String(s.dropLast(2)) // piece, disambiguation, capture marker

        if body.isEmpty {
            // A quiet pawn move ("a4"/"A4", with or without a check mark):
            // say the file as its letter name so the voice never reads it
            // with the English article "a".
            if promotionPiece == nil, s.count == 2,
               let file = s.first,
               ("a"..."h").contains(Character(file.lowercased())),
               let rank = s.last, rank.isNumber {
                return "\(spokenFile(Character(file.lowercased()))) \(rank)" + suffix
            }
            // Bare promotion ("e8=Q") or unrecognized shape.
            guard let piece = promotionPiece else { return san + suffix }
            return "promotes to \(pieceName(piece)) on \(spokenSquare(destination))" + suffix
        }
        if body.contains("x"), let first = body.first {
            // Pawn captures, in either case. Uppercase B is the exception:
            // capitalized, it is indistinguishable from the bishop, which
            // the piece branch below reads as such.
            if ("a"..."h").contains(Character(first.lowercased())), first != "B" {
                return "pawn captures \(spokenSquare(destination))" + promotion + suffix
            }
            if "KRQBN".contains(first) {
                return "\(pieceName(String(first))) captures \(spokenSquare(destination))" + promotion + suffix
            }
            return san + suffix
        }
        if let first = body.first, "KRQBN".contains(first) {
            return "\(pieceName(String(first))) to \(spokenSquare(destination))" + promotion + suffix
        }
        return san + suffix // quiet pawn move ("e4") reads fine as-is
    }

    /// A destination square with its a-file pronounced as the letter name:
    /// "a4" → "ay 4", never the English article "a four". Only the a-file
    /// collides with a word — "f6" already reads as "f six" — so every
    /// other destination passes through untouched.
    private static func spokenSquare(_ square: String) -> String {
        guard let first = square.first, "aA".contains(first),
              square.count >= 2 else { return square }
        return "eigh \(square.dropFirst())"
    }

    /// Pronounce a SAN file letter as its letter name, so speech synthesis
    /// says "ay" rather than the English article "a".
    private static func spokenFile(_ letter: Character) -> String {
        switch letter {
        // "ay" is a dictionary word and voices (including premium ones)
        // render it /aɪ/ ("eye"); "eigh" is not, so they fall back to
        // phonetics and say the letter name /eɪ/ — verified by ear
        // against the user's premium voice.
        case "a": return "eigh"
        case "b": return "bee"
        case "c": return "see"
        case "d": return "dee"
        case "e": return "e"
        // "eff" gets spelled out letter-by-letter ("e f f") by some
        // voices; "ef" is the respelling that reliably reads as one
        // /ɛf/ syllable.
        case "f": return "ef"
        case "g": return "jee"
        case "h": return "aitch"
        default: return String(letter)
        }
    }

    /// Replace SAN tokens inside running prose (explanations) with spoken
    /// forms, in both notational cases: pawn captures ("axb5"/"Axb5") become
    /// "... captures ..." and quiet pawn moves get the letter-name
    /// treatment; plain words pass through untouched.
    static func convertingSAN(in text: String) -> String {
        var working = text

        // Pawn captures first ("Axb5" → "ay captures b5"). Uppercase B is
        // excluded: capitalized it is indistinguishable from the bishop,
        // which the piece pass below reads as such.
        let pawnCapturePattern =
            "(?<![A-Za-z0-9])([a-hACDEFGH])x([a-h][1-8])([+#]?)(?![A-Za-z0-9])"
        if let regex = try? NSRegularExpression(pattern: pawnCapturePattern) {
            let ns = working as NSString
            let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var out = ""
                var cursor = 0
                for match in matches {
                    out += ns.substring(with: NSRange(location: cursor,
                                                      length: match.range.location - cursor))
                    let file = Character(ns.substring(with: match.range(at: 1)).lowercased())
                    let dest = ns.substring(with: match.range(at: 2))
                    let marks = ns.substring(with: match.range(at: 3))
                    let speech: String
                    if marks == "+" { speech = ", check" } else if marks == "#" { speech = ", checkmate" } else { speech = "" }
                    out += "\(spokenFile(file)) captures \(spokenSquare(dest))" + speech
                    cursor = match.range.location + match.range.length
                }
                out += ns.substring(from: cursor)
                working = out
            }
        }

        // Quiet pawn moves ("a4" → "ay 4"; capitalized "B5" too); the piece
        // pass below cannot match the substituted text.
        let pawnPattern = "(?<![A-Za-z0-9])([a-hA-H][1-8])([+#]?)(?![0-9A-Za-z])"
        if let pawnRegex = try? NSRegularExpression(pattern: pawnPattern) {
            let ns = working as NSString
            let pawnMatches =
                pawnRegex.matches(in: working, range: NSRange(location: 0, length: ns.length))
            if !pawnMatches.isEmpty {
                var out = ""
                var cursor = 0
                for match in pawnMatches {
                    out += ns.substring(with: NSRange(location: cursor,
                                                      length: match.range.location - cursor))
                    // Group 1 is the whole "a4" token; the file is its first
                    // character, the rank its second.
                    let file = ns.substring(with: match.range(at: 1)).lowercased().first!
                    let rank = ns.substring(with: NSRange(location: match.range.location + 1, length: 1))
                    let marks = ns.substring(with: match.range(at: 2))
                    let speech: String
                    if marks == "+" { speech = ", check" } else if marks == "#" { speech = ", checkmate" } else { speech = "" }
                    out += "\(spokenFile(file)) \(rank)" + speech
                    cursor = match.range.location + match.range.length
                }
                out += ns.substring(from: cursor)
                working = out
            }
        }

        let pattern =
            "(?<![A-Za-z])(?:O-O-O|O-O|[KNBRQ][a-h1-8]?x?[a-h][1-8](?:=[QRBN])?[+#]?)(?![A-Za-z])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return working }
        let nsText = working as NSString
        let matches = regex.matches(in: working, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return working }

        var result = ""
        var cursor = 0
        for match in matches {
            result += nsText.substring(with: NSRange(location: cursor,
                                                     length: match.range.location - cursor))
            result += spokenForm(of: nsText.substring(with: match.range))
            cursor = match.range.location + match.range.length
        }
        result += nsText.substring(from: cursor)
        return result
    }

    private static func pieceName(_ letter: String) -> String {
        switch letter.uppercased() {
        case "K": return "King"
        case "Q": return "Queen"
        case "R": return "Rook"
        case "B": return "Bishop"
        case "N": return "Knight"
        case "P": return "pawn"
        default: return letter
        }
    }
}

/// Speaks training feedback with the user's selected voice. Selection lives
/// in UserDefaults ("speechVoiceId"; empty = silent) so the settings picker
/// and this manager stay in sync without shared state.
final class SpeechManager {
    static let shared = SpeechManager()

    private let synthesizer = AVSpeechSynthesizer()

    /// Pause between sentences, in seconds. One long utterance runs
    /// together; short breaths between sentences sound far more natural.
    private let sentencePause: TimeInterval = 0.22

    func speak(_ text: String) {
        stop()
        let id = UserDefaults.standard.string(forKey: "speechVoiceId") ?? ""
        guard !id.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: id) else { return }
        // Personal Voices are not offered in the picker; a selection stored
        // before they were disabled must not keep speaking either.
        guard !VoiceCatalog.isExcludedPersonalVoice(voice) else { return }
        // Sentence by sentence with a small pause between them; the
        // synthesizer queues the utterances in order.
        for sentence in SpeechManager.sentences(in: text) {
            let utterance = AVSpeechUtterance(string: sentence)
            utterance.voice = voice
            utterance.rate = 0.5
            utterance.postUtteranceDelay = sentencePause
            synthesizer.speak(utterance)
        }
    }

    /// Split text at sentence-clause boundaries. Chess feedback is short
    /// declarative prose, so punctuation splitting is enough; abbreviations
    /// that could confuse a splitter do not occur in these strings.
    static func sentences(in text: String) -> [String] {
        text
            .split { ".;:!?".contains($0) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}
/// Spoken feedback with variety: the voice should not deliver the same
/// congratulation or "not quite" every single time. Pools are drawn at
/// random per answer.
enum SpeechPhrases {
    static let congratulations = [
        "Great find.",
        "Nice find.",
        "Well spotted.",
        "That's the move.",
        "Exactly right.",
        "Perfect.",
        "Good eye.",
        "Brilliant.",
    ]

    static let notQuite = [
        "Not quite.",
        "Close.",
        "That doesn't quite work.",
        "Hmm, not this time.",
        "Almost.",
        "Not the best move.",
    ]

    static func randomCongratulation() -> String {
        congratulations.randomElement() ?? "Great find."
    }

    static func randomNotQuite() -> String {
        notQuite.randomElement() ?? "Not quite."
    }
}
