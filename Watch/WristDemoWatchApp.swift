import SwiftUI
import UserNotifications
import WatchKit
import AVFoundation

@main
@MainActor
struct WristDemoWatchApp: App {
    @StateObject private var settings = DeviceSettings()
    init() { ReplyCompletionAlert.install() }
    var body: some Scene {
        WindowGroup { WatchChatView().environmentObject(settings) }
    }
}

@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var turns: [ChatTurn] = []
    @Published private(set) var busy = false
    @Published private(set) var agentMutationBusy = false
    @Published var error = "" {
        didSet {
            errorExpiry?.cancel()
            guard !error.isEmpty else { return }
            errorExpiry = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard !Task.isCancelled else { return }
                self?.error = ""
            }
        }
    }
    @Published private(set) var requestFailed = false
    private var errorExpiry: Task<Void, Never>?
    @Published var proposal: ReminderProposal?
    @Published var agentProposal: AgentTaskProposal?
    private var pendingAgent: AgentClient?
    @Published private(set) var liveText = ""
    var autoRead = false
    var continuousVoice = false
    private var voiceBuffer = VoiceSentenceBuffer()
    var isSpeaking: Bool { speaker.isSpeaking }
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private let historyKey = "chat-history-v2"
    private let historyFile = ChatHistoryDisk()
    private let speaker = AVSpeechSynthesizer()

    func speak(_ text: String) {
        speaker.stopSpeaking(at: .immediate)
        enqueueSpeech(String(text.prefix(1500)))
    }
    private func enqueueSpeech(_ text: String) {
        guard !text.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        speaker.speak(utterance)
    }
    func stopSpeech() { speaker.stopSpeaking(at: .immediate) }

    init() {
        do {
            if let saved = try historyFile.load() { turns = saved }
            else if let data = UserDefaults.standard.data(forKey: historyKey),
                    let saved = try? JSONDecoder().decode([ChatTurn].self, from: data) {
                turns = saved
                try historyFile.replace(with: saved)
                UserDefaults.standard.removeObject(forKey: historyKey)
            }
        } catch { self.error = "本地历史读取失败；原历史文件未被覆盖。" }
    }

    private func persist() {
        guard let turn = turns.last else { return }
        do { try historyFile.append(turn) }
        catch { self.error = "本地历史写入失败；本次对话仍可使用。" }
    }
    func clear() {
        guard !agentMutationBusy else { error = "请等待云端任务创建结束。"; return }
        stopSpeech()
        stop()
        turns = []
        liveText = ""
        proposal = nil
        agentProposal = nil
        pendingAgent = nil
        error = ""
        UserDefaults.standard.removeObject(forKey: historyKey)
        do { try historyFile.clear() }
        catch { self.error = "本地历史清除失败。" }
    }
    func restore(_ backup: HistoryBackup) throws {
        // Write first; existing history remains untouched if the write fails.
        try historyFile.replace(with: backup.turns)
        stopSpeech()
        stop()
        turns = backup.turns
        liveText = ""
        proposal = nil
        agentProposal = nil
        pendingAgent = nil
        error = ""
        UserDefaults.standard.removeObject(forKey: historyKey)
    }

    func stop() {
        guard !agentMutationBusy else { error = "云端任务正在提交，请稍后检查任务列表。"; return }
        generation = UUID()
        task?.cancel()
        task = nil
        busy = false
        requestFailed = false
        liveText = ""
        stopSpeech()
    }
    func send(_ text: String, settings: DeviceSettings) {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12_000))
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
        let agent = settings.agentConfig.useTools ? settings.agentClient : nil
        requestFailed = false
        do { try config.validate(key: key) } catch {
            requestFailed = true
            self.error = error.localizedDescription
            return
        }
        Task { await ReplyCompletionAlert.preparePermission() }
        let snapshot = turns
        let readContinuously = continuousVoice
        voiceBuffer = VoiceSentenceBuffer()
        liveText = ""
        error = ""
        proposal = nil
        agentProposal = nil
        pendingAgent = nil
        busy = true
        let token = UUID()
        generation = token
        task = Task {
            do {
                let reply = try await RelayClient().respond(config: config, key: key, turns: snapshot, agent: agent) { [weak self] text in
                    await MainActor.run {
                        guard let self, self.generation == token, !Task.isCancelled else { return }
                        self.liveText = text
                        if readContinuously, self.continuousVoice {
                            let segments = self.voiceBuffer.consume(text)
                            for segment in segments { self.enqueueSpeech(segment) }
                        }
                    }
                }
                guard generation == token, !Task.isCancelled else { return }
                liveText = ""
                turns.append(ChatTurn(role: "assistant", text: reply.text))
                proposal = reply.reminder
                agentProposal = reply.agentTask
                pendingAgent = reply.agentTask == nil ? nil : agent
                persist()
                await ReplyCompletionAlert.replyArrived(id: token)
                guard generation == token, !Task.isCancelled else { return }
                if readContinuously {
                    if continuousVoice {
                        for segment in voiceBuffer.consume(reply.text, final: true) { enqueueSpeech(segment) }
                    }
                } else if autoRead { speak(reply.text) }
            } catch is CancellationError {
                // User cancelled. Nothing is retried automatically.
            } catch {
                guard generation == token, !Task.isCancelled else { return }
                requestFailed = true
                if let err = error as? RelayError { self.error = err.localizedDescription }
                else if let network = error as? URLError {
                    switch network.code {
                    case .timedOut: self.error = "请求超时（-1001），换网络或稍后重试。"
                    case .cannotFindHost, .dnsLookupFailed: self.error = "无法解析中转站域名（\(network.code.rawValue)）。"
                    case .notConnectedToInternet, .networkConnectionLost: self.error = "网络已断开（\(network.code.rawValue)），检查手表网络。"
                    case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot: self.error = "HTTPS 验证失败（\(network.code.rawValue)）。请检查中转站证书。"
                    default: self.error = "网络请求失败（\(network.code.rawValue)），确认连接后手动重试。"
                    }
                } else { self.error = "网络请求失败，请检查连接后手动重试。" }
            }
            if generation == token { busy = false; task = nil }
        }
    }
    func confirmAgentTask(_ proposal: AgentTaskProposal, settings: DeviceSettings) async {
        guard !busy, agentProposal?.id == proposal.id, let client = pendingAgent,
              client.config == settings.agentConfig, client.token == settings.agentToken else {
            error = "服务端连接已经变更，请重新提出任务。"; return
        }
        agentProposal = nil; pendingAgent = nil; busy = true; agentMutationBusy = true
        defer { busy = false; agentMutationBusy = false }
        do {
            let item = try await client.create(proposal.draft)
            turns.append(ChatTurn(role: "assistant", text: "✓ 已创建云端任务：\(item.title)，每天 \(item.localTime)（\(item.zone)）。"))
            persist(); WKInterfaceDevice.current().play(.success)
        } catch {
            self.error = "任务创建未确认成功，请先查看任务列表，避免重复创建。\n" + error.localizedDescription
        }
    }
    func cancelAgentTask() { agentProposal = nil; pendingAgent = nil }
    func confirmReminder(_ proposal: ReminderProposal) async {
        // Consume the proposal first to prevent repeated taps.
        guard self.proposal?.id == proposal.id else { return }
        self.proposal = nil
        do {
            let center = UNUserNotificationCenter.current()
            let allowed = try await center.requestAuthorization(options: [.alert, .sound])
            guard allowed else { error = "未授权通知，请在系统设置中开启。"; return }
            let content = UNMutableNotificationContent()
            content.title = "星语 提醒"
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

private enum InputMode: String, Identifiable {
    case dictate, voice
    var id: String { rawValue }
}

struct WatchChatView: View {
    @EnvironmentObject private var settings: DeviceSettings
    @StateObject private var chat = ChatStore()
    @StateObject private var press = PressToSpeak()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showMore = false
    @State private var showAgent = false
    @State private var showSettings = false
    @State private var showClear = false
    @State private var displayedCount = 80
    @State private var confirmRestore = false
    @State private var showBackup = false
    @State private var inputMode: InputMode?
    @AppStorage("watch-chat-font-size") private var chatFontSize = 14.0
    @AppStorage("watch-chat-immersive-layout") private var immersiveLayout = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var chatTextScale: CGFloat = 1
    private var messageFont: Font { .system(size: CGFloat(chatFontSize) * chatTextScale) }

    private func openShortcut(_ url: URL) {
        guard url.scheme == "wristai" else { return }
        switch url.host {
        case "chat": inputMode = nil; showSettings = false
        case "dictate": if settings.hasKey { inputMode = .dictate } else { showSettings = true }
        case "voice": if settings.hasKey { inputMode = .voice } else { showSettings = true }
        case "inbox": showAgent = true
        default: break
        }
    }

    var body: some View {
        // This is a root chat screen, not a pushed navigation destination.
        // The sheets that need navigation own their own NavigationStack.
        GeometryReader { geometry in
            // Reclaim only a bounded portion of the reported safe-area insets.
            // Keep the system time and rounded corners clear; never extend horizontally.
            // Small screens and large accessibility text retain the system-safe layout.
            let compact = immersiveLayout && !dynamicTypeSize.isAccessibilitySize
                && geometry.size.width >= 170 && geometry.size.height >= 120
            let topGain: CGFloat = compact ? min(12, max(0, geometry.safeAreaInsets.top - 34)) : 0
            let bottomGain: CGFloat = compact ? min(20, max(0, geometry.safeAreaInsets.bottom - 14)) : 0
            ScrollViewReader { proxy in
                VStack(spacing: 3) {
                    // Keep the brand and both destinations in one slim row.
                    HStack(spacing: 3) {
                        OrbitMark().frame(width: 15, height: 15)
                        Text("星语").font(.caption2.weight(.semibold))
                        Spacer(minLength: 2)
                        Button { showAgent = true } label: {
                            Image(systemName: "tray")
                                .font(.system(size: 15, weight: .medium))
                                .frame(minWidth: 27, minHeight: 24)
                                .contentShape(Rectangle())
                                .accessibilityLabel("任务与收件箱")
                        }
                        .buttonStyle(.plain).foregroundStyle(StarTheme.accent)
                        Button { showMore = true } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 15, weight: .medium))
                                .frame(minWidth: 27, minHeight: 24)
                                .contentShape(Rectangle())
                                .accessibilityLabel("更多")
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                    }.padding(.horizontal, topGain > 0 ? 5 : 3)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            if !settings.hasKey {
                                Text("先配置 API").font(.headline)
                                Text("在 iPhone 上的星语填写模型设置并同步。").font(.caption2).foregroundStyle(.secondary)
                                Button("配置") { showSettings = true }.tint(StarTheme.accent)
                            } else if chat.turns.isEmpty {
                                VStack(spacing: 8) {
                                    OrbitMark().frame(width: 46, height: 46)
                                    Text("你好，我是星语").font(.headline)
                                    Text("轻点麦克风连续对话，长按说话。").font(.caption2).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity).padding(.vertical, 8)
                            }
                            if chat.turns.count > displayedCount {
                                Button("显示更早消息") { displayedCount += 80 }.font(.caption2).buttonStyle(.borderless)
                            }
                            ForEach(Array(chat.turns.suffix(displayedCount))) { turn in
                                if turn.role == "user" {
                                    HStack(spacing: 2) {
                                        Spacer(minLength: 8)
                                        Text(turn.text)
                                            .font(messageFont)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .padding(.horizontal, 7).padding(.vertical, 5)
                                            .background(StarTheme.message, in: RoundedRectangle(cornerRadius: 9))
                                    }
                                } else {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(turn.text).font(messageFont)
                                            .fixedSize(horizontal: false, vertical: true)
                                        HStack(spacing: 9) {
                                            Button { chat.speak(turn.text) } label: {
                                                Image(systemName: "speaker.wave.2")
                                                    .frame(minWidth: 24, minHeight: 21)
                                                    .contentShape(Rectangle())
                                                    .accessibilityLabel("朗读")
                                            }
                                            Button { chat.stopSpeech() } label: {
                                                Image(systemName: "stop.fill")
                                                    .frame(minWidth: 24, minHeight: 21)
                                                    .contentShape(Rectangle())
                                                    .accessibilityLabel("停止朗读")
                                            }
                                        }.font(.caption2).buttonStyle(.plain).foregroundStyle(StarTheme.accent)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            if !chat.liveText.isEmpty {
                                Text(chat.liveText).font(messageFont).fixedSize(horizontal: false, vertical: true).id("live")
                            }
                            if chat.busy {
                                HStack { ProgressView().controlSize(.small); Text("处理中").font(.caption2); Spacer()
                                    if !chat.agentMutationBusy { Button { chat.stop() } label: { Image(systemName: "xmark.circle").accessibilityLabel("停止请求") }.buttonStyle(.borderless) }
                                }
                            }
                            if !chat.error.isEmpty {
                                DismissibleHint(text: chat.error) { chat.error = "" }
                            }
                            if chat.requestFailed && chat.turns.last?.role == "user" {
                                Button("↻ 重试（可能计费）") { chat.retry(settings: settings) }.font(.caption2).disabled(chat.busy)
                            }
                            if let proposal = chat.proposal {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("确认提醒").font(.caption.bold())
                                    Text("\(proposal.title) · \(proposal.minutes)分钟后").font(.caption2)
                                    Button("确认添加") { Task { await chat.confirmReminder(proposal) } }.tint(StarTheme.accent)
                                    Button("取消") { chat.proposal = nil }.font(.caption2)
                                }.padding(6).background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                            }
                            if let proposal = chat.agentProposal {
                                AgentProposalCard(proposal: proposal, chat: chat).environmentObject(settings)
                            }

                            Color.clear.frame(height: 1).id("bottom")
                        }.padding(.horizontal, 3)
                    }
                    if settings.hasKey {
                        PressSpeechStatus(press: press)
                        HStack(spacing: 0) {
                            TextFieldLink(prompt: Text("输入或听写"), label: {
                                HStack {
                                    Text("问点什么…").font(.caption2).foregroundStyle(StarTheme.muted)
                                    Spacer(minLength: 2)
                                }
                                .padding(.leading, 9)
                                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                                .contentShape(Rectangle())
                            }, onSubmit: { text in press.dismissMessage(); chat.autoRead = false; chat.send(text, settings: settings) })
                            .buttonStyle(.plain)
                            .accessibilityLabel("输入或听写消息")
                            .disabled(chat.busy || press.phase != .idle)
                            PressSpeechButton(press: press, disabled: chat.busy, compact: true,
                                onStart: { chat.stopSpeech() },
                                onText: { text in chat.autoRead = true; chat.send(text, settings: settings) },
                                onAccessibleInput: { inputMode = .voice },
                                onTap: { inputMode = .voice })
                        }
                        .background(StarTheme.panel, in: Capsule())
                        // Widen the corner margin as the capsule moves lower.
                        .padding(.horizontal, bottomGain > 0 ? 6 : 2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StarTheme.ink)
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
                .onDisappear { press.cancel() }
                .onChange(of: scenePhase) { _, phase in if phase != .active { press.cancel() } }
                .onChange(of: chat.turns.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: chat.liveText.isEmpty) { _, empty in if !empty { proxy.scrollTo("live", anchor: .bottom) } }
                .onChange(of: chat.busy) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: settings.revision) { _, _ in press.cancel(); chat.clear() }
            }
            // Expand the scroll viewport, rather than merely translating the controls.
            // GeometryReader aligns the proposed frame at its top leading edge.
            .frame(width: geometry.size.width,
                   height: max(0, geometry.size.height + topGain + bottomGain),
                   alignment: .top)
            .offset(y: -topGain)
            .confirmationDialog("更多", isPresented: $showMore) {
                Button("任务与收件箱") { showAgent = true }
                Button("连接设置") { showSettings = true }
                Button("本地备份") { showBackup = true }
                Button("新对话", role: .destructive) { showClear = true }
                Button("取消", role: .cancel) {}
            }
            .sheet(isPresented: $showAgent) { AgentDashboardView().environmentObject(settings) }
            .sheet(isPresented: $showSettings) { WatchSettingsView().environmentObject(settings) }
            .sheet(isPresented: $showBackup) {
                ScrollView {
                    VStack(spacing: 9) {
                        Text("本地备份").font(.headline)
                        Text("仅通过配对设备传输，不上传云端。").font(.caption2).foregroundStyle(.secondary)
                        Button("备份到 iPhone") { settings.backupToPhone(turns: chat.turns) }
                            .tint(StarTheme.accent)
                            .disabled(chat.turns.isEmpty || chat.busy)
                        if let info = settings.backupInfo {
                            Text("待恢复备份：\(info.count) 条").font(.caption)
                            Text(info.created.formatted(date: .abbreviated, time: .shortened)).font(.caption2)
                            Button("恢复到手表") { confirmRestore = true }.tint(StarTheme.accent)
                                .disabled(chat.busy)
                        } else {
                            Text("恢复时，请先在 iPhone 上发送备份。").font(.caption2).foregroundStyle(.secondary)
                        }
                        if !settings.backupStatus.isEmpty {
                            Text(settings.backupStatus).font(.caption2).foregroundStyle(StarTheme.accent)
                        }
                        Button("返回") { showBackup = false }.font(.caption)
                    }.padding(4)
                }
                .confirmationDialog("恢复将替换手表当前对话历史。确定继续？", isPresented: $confirmRestore) {
                    Button("确认恢复", role: .destructive) {
                        do {
                            let backup = try settings.pendingRestore()
                            try chat.restore(backup)
                            settings.removeBackup()
                            settings.backupStatus = "✓ 已恢复 \(backup.turns.count) 条聊天记录。"
                        } catch { settings.backupStatus = error.localizedDescription }
                    }
                    Button("取消", role: .cancel) {}
                }
            }
            .sheet(item: $inputMode, onDismiss: {
                chat.autoRead = false
                chat.continuousVoice = false
                chat.stopSpeech()
            }) { mode in
                if mode == .voice {
                    LiveVoiceView(chat: chat).environmentObject(settings)
                } else {
                    QuickInputView(mode: mode, chat: chat, press: press).environmentObject(settings)
                }
            }
            .onOpenURL(perform: openShortcut)
            .tint(StarTheme.accent)
            .confirmationDialog("清除当前对话历史？", isPresented: $showClear) {
                Button("新对话", role: .destructive) { chat.clear() }
            }
        }
        .background(StarTheme.ink.ignoresSafeArea())
    }
}

// An uninterrupted touch owns exactly one recording. Keep the control mounted
// while capturing, and cancel an interrupted gesture rather than sending it.
private struct PressSpeechButton: View {
    @ObservedObject var press: PressToSpeak
    var disabled: Bool
    var compact = false
    var onStart: () -> Void
    var onText: (String) -> Void
    var onAccessibleInput: () -> Void
    var onTap: (() -> Void)? = nil
    @GestureState private var touchActive = false
    @State private var ownsTouch = false
    @State private var touchID = UUID()
    @State private var holdTask: Task<Void, Never>?
    @State private var holdStarted = false
    @State private var touchStart: TimeInterval = 0
    private let holdThreshold: TimeInterval = 0.24

    var body: some View {
        ZStack {
            Circle().fill(press.phase == .recording || press.phase == .ready
                ? Color.red.opacity(0.70) : (compact ? Color.clear : StarTheme.panel))
            if press.phase == .processing {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: press.phase == .recording || press.phase == .ready ? "waveform" : "mic.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(StarTheme.accent)
            }
        }
        .frame(width: compact ? 36 : 42, height: compact ? 36 : 42)
        .opacity(disabled && press.phase == .idle ? 0.5 : 1)
        .contentShape(Circle())
        .highPriorityGesture(DragGesture(minimumDistance: 0)
            .updating($touchActive) { _, active, _ in active = true }
            .onChanged { _ in
                guard !ownsTouch, !disabled, press.phase == .idle else { return }
                ownsTouch = true
                touchID = UUID()
                touchStart = ProcessInfo.processInfo.systemUptime
                holdStarted = false
                let id = touchID
                if onTap == nil {
                    holdStarted = true
                    onStart()
                    press.begin(onText: onText)
                } else {
                    holdTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: UInt64(holdThreshold * 1_000_000_000))
                        guard !Task.isCancelled, ownsTouch, touchID == id, !disabled else { return }
                        holdStarted = true
                        onStart()
                        press.begin(onText: onText)
                    }
                }
            }
            .onEnded { _ in
                guard ownsTouch else { return }
                ownsTouch = false
                holdTask?.cancel(); holdTask = nil
                if holdStarted {
                    holdStarted = false
                    press.release()
                } else if ProcessInfo.processInfo.systemUptime - touchStart < holdThreshold {
                    onTap?()
                }
            })
        .onChange(of: touchActive) { _, active in
            guard !active, ownsTouch else { return }
            let id = touchID
            // GestureState also resets on cancellation. Allow a normal onEnded
            // to run first; if it never arrives, discard the unsent capture.
            DispatchQueue.main.async {
                guard ownsTouch, touchID == id else { return }
                ownsTouch = false
                holdTask?.cancel(); holdTask = nil
                holdStarted = false
                press.cancel()
            }
        }
        .onDisappear {
            holdTask?.cancel(); holdTask = nil
            if ownsTouch { ownsTouch = false; holdStarted = false; press.cancel() }
        }
        .accessibilityLabel(onTap == nil ? "长按说话，松开发送" : "轻点连续语音，长按说话")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onAccessibleInput() }
    }
}

private struct DismissibleHint: View {
    let text: String
    let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            Text(text)
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark.circle")
                    .font(.caption2)
                    .frame(minWidth: 23, minHeight: 23)
                    .accessibilityLabel("关闭提示")
            }.buttonStyle(.plain)
        }.foregroundStyle(.orange)
    }
}

private struct PressSpeechStatus: View {
    @ObservedObject var press: PressToSpeak

    var body: some View {
        if press.phase == .recording {
            Text("正在录音 · 松手发送").font(.caption2.bold()).foregroundStyle(.red)
        } else if press.phase == .ready {
            Text("已录满 18 秒 · 松手发送").font(.caption2.bold()).foregroundStyle(.orange)
        } else if press.phase == .processing {
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text("iPhone 正在识别…").font(.caption2)
                Button("取消") { press.cancel() }.font(.caption2).buttonStyle(.borderless)
            }
        } else if !press.message.isEmpty {
            DismissibleHint(text: press.message) { press.dismissMessage() }
        }
    }
}

private struct AgentProposalCard: View {
    let proposal: AgentTaskProposal
    @ObservedObject var chat: ChatStore
    @EnvironmentObject private var settings: DeviceSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("确认云端每日任务").font(.caption.bold())
            Text(proposal.draft.title).font(.caption)
            Text("\(proposal.draft.localTime) · \(proposal.draft.zone)").font(.caption2)
            Text(proposal.draft.query.isEmpty ? "检索全部已配置的 RSS 来源" : "关键词：\(proposal.draft.query)").font(.caption2)
            if proposal.draft.useModel {
                Text("AI 摘要可能消耗中转站额度。").font(.caption2).foregroundStyle(.orange)
            }
            Button("确认创建") { Task { await chat.confirmAgentTask(proposal, settings: settings) } }.tint(StarTheme.accent).disabled(chat.busy)
            Button("取消", role: .cancel) { chat.cancelAgentTask() }.font(.caption2)
        }.padding(6).background(StarTheme.panel, in: RoundedRectangle(cornerRadius: 10))
    }
}

// Foreground continuous-turn voice mode: auto endpoint detection, the same
// local-phone ASR / text model, then incremental TTS. Do not listen during
// playback until watch hardware echo cancellation is verified.
private struct LiveVoiceView: View {
    @ObservedObject var chat: ChatStore
    @StateObject private var capture = PressToSpeak()
    @EnvironmentObject private var settings: DeviceSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var running = false
    @State private var waitingForReply = false
    @State private var speaking = false
    @State private var quietSince: TimeInterval?
    @State private var sessionID = UUID()
    @State private var transcript = ""
    @State private var status = ""
    @AppStorage("watch-chat-font-size") private var chatFontSize = 14.0
    @ScaledMetric(relativeTo: .body) private var chatTextScale: CGFloat = 1
    private var messageFont: Font { .system(size: CGFloat(chatFontSize) * chatTextScale) }

    private var title: String {
        if speaking { return "星语正在说话" }
        if chat.busy { return "星语正在思考" }
        if capture.phase == .processing { return "正在识别" }
        if running, capture.phase == .recording { return capture.detectedSpeech ? "正在听你说" : "直接开口说话" }
        if running { return "准备收听" }
        return "语音已暂停"
    }

    private func start() {
        guard settings.hasKey, !chat.busy, !chat.agentMutationBusy else { return }
        guard chat.proposal == nil, chat.agentProposal == nil else {
            status = "请先确认或取消待处理任务。"; return
        }
        chat.stopSpeech()
        chat.error = ""
        status = ""
        sessionID = UUID()
        running = true
        waitingForReply = false
        quietSince = nil
        listen()
    }

    private func listen() {
        guard running, !chat.busy, !chat.isSpeaking, capture.phase == .idle else { return }
        let id = sessionID
        capture.begin(automatic: true) { text in
            guard running, sessionID == id, !chat.busy else { return }
            transcript = text
            waitingForReply = true
            quietSince = nil
            chat.continuousVoice = true
            chat.autoRead = true
            chat.send(text, settings: settings)
        }
        if capture.phase == .idle { running = false }
    }

    private func tick() {
        let playing = chat.isSpeaking
        if speaking != playing { speaking = playing }
        guard running else { return }
        if waitingForReply {
            if chat.busy || playing { quietSince = nil; return }
            if chat.requestFailed || !chat.error.isEmpty || chat.proposal != nil || chat.agentProposal != nil {
                pause(cancelRequest: false)
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            if let quietSince, now - quietSince >= 0.35 {
                waitingForReply = false
                self.quietSince = nil
                listen()
            } else if quietSince == nil {
                quietSince = now
            }
        } else if capture.phase == .idle {
            running = false // Speech timeout, permission, connection or ASR failure.
            chat.continuousVoice = false
            chat.autoRead = false
        }
    }

    private func pause(cancelRequest: Bool = true) {
        sessionID = UUID()
        running = false
        capture.cancel()
        if cancelRequest, waitingForReply, chat.busy, !chat.agentMutationBusy { chat.stop() }
        chat.stopSpeech()
        chat.continuousVoice = false
        chat.autoRead = false
        waitingForReply = false
        quietSince = nil
        speaking = false
    }

    private func interrupt() {
        guard !chat.agentMutationBusy else { return }
        if chat.busy { chat.stop() }
        chat.stopSpeech()
        speaking = false
        if chat.proposal != nil || chat.agentProposal != nil {
            pause(cancelRequest: false)
        } else {
            // Wait briefly for speaker output to settle before opening the mic.
            waitingForReply = true
            quietSince = nil
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                OrbitMark(voice: true, active: running).frame(width: 22, height: 22)
                Text("实时语音").font(.caption.bold())
                Spacer()
                Text("实验").font(.caption2).foregroundStyle(.secondary)
            }
            Text(title).font(.caption2.bold())
                .foregroundStyle(capture.phase == .recording ? .green : StarTheme.accent)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if !transcript.isEmpty {
                        Text(transcript).font(messageFont).foregroundStyle(StarTheme.accent)
                    }
                    if !chat.liveText.isEmpty {
                        Text(chat.liveText).font(messageFont).fixedSize(horizontal: false, vertical: true)
                    } else if let last = chat.turns.last, last.role == "assistant" {
                        Text(last.text).font(messageFont).fixedSize(horizontal: false, vertical: true)
                    } else if transcript.isEmpty {
                        Text("说完停顿自动发送（消耗文本额度），回复结束后继续收听。")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if !capture.message.isEmpty {
                        DismissibleHint(text: capture.message) { capture.dismissMessage() }
                    }
                    if !chat.error.isEmpty {
                        DismissibleHint(text: chat.error) { chat.error = "" }
                    }
                    if chat.requestFailed && chat.turns.last?.role == "user" {
                        Button("↻ 重试（可能计费）") {
                            chat.retry(settings: settings)
                        }.font(.caption2).disabled(chat.busy)
                    }
                    if !status.isEmpty {
                        DismissibleHint(text: status) { status = "" }
                    }
                    if let proposal = chat.proposal {
                        Text("确认提醒：\(proposal.title)").font(.caption)
                        Button("确认添加") { Task { await chat.confirmReminder(proposal) } }.disabled(chat.busy)
                        Button("取消") { chat.proposal = nil }.font(.caption2)
                    }
                    if let proposal = chat.agentProposal {
                        AgentProposalCard(proposal: proposal, chat: chat).environmentObject(settings)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 4) {
                if running {
                    if (chat.busy || speaking), !chat.agentMutationBusy {
                        Button("打断") { interrupt() }.tint(StarTheme.accent)
                    } else {
                        Button("暂停") { pause() }.tint(StarTheme.accent)
                    }
                } else {
                    Button("继续") { start() }
                        .tint(StarTheme.accent).disabled(chat.busy || chat.agentMutationBusy)
                }
                Button("结束") { pause(); dismiss() }.tint(.red)
            }.font(.caption2).buttonStyle(.bordered)
        }
        .padding(.horizontal, 3)
        .background(StarTheme.ink)
        .task {
            start()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
                tick()
            }
        }
        // Lowering the wrist pauses capture/playback, but never cancels an already
        // submitted model request. The system may suspend networking separately.
        .onChange(of: scenePhase) { _, phase in if phase != .active { pause(cancelRequest: false) } }
        .onDisappear { pause(cancelRequest: false) }
        .task(id: status) {
            guard !status.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            status = ""
        }
    }
}

// Both the chat bar and the voice shortcut use the same local press-to-speak
// capture. Native keyboard dictation is always available as an explicit alternative.
private struct QuickInputView: View {
    let mode: InputMode
    @ObservedObject var chat: ChatStore
    @ObservedObject var press: PressToSpeak
    @EnvironmentObject private var settings: DeviceSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var text = ""
    @FocusState private var focused: Bool
    @AppStorage("watch-chat-font-size") private var chatFontSize = 14.0
    @ScaledMetric(relativeTo: .body) private var chatTextScale: CGFloat = 1
    private var messageFont: Font { .system(size: CGFloat(chatFontSize) * chatTextScale) }

    private var isVoice: Bool { mode == .voice }
    private var latestAnswer: String? { chat.turns.last(where: { $0.role == "assistant" })?.text }
    private var canSend: Bool {
        settings.hasKey && !chat.busy && press.phase == .idle && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        let message = text
        text = ""
        focused = false
        press.dismissMessage()
        chat.stopSpeech()
        chat.send(message, settings: settings)
        if !isVoice { dismiss() }
    }

    var body: some View {
        VStack(spacing: 4) {
            ScrollView {
            VStack(spacing: 8) {
                OrbitMark(voice: true, active: chat.busy || press.phase == .recording)
                    .frame(width: 74, height: 74)
                Text(isVoice ? "随时开口" : "快速听写").font(.headline)
                Text(isVoice ? "按住下方麦克风说话，松手发送。也可使用系统听写。" : "点输入框的麦克风，确认文字后发送。")
                    .font(.caption2).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if isVoice, !chat.liveText.isEmpty {
                    Text(chat.liveText).font(messageFont)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if isVoice, let answer = latestAnswer {
                    Text(answer).font(messageFont)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Button { chat.speak(answer) } label: { Label("重听", systemImage: "speaker.wave.2") }
                        Button { chat.stopSpeech() } label: { Image(systemName: "stop.fill").accessibilityLabel("停止朗读") }
                    }.font(.caption2).buttonStyle(.borderless).foregroundStyle(StarTheme.accent)
                }
                if chat.busy {
                    ProgressView("正在思考…").font(.caption)
                    if !chat.agentMutationBusy { Button("停止请求") { chat.stop() }.font(.caption) }
                }
                if !chat.error.isEmpty {
                    DismissibleHint(text: chat.error) { chat.error = "" }
                }
                if chat.requestFailed && chat.turns.last?.role == "user" && !chat.busy {
                    Button("↻ 重试（可能计费）") { chat.retry(settings: settings) }.font(.caption2)
                }
                TextField("开始听写 / 输入", text: $text)
                    .focused($focused)
                    .onSubmit(send)
                    .disabled(press.phase != .idle)
                Button(action: send) {
                    Label("发送", systemImage: "arrow.up.circle.fill")
                }.buttonStyle(.borderedProminent).tint(StarTheme.accent).disabled(!canSend)
                if let proposal = chat.proposal {
                    Text("\(proposal.title) · \(proposal.minutes)分钟后").font(.caption2)
                    Button("确认提醒") { Task { await chat.confirmReminder(proposal) } }.tint(StarTheme.accent)
                    Button("取消提醒") { chat.proposal = nil }.font(.caption2)
                }
                if let proposal = chat.agentProposal { AgentProposalCard(proposal: proposal, chat: chat).environmentObject(settings) }
                Button("返回聊天") { dismiss() }.font(.caption)
            }
            .padding(4)
            }
            if isVoice {
                PressSpeechStatus(press: press)
                PressSpeechButton(press: press, disabled: chat.busy || !settings.hasKey,
                    onStart: { chat.stopSpeech() },
                    onText: { message in chat.autoRead = true; chat.send(message, settings: settings) },
                    onAccessibleInput: { focused = true })
            }
        }
        .background(StarTheme.ink)
        .onAppear { chat.autoRead = isVoice }
        .onDisappear { press.cancel() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { press.cancel() } }
    }
}

struct WatchSettingsView: View {
    @EnvironmentObject private var settings: DeviceSettings
    @Environment(\.dismiss) private var dismiss
    @State private var draft = RelayConfig()
    @State private var newKey = ""
    @State private var message = ""
    @State private var showWipe = false
    @AppStorage("watch-reply-alerts-v1") private var replyAlerts = true
    @AppStorage("watch-chat-font-size") private var chatFontSize = 14.0
    @AppStorage("watch-chat-immersive-layout") private var immersiveLayout = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text("连接设置").font(.headline)
                Text("聊天字号 · \(Int(chatFontSize))").font(.caption2)
                HStack(spacing: 4) {
                    ForEach([13.0, 14.0, 15.0, 17.0], id: \.self) { size in
                        Button {
                            chatFontSize = size
                        } label: {
                            Text("\(Int(size))")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(chatFontSize == size ? StarTheme.accent.opacity(0.3) : StarTheme.panel,
                                            in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("聊天字号 \(Int(size))")
                        .accessibilityAddTraits(chatFontSize == size ? .isSelected : [])
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Toggle("沉浸式布局", isOn: $immersiveLayout)
                Text("减少上下留白；若圆角裁切或时间重叠，可关闭。").font(.caption2).foregroundStyle(.secondary)
                Text("Base URL").font(.caption2)
                TextField("HTTPS 地址", text: $draft.baseURL)
                Text("模型 ID").font(.caption2)
                TextField("模型", text: $draft.model)
                SecureField(settings.hasKey ? "留空保留 Key" : "输入 Key", text: $newKey)
                Toggle("实验工具", isOn: $draft.useTools)
                Toggle("全网搜索工具", isOn: $draft.webAgentSearch)
                Text("实时查询通过星语云端搜索、阅读网页。每次最多 3 次工具调用、4 轮模型请求；中转站可能计费。").font(.caption2).foregroundStyle(.secondary)
                Toggle("流式回复", isOn: $draft.streamReplies)
                Toggle("回复完成提醒", isOn: $replyAlerts)
                    .onChange(of: replyAlerts) { _, enabled in
                        if enabled { Task { await ReplyCompletionAlert.preparePermission() } }
                    }
                Text("亮屏轻震；息屏收到回复时显示系统通知。首次需授权通知，后台运行受系统限制。").font(.caption2).foregroundStyle(.secondary)
                Text("上下文上限 · \(draft.contextLimit / 1000) 千字符").font(.caption2)
                HStack {
                    Button {
                        if let smaller = RelayConfig.contextOptions.last(where: { $0 < draft.contextCharacters }) {
                            draft.contextCharacters = smaller
                        }
                    } label: { Image(systemName: "minus") }
                    .disabled(draft.contextCharacters <= (RelayConfig.contextOptions.first ?? 20_000))
                    .accessibilityLabel("减少上下文")
                    Spacer()
                    Button {
                        if let larger = RelayConfig.contextOptions.first(where: { $0 > draft.contextCharacters }) {
                            draft.contextCharacters = larger
                        }
                    } label: { Image(systemName: "plus") }
                    .disabled(draft.contextCharacters >= (RelayConfig.contextOptions.last ?? 1_000_000))
                    .accessibilityLabel("增加上下文")
                }
                .frame(minHeight: 36)
                .fixedSize(horizontal: false, vertical: true)
                Text("长期记忆：\(draft.personalMemory.count) 字符（在 iPhone 编辑后同步）").font(.caption2).foregroundStyle(.secondary)
                Text("输出上限：\(draft.maxTokens)").font(.caption2)
                Button("安全保存") {
                    do {
                        try settings.save(config: draft, key: newKey.isEmpty ? settings.key : newKey)
                        newKey = ""
                        dismiss()
                    } catch { message = error.localizedDescription }
                }.tint(StarTheme.accent)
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
