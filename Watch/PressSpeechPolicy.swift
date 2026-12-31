import Foundation

// Pure limits and validation shared by the capture path and regression tests.
enum PressSpeechPolicy {
    static let minDuration: TimeInterval = 0.25
    static let maxDuration: TimeInterval = 18
    static let maxBytes = 48_000

    static func canSubmit(duration: TimeInterval) -> Bool {
        duration.isFinite && duration >= minDuration
    }
    static func canTransfer(byteCount: Int) -> Bool {
        byteCount > 0 && byteCount <= maxBytes
    }
    static func normalizedTranscript(_ text: String) -> String? {
        let cleaned = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12_000))
        return cleaned.isEmpty ? nil : cleaned
    }
}
