import Foundation
import AVFoundation

/// Detects the wake word (“Hey Claude” or “Claudi”) in the speech recognition text
/// and returns the rest of the sentence as the command.
///
/// “Claude” alone is deliberately not enough – otherwise every conversation *about* Claude would trigger it.
/// The list contains typical mishearings by the speech recognizer, including German ones (“Hey Cloud”, “Klaudi”).
enum WakeWord {
    struct Match: Equatable {
        /// The actual command starts here in the original text
        let commandStart: String.Index
    }

    /// Word sequences (already normalized: lowercase, no accents)
    static let phrases: [[String]] = [
        ["hey", "claude"], ["hey", "cloud"], ["hey", "claud"], ["hey", "klaud"], ["hey", "clod"], ["hey", "klod"],
        ["hey", "claudi"], ["hey", "klaudi"],
        ["oye", "claude"], ["oye", "claud"], ["oye", "clod"], ["oye", "claudi"], ["ey", "claude"], ["ei", "claude"], ["hola", "claude"],
        ["hi", "claude"], ["hallo", "claude"], ["hello", "claude"], ["ok", "claude"], ["okay", "claude"], ["he", "claude"], ["hei", "claude"],
        ["claudi"], ["klaudi"], ["claudie"], ["klaudie"], ["clodi"], ["glaudi"],
    ]

    /// Helps the speech recognizer spell these words correctly
    static let contextualStrings = ["Hey Claude", "Oye Claude", "Claude", "Claudi"]

    /// Display text in the app
    static let displayName = "“Hey Claude”, “Oye Claude” or “Claudi”"

    static func normalize(_ word: String) -> String {
        word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US")).lowercased()
    }

    /// Earliest wake word in the text, or nil
    static func match(in text: String) -> Match? {
        var words: [(word: String, range: Range<String.Index>)] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { substring, range, _, _ in
            if let substring { words.append((normalize(substring), range)) }
        }
        for start in words.indices {
            for phrase in phrases where start + phrase.count <= words.count {
                let candidate = words[start..<(start + phrase.count)].map(\.word)
                if candidate == phrase {
                    return Match(commandStart: words[start + phrase.count - 1].range.upperBound)
                }
            }
        }
        return nil
    }

    /// Command after the wake word, without leading punctuation (“Hey Claude, what do you see?” → “what do you see?”)
    static func command(in text: String) -> String? {
        guard let match = match(in: text) else { return nil }
        let trimSet = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        return String(text[match.commandStart...]).trimmingCharacters(in: trimSet)
    }
}

/// Short two-tone chime as “I'm listening” feedback – generated in memory
/// and played over the active audio route (so also through the glasses).
@MainActor
final class Chime {
    static let shared = Chime()
    private var player: AVAudioPlayer?
    /// Rising two-tone: "I'm listening"
    private let listenWAV = Chime.makeWAV(tones: [(784, 0.09), (1175, 0.13)], level: 0.45, fadeSeconds: 0.012)
    /// Falling two-tone: conversation closed
    private let doneWAV = Chime.makeWAV(tones: [(1175, 0.08), (784, 0.12)], level: 0.30, fadeSeconds: 0.012)
    /// Soft low hum: still thinking (played every few seconds on long tasks)
    private let thinkingWAV = Chime.makeWAV(tones: [(392, 0.35), (494, 0.35)], level: 0.18, fadeSeconds: 0.15)

    enum Kind { case listen, done, thinking }

    func play(_ kind: Kind = .listen) {
        let wav: Data
        let volume: Float
        switch kind {
        case .listen: wav = listenWAV; volume = 0.7
        case .done: wav = doneWAV; volume = 0.5
        case .thinking: wav = thinkingWAV; volume = 0.35
        }
        do {
            let player = try AVAudioPlayer(data: wav)
            player.volume = volume
            player.play()
            self.player = player
        } catch {
            print("[Chime] Playback failed: \(error)")
        }
    }

    /// 16-bit mono WAV of short sine tones with soft edges
    private static func makeWAV(tones: [(frequency: Double, seconds: Double)], level: Double, fadeSeconds: Double) -> Data {
        let sampleRate = 44_100.0
        var samples: [Int16] = []
        for tone in tones {
            let count = Int(sampleRate * tone.seconds)
            let fade = max(1, Int(sampleRate * fadeSeconds))
            for i in 0..<count {
                let envelope = min(1.0, Double(min(i, count - i)) / Double(fade))
                let value = sin(2 * .pi * tone.frequency * Double(i) / sampleRate) * envelope * level
                samples.append(Int16(value * Double(Int16.max)))
            }
        }
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + byteCount)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate) * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(byteCount)
        samples.forEach { append($0) }
        return data
    }
}
