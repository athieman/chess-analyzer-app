import AVFoundation
import Foundation

/// Subtle synthesized effects for moves and captures. The tones are
/// generated as tiny WAV buffers at runtime — no bundled audio assets — and
/// the synthesis is a pure function so tests can verify the output.
final class SoundManager {
    static let shared = SoundManager()

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "soundEffectsEnabled") as? Bool ?? true
    }

    enum Effect: String { case move, capture, check }

    private var players: [Effect: AVAudioPlayer] = [:]
    private let lock = NSLock()

    private init() {}

    func play(_ effect: Effect) {
        guard Self.isEnabled else { return }
        lock.lock()
        let player: AVAudioPlayer
        if let existing = players[effect] {
            player = existing
        } else {
            guard let created = try? AVAudioPlayer(data: Self.wavData(for: effect)) else {
                lock.unlock()
                return
            }
            created.prepareToPlay()
            switch effect {
            case .move: created.volume = 0.3
            case .capture: created.volume = 0.5
            case .check: created.volume = 0.45
            }
            players[effect] = created
            player = created
        }
        lock.unlock()
        player.currentTime = 0
        player.play()
    }

    // MARK: Synthesis

    private static let sampleRate = 22_050

    /// A short WAV for the effect: the move is a soft low thock (a decaying
    /// 180 Hz tone, 90 ms); the capture is a sharper double tap (two 40 ms
    /// bursts of 320 Hz with a silent gap); the check is an ascending two-tone
    /// alert (440 Hz, then a longer 660 Hz) that reads as "attention" rather
    /// than another impact. 16-bit PCM mono.
    static func wavData(for effect: Effect) -> Data {
        let bursts: [(frequency: Double, ms: Int)]
        switch effect {
        case .move:
            bursts = [(180, 90)]
        case .capture:
            bursts = [(320, 40), (0, 25), (320, 40)] // (0 Hz = silence gap)
        case .check:
            bursts = [(440, 55), (0, 20), (660, 75)]
        }
        var samples: [Int16] = []
        samples.reserveCapacity(bursts.reduce(0) { $0 + $1.ms * sampleRate / 1000 })
        for burst in bursts {
            let count = burst.ms * sampleRate / 1000
            for i in 0..<count {
                if burst.frequency == 0 {
                    samples.append(0)
                    continue
                }
                let t = Double(i) / Double(sampleRate)
                // Exponential decay so each tap ends softly; the attack is
                // one sample to avoid a click at the start.
                let envelope = i == 0 ? 1.0 : exp(-6.0 * Double(i) / Double(count))
                let value = sin(2 * .pi * burst.frequency * t) * envelope * 0.6
                samples.append(Int16(max(-1, min(1, value)) * 32_000))
            }
        }
        return wav(samples: samples, sampleRate: sampleRate)
    }

    /// Canonical 44-byte RIFF/WAVE header + raw 16-bit PCM.
    static func wav(samples: [Int16], sampleRate: Int) -> Data {
        var data = Data()
        func append32(_ v: UInt32) {
            withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
        }
        func append16(_ v: UInt16) {
            withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
        }
        let byteRate = UInt32(sampleRate) * 2 // 16-bit mono
        data.append(contentsOf: Array("RIFF".utf8))
        append32(UInt32(36 + samples.count * 2))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        append32(16) // PCM fmt chunk size
        append16(1) // format: PCM
        append16(1) // channels: mono
        append32(UInt32(sampleRate))
        append32(byteRate)
        append16(2) // block align
        append16(16) // bits per sample
        data.append(contentsOf: Array("data".utf8))
        append32(UInt32(samples.count * 2))
        for sample in samples {
            append16(UInt16(bitPattern: sample))
        }
        return data
    }
}