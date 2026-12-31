import Foundation

/// Foreground speech-turn detection for the paired-phone text pipeline.
/// Silence or a short click never causes a model request.
struct VoiceActivityGate {
    enum Decision: Equatable { case listening, utteranceEnded, noSpeech }
    static let sampleInterval: TimeInterval = 0.08
    static let silenceInterval: TimeInterval = 0.85
    static let idleLimit: TimeInterval = 12
    static let startThreshold: Float = -40
    static let sustainThreshold: Float = -45
    private(set) var heardSpeech = false
    private var consecutiveLoud = 0
    private var lastVoice: TimeInterval = 0

    mutating func observe(power: Float, elapsed: TimeInterval) -> Decision {
        guard elapsed.isFinite, elapsed >= 0 else { return .listening }
        if heardSpeech {
            if power.isFinite, power >= Self.sustainThreshold { lastVoice = elapsed }
            if elapsed - lastVoice >= Self.silenceInterval || elapsed >= PressSpeechPolicy.maxDuration {
                return .utteranceEnded
            }
        } else {
            // Three consecutive samples (about 240 ms) reject brief clicks.
            consecutiveLoud = power.isFinite && power >= Self.startThreshold ? consecutiveLoud + 1 : 0
            if consecutiveLoud >= 3 {
                heardSpeech = true
                lastVoice = elapsed
            } else if elapsed >= Self.idleLimit {
                return .noSpeech
            }
        }
        return .listening
    }
}

/// Converts cumulative model text deltas into speech segments, once each.
/// Does not initiate network requests; honors the same 1,500-character speech cap.
struct VoiceSentenceBuffer {
    static let speechLimit = 1500
    private var emitted = ""
    private let punctuation = CharacterSet(charactersIn: "。！？!?；;\n")

    mutating func consume(_ cumulative: String, final: Bool = false) -> [String] {
        let text = String(cumulative.drop(while: { $0.isWhitespace }).prefix(Self.speechLimit))
        guard text.hasPrefix(emitted) else { return [] } // Never re-read already spoken text.
        var remainder = String(text.dropFirst(emitted.count))
        var results: [String] = []
        while !remainder.isEmpty {
            let boundary: String.Index
            if let end = remainder.firstIndex(where: { character in
                character.unicodeScalars.contains(where: { punctuation.contains($0) })
            }), remainder.distance(from: remainder.startIndex, to: end) < 80 {
                boundary = remainder.index(after: end)
            } else if remainder.count >= 80 {
                boundary = remainder.index(remainder.startIndex, offsetBy: 60)
            } else if final {
                boundary = remainder.endIndex
            } else { break }
            let segment = String(remainder[..<boundary])
            emitted += segment
            remainder = String(remainder[boundary...])
            let clean = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { results.append(clean) }
        }
        return results
    }
}
