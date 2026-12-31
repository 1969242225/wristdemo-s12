import SwiftUI
import AVFoundation
import WatchKit
import WatchConnectivity

@MainActor
final class PressToSpeak: ObservableObject {
    enum Phase: Equatable { case idle, recording, ready, processing }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var message = "" {
        didSet {
            messageExpiry?.cancel()
            guard !message.isEmpty else { return }
            messageExpiry = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                self?.message = ""
            }
        }
    }
    private var messageExpiry: Task<Void, Never>?
    func dismissMessage() { message = "" }
    private var generation = UUID()
    private var recorder: AVAudioRecorder?
    private var file: URL?
    private var startedAt: TimeInterval?
    private var audioActive = false
    private var requestingPermission = false
    private var limit: Task<Void, Never>?
    private var meter: Task<Void, Never>?
    private var voiceGate = VoiceActivityGate()
    @Published private(set) var detectedSpeech = false
    private var replyTimeout: Task<Void, Never>?
    private var onText: ((String) -> Void)?

    // Manual capture is released by the gesture; automatic capture ends on silence.
    // Neither path silently switches to another screen on permission/connection errors.
    func begin(automatic: Bool = false, onText: @escaping (String) -> Void) {
        guard phase == .idle, !requestingPermission else { return }
        message = ""
        switch AVAudioApplication.shared.recordPermission {
        case .denied:
            message = "麦克风未授权。请在手表隐私设置中允许星语访问麦克风。"
            return
        case .undetermined:
            requestingPermission = true
            message = "首次使用请允许麦克风权限，授权后重新开始。"
            AVAudioApplication.requestRecordPermission { allowed in
                Task { @MainActor in
                    self.requestingPermission = false
                    self.message = allowed
                        ? "权限已开启，请重新开始语音。"
                        : "麦克风未授权，请在手表隐私设置中开启。"
                }
            }
            return
        case .granted:
            break
        @unknown default:
            message = "无法确认麦克风权限，请检查手表设置。"
            return
        }

        let g = UUID()
        generation = g
        self.onText = onText
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .default)
            try audio.setActive(true)
            audioActive = true
            let f = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
            file = f
            let r = try AVAudioRecorder(url: f, settings: [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 16_000, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
            ])
            recorder = r
            r.isMeteringEnabled = automatic
            voiceGate = VoiceActivityGate()
            detectedSpeech = false
            guard r.record(forDuration: PressSpeechPolicy.maxDuration) else { throw AgentError.invalidResponse }
            startedAt = ProcessInfo.processInfo.systemUptime
            phase = .recording
            if automatic {
                meter = Task {
                    while !Task.isCancelled, self.generation == g, self.phase == .recording {
                        try? await Task.sleep(nanoseconds: UInt64(VoiceActivityGate.sampleInterval * 1_000_000_000))
                        guard !Task.isCancelled, self.generation == g, self.phase == .recording,
                              let recorder = self.recorder, let startedAt = self.startedAt else { return }
                        recorder.updateMeters()
                        let decision = self.voiceGate.observe(power: recorder.averagePower(forChannel: 0),
                            elapsed: ProcessInfo.processInfo.systemUptime - startedAt)
                        self.detectedSpeech = self.voiceGate.heardSpeech
                        switch decision {
                        case .listening: continue
                        case .utteranceEnded: self.finishRecording(); return
                        case .noSpeech: self.fail("一段时间未检测到说话，已暂停。"); return
                        }
                    }
                }
            } else {
                WKInterfaceDevice.current().play(.start)
            }
            limit = Task {
                try? await Task.sleep(nanoseconds: UInt64(PressSpeechPolicy.maxDuration * 1_000_000_000))
                guard !Task.isCancelled, self.generation == g, self.phase == .recording else { return }
                if automatic {
                    if self.voiceGate.heardSpeech { self.finishRecording() }
                    else { self.fail("未检测到说话，已暂停。") }
                } else {
                    self.stopCapture()
                    self.phase = .ready // Manual capture waits for release before sending.
                    WKInterfaceDevice.current().play(.stop)
                }
            }
        } catch {
            fail("无法开始录音，请检查麦克风权限，停止其他音频后重试。")
        }
    }

    func release() {
        guard phase == .recording || phase == .ready else { return }
        let duration = startedAt.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
        guard PressSpeechPolicy.canSubmit(duration: duration) else {
            fail("请按住麦克风说话，松手后发送。")
            return
        }
        finishRecording()
    }

    func cancel() {
        generation = UUID()
        replyTimeout?.cancel(); replyTimeout = nil
        stopCapture()
        removeFile()
        startedAt = nil
        detectedSpeech = false
        phase = .idle
        onText = nil
    }

    private func stopCapture() {
        limit?.cancel(); limit = nil
        meter?.cancel(); meter = nil
        recorder?.stop(); recorder = nil
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false)
            audioActive = false
        }
    }

    private func removeFile() {
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }

    private func fail(_ reason: String) {
        cancel()
        message = reason
    }

    private func finishRecording() {
        stopCapture()
        guard let file, let data = try? Data(contentsOf: file),
              PressSpeechPolicy.canTransfer(byteCount: data.count) else {
            fail("录音无效或文件过大，请缩短语音后重试。")
            return
        }
        removeFile()
        // Allow local capture even while the phone session is being established.
        // Only require the phone when transcription is actually requested.
        guard WCSession.isSupported(),
              WCSession.default.activationState == .activated,
              WCSession.default.isReachable else {
            fail("无法连接 iPhone。请打开并解锁 iPhone 上的星语，开启本机语音识别后重试。")
            return
        }
        phase = .processing
        WKInterfaceDevice.current().play(.stop)
        let g = generation
        replyTimeout = Task {
            try? await Task.sleep(nanoseconds: 32_000_000_000)
            guard !Task.isCancelled, self.generation == g, self.phase == .processing else { return }
            self.fail("iPhone 语音识别超时，请打开手机星语后重试。")
        }
        WCSession.default.sendMessage(["kind": "press-speech-local-v1", "audio": data]) { reply in
            Task { @MainActor in
                guard self.generation == g, self.phase == .processing else { return }
                if reply["ok"] as? Bool == true, let raw = reply["text"] as? String,
                   let text = PressSpeechPolicy.normalizedTranscript(raw) {
                    let action = self.onText
                    self.cancel()
                    self.message = ""
                    action?(text)
                } else {
                    self.fail(reply["error"] as? String ?? "语音识别失败，请检查 iPhone 上的本机语音识别。")
                }
            }
        } errorHandler: { _ in
            Task { @MainActor in
                guard self.generation == g, self.phase == .processing else { return }
                self.fail("语音传输失败，请打开并解锁 iPhone 上的星语后重试。")
            }
        }
    }
}
