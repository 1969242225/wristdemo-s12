import SwiftUI
import AVFoundation
import WatchKit
import WatchConnectivity

@MainActor
final class PressToSpeak: ObservableObject {
    enum Phase: Equatable { case idle, arming, recording, processing }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var message = ""
    private var pressed = false
    private var generation = UUID()
    private var recorder: AVAudioRecorder?
    private var file: URL?
    private var arm: Task<Void, Never>?
    private var limit: Task<Void, Never>?
    private var replyTimeout: Task<Void, Never>?
    private var onText: ((String) -> Void)?
    private var onFallback: (() -> Void)?

    func begin(onText: @escaping (String) -> Void, onFallback: @escaping () -> Void) {
        guard !pressed, phase == .idle else { return }
        pressed = true; phase = .arming; message = ""
        self.onText = onText; self.onFallback = onFallback
        let g = UUID(); generation = g
        arm = Task {
            try? await Task.sleep(nanoseconds: 240_000_000)
            guard !Task.isCancelled, self.pressed, self.generation == g else { return }
            guard WCSession.isSupported(), WCSession.default.isReachable else {
                self.fallback("需连接已配对 iPhone，改用系统听写。"); return
            }
            AVAudioApplication.requestRecordPermission { allowed in
                Task { @MainActor in
                    guard self.pressed, self.generation == g else { return }
                    guard allowed else { self.fallback("麦克风未授权，改用系统听写。"); return }
                    self.startRecording(g)
                }
            }
        }
    }
    func release() {
        guard pressed else { return }
        pressed = false; arm?.cancel(); arm = nil
        if phase == .arming { fallback(""); return }
        if phase == .recording { finishRecording() }
    }
    func cancel() {
        generation = UUID(); pressed = false; arm?.cancel(); limit?.cancel(); replyTimeout?.cancel()
        arm = nil; limit = nil; replyTimeout = nil
        recorder?.stop(); recorder = nil; removeFile()
        if phase == .recording { try? AVAudioSession.sharedInstance().setActive(false) }
        phase = .idle; onText = nil; onFallback = nil
    }
    private func removeFile() { if let file { try? FileManager.default.removeItem(at: file) }; file = nil }
    private func fallback(_ text: String) {
        let action = onFallback
        cancel(); message = text; action?()
    }
    private func startRecording(_ g: UUID) {
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .default)
            try audio.setActive(true)
            let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
            file = f
            let r = try AVAudioRecorder(url: f, settings: [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 16_000, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
            ])
            guard r.record(forDuration: 18) else { throw AgentError.invalidResponse }
            recorder = r; phase = .recording; WKInterfaceDevice.current().play(.start)
            limit = Task {
                try? await Task.sleep(nanoseconds: 18_000_000_000)
                guard !Task.isCancelled, self.generation == g, self.phase == .recording else { return }
                self.pressed = false; self.finishRecording()
            }
        } catch {
            try? AVAudioSession.sharedInstance().setActive(false)
            fallback("无法录音，改用系统听写。")
        }
    }
    private func finishRecording() {
        limit?.cancel(); limit = nil; recorder?.stop(); recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false)
        guard let file, let data = try? Data(contentsOf: file), !data.isEmpty, data.count <= 48_000 else { fallback("录音无效，改用系统听写。"); return }
        removeFile(); phase = .processing
        let g = generation
        guard WCSession.default.isReachable else { fallback("iPhone 连接已断开，改用系统听写。"); return }
        replyTimeout = Task {
            try? await Task.sleep(nanoseconds: 32_000_000_000)
            guard !Task.isCancelled, self.generation == g else { return }
            self.fallback("识别超时，改用系统听写。")
        }
        WCSession.default.sendMessage(["kind": "press-speech-local-v1", "audio": data]) { reply in
            Task { @MainActor in
                guard self.generation == g, self.phase == .processing else { return }
                if reply["ok"] as? Bool == true, let text = reply["text"] as? String, !text.isEmpty {
                    let action = self.onText; self.cancel(); action?(text)
                } else { self.fallback(reply["error"] as? String ?? "语音识别失败，改用系统听写。") }
            }
        } errorHandler: { _ in
            Task { @MainActor in
                guard self.generation == g else { return }
                self.fallback("语音传输失败，改用系统听写。")
            }
        }
    }
}
