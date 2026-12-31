#if os(iOS)
import Foundation
import Speech

// Only local Speech recognition on the paired iPhone. Audio is never sent to the model service.
final class PhoneSpeechBridge {
    static let shared = PhoneSpeechBridge()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var recognition: SFSpeechRecognitionTask?
    private var temporary: URL?
    private var completion: (([String: Any]) -> Void)?
    private var timeout: DispatchWorkItem?
    private var best = ""
    private var recognitionID = UUID()

    func enable(_ reply: @escaping (String) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else { reply("未授权系统语音识别。"); return }
                guard self.recognizer?.supportsOnDeviceRecognition == true else { reply("此设备不支持中文离线语音识别，请使用手表系统听写。"); return }
                UserDefaults.standard.set(true, forKey: "press-speech-local-enabled")
                reply("✓ 已允许手表语音在 iPhone 本机识别。")
            }
        }
    }
    func transcribe(_ data: Data, completion: @escaping ([String: Any]) -> Void) {
        guard self.completion == nil else { completion(["ok": false, "error": "上一个语音正在识别"]); return }
        guard UserDefaults.standard.bool(forKey: "press-speech-local-enabled"),
              SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer, recognizer.supportsOnDeviceRecognition else {
            completion(["ok": false, "error": "iPhone 未开启本机中文语音识别。请在星语首页开启并授权。"]); return
        }
        guard recognizer.isAvailable else {
            completion(["ok": false, "error": "iPhone 本机识别暂不可用，请打开手机星语后重试。"]); return
        }
        guard !data.isEmpty, data.count <= 48_000 else {
            completion(["ok": false, "error": "录音无效或文件过大，请重新录音。"]); return
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
        do { try data.write(to: file, options: [.atomic, .completeFileProtection]) }
        catch { completion(["ok": false, "error": "无法读取临时语音"]); return }
        let id = UUID()
        recognitionID = id
        temporary = file; best = ""; self.completion = completion
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.completion != nil, self.recognitionID == id else { return }
                if let result { self.best = result.bestTranscription.formattedString }
                if result?.isFinal == true { self.finish() }
                else if error != nil { self.finish(error: "本机语音识别失败，请重试或使用系统听写。") }
            }
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.recognitionID == id else { return }
            self.finish(error: "语音识别超时，请使用系统听写。")
        }
        timeout = item; DispatchQueue.main.asyncAfter(deadline: .now() + 26, execute: item)
    }
    private func finish(error: String? = nil) {
        guard let reply = completion else { return }
        recognitionID = UUID()
        completion = nil; timeout?.cancel(); timeout = nil
        recognition?.cancel(); recognition = nil
        if let temporary { try? FileManager.default.removeItem(at: temporary) }; temporary = nil
        let text = String(best.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12_000)); best = ""
        if let error { reply(["ok": false, "error": error]) }
        else if text.isEmpty { reply(["ok": false, "error": "没有识别到文字。"]) }
        else { reply(["ok": true, "text": text]) }
    }
}
#endif
