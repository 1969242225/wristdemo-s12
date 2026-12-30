import SwiftUI
import UserNotifications
import WatchKit
import AVFoundation

@main
struct WristDemoWatchApp: App {
    @StateObject private var settings = DeviceSettings()
    var body: some Scene {
        WindowGroup { WatchChatView().environmentObject(settings) }
    }
}

@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var turns: [ChatTurn] = []
    @Published private(set) var busy = false
    @Published var error = ""
    @Published var proposal: ReminderProposal?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private let historyKey = "chat-history-v2"
    private let speaker = AVSpeechSynthesizer()

    func speak(_ text: String) {
        speaker.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: String(text.prefix(1500)))
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        speaker.speak(utterance)
    }
    func stopSpeech() { speaker.stopSpeaking(at: .immediate) }

    init() {
        if let data = UserDefaults.standard.data(forKey: historyKey),
           let saved = try? JSONDecoder().decode([ChatTurn].self, from: data) {
            turns = Array(saved.suffix(40))
        }
    }
    private func persist() {
        turns = Array(turns.suffix(40))
        if let data = try? JSONEncoder().encode(turns) { UserDefaults.standard.set(data, forKey: historyKey) }
    }
    func clear() {
        stopSpeech()
        stop()
        turns = []
        proposal = nil
        error = ""
        UserDefaults.standard.removeObject(forKey: historyKey)
    }
    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        busy = false
    }
    func send(_ text: String, settings: DeviceSettings) {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
        guard !trimmed.isEmpty, !busy else { return }
        turns.append(ChatTurn(role: "user", text: trimmed))
        persist()
        run(settings: settings)
    }
    func retry(settings: DeviceSettings) {
        guard !busy, turns.last?.role == "user" else { return }
        run(settings: settings)
    }
    private func run(settings: DeviceSettings) {
        let config = settings.config
        let key = settings.key
        do { try config.validate(key: key) } catch { self.error = error.localizedDescription; return }
        let snapshot = turns
        error = ""
        proposal = nil
        busy = true
        let token = UUID()
        generation = token
        task = Task {
            do {
                let reply = try await RelayClient().respond(config: config, key: key, turns: snapshot)
                guard generation == token, !Task.isCancelled else { return }
                turns.append(ChatTurn(role: "assistant", text: reply.text))
                proposal = reply.reminder
                persist()
                WKInterfaceDevice.current().play(.success)
            } catch is CancellationError {
                // User cancelled. Nothing is retried automatically.
            } catch {
                guard generation == token else { return }
                if let err = error as? RelayError { self.error = err.localizedDescription }
                else { self.error = "网络请求失败或超时，请检查连接；如需重试，请手动点击。" }
            }
            if generation == token { busy = false; task = nil }
        }
    }
    func confirmReminder(_ proposal: ReminderProposal) async {
        // Consume the proposal first to prevent repeated taps.
        guard self.proposal?.id == proposal.id else { return }
        self.proposal = nil
        do {
            let center = UNUserNotificationCenter.current()
            let allowed = try await center.requestAuthorization(options: [.alert, .sound])
            guard allowed else { error = "未授权通知，请在系统设置中开启。"; return }
            let content = UNMutableNotificationContent()
            content.title = "腕上AI 提醒"
            content.body = proposal.title
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: Double(proposal.minutes * 60), repeats: false))
            try await center.add(request)
            turns.append(ChatTurn(role: "assistant", text: "✓ 已设置提醒：\(proposal.title)，\(proposal.minutes)分钟后通知。"))
            persist()
            WKInterfaceDevice.current().play(.success)
        } catch { self.error = "本地提醒设置失败。" }
    }
}

struct WatchChatView: View {
    @EnvironmentObject private var settings: DeviceSettings
    @StateObject private var chat = ChatStore()
    @State private var input = ""
    @State private var showSettings = false
    @State private var showClear = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Image(systemName: "sparkles").foregroundStyle(.mint)
                            Text("腕上AI").font(.headline)
                            Spacer()
                            Button { showSettings = true } label: { Image(systemName: "gearshape") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary)
                                .accessibilityLabel("设置")
                        }
                        if !settings.hasKey {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("先配置 API").font(.headline)
                                Text("打开 iPhone 上的腕上AI，填写 Base URL、模型、API Key，发送给手表。也可以在设置里直接输入。")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button("配置") { showSettings = true }.tint(.mint)
                            }
                        } else if chat.turns.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("你好，有什么想问的？").font(.headline)
                                Text("点击下方输入框，可使用键盘或系统听写。回答由你的中转站提供。")
                                    .font(.caption2).foregroundStyle(.secondary)
                                Button("你好，介绍一下自己") { chat.send("你好，介绍一下自己", settings: settings) }.disabled(chat.busy)
                            }.padding(.vertical, 8)
                        }
                        ForEach(chat.turns) { turn in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(turn.role == "user" ? "你" : "AI")
                                    .font(.caption2.weight(.semibold)).foregroundStyle(turn.role == "user" ? Color.cyan : Color.mint)
                                Text(turn.text).font(.system(.body, design: .default)).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                if turn.role == "assistant" {
                                    HStack {
                                        Button { chat.speak(turn.text) } label: { Label("朗读", systemImage: "speaker.wave.2") }
                                        Button { chat.stopSpeech() } label: { Image(systemName: "stop.fill").accessibilityLabel("停止朗读") }
                                    }.font(.caption2).buttonStyle(.borderless).foregroundStyle(.mint)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9)
                            .background(turn.role == "user" ? Color.cyan.opacity(0.14) : Color.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 11))
                        }
                        if chat.busy {
                            HStack { ProgressView().controlSize(.small); Text("AI 正在思考…").font(.caption2) }
                            Button("停止请求", role: .cancel) { chat.stop() }.font(.caption2)
                        }
                        if !chat.error.isEmpty {
                            Text(chat.error).font(.caption2).foregroundStyle(.orange)
                            if chat.turns.last?.role == "user" {
                                Button("重试此条（可能计费）") { chat.retry(settings: settings) }.font(.caption2).disabled(chat.busy)
                            }
                        }
                        if let proposal = chat.proposal {
                            VStack(spacing: 5) {
                                Text("确认提醒").font(.caption.bold())
                                Text("\(proposal.title) · \(proposal.minutes)分钟后").font(.caption2)
                                Button("确认添加") { Task { await chat.confirmReminder(proposal) } }.tint(.mint)
                                Button("取消") { chat.proposal = nil }.font(.caption2)
                            }.padding(6).background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                        }
                        if settings.hasKey {
                            TextField("输入消息 / 听写", text: $input)
                            Button {
                                let text = input
                                input = ""
                                chat.send(text, settings: settings)
                            } label: { Label("发送", systemImage: "arrow.up.circle.fill").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(.mint)
                            .disabled(chat.busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        if !chat.turns.isEmpty {
                            Button("新对话", role: .destructive) { showClear = true }.buttonStyle(.borderless).font(.caption2)
                        }
                        Text(settings.hasKey ? settings.config.model : "v0.2").font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(.horizontal, 3)
                }
                .onChange(of: chat.turns.count) { _, _ in
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: chat.busy) { _, _ in
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: settings.revision) { _, _ in chat.clear() }
            }
            .sheet(isPresented: $showSettings) { WatchSettingsView().environmentObject(settings) }
            .confirmationDialog("清除当前对话历史？", isPresented: $showClear) {
                Button("新对话", role: .destructive) { chat.clear() }
            }
        }
    }
}

struct WatchSettingsView: View {
    @EnvironmentObject private var settings: DeviceSettings
    @Environment(\.dismiss) private var dismiss
    @State private var draft = RelayConfig()
    @State private var newKey = ""
    @State private var message = ""
    @State private var showWipe = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text("连接设置").font(.headline)
                Text("Base URL").font(.caption2)
                TextField("HTTPS 地址", text: $draft.baseURL)
                Text("模型 ID").font(.caption2)
                TextField("模型", text: $draft.model)
                SecureField(settings.hasKey ? "留空保留 Key" : "输入 Key", text: $newKey)
                Toggle("实验工具", isOn: $draft.useTools)
                Text("输出上限：\(draft.maxTokens)").font(.caption2)
                Button("安全保存") {
                    do {
                        try settings.save(config: draft, key: newKey.isEmpty ? settings.key : newKey)
                        newKey = ""
                        dismiss()
                    } catch { message = error.localizedDescription }
                }.tint(.mint)
                if !message.isEmpty { Text(message).font(.caption2).foregroundStyle(.orange) }
                if !settings.status.isEmpty { Text(settings.status).font(.caption2) }
                Button("清除密钥与设置", role: .destructive) { showWipe = true }
                Button("返回") { dismiss() }.font(.caption)
                Text("建议在 iPhone 端粘贴密钥后发送。对话直接发往配置的服务，可能产生 API 费用。").font(.caption2).foregroundStyle(.secondary)
            }.padding(4)
        }
        .onAppear { draft = settings.config }
        .confirmationDialog("清除手表端密钥与聊天历史？", isPresented: $showWipe) {
            Button("清除", role: .destructive) { settings.clear(); dismiss() }
        }
    }
}
