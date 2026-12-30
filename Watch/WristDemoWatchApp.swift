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
    @Published private(set) var agentMutationBusy = false
    @Published var error = ""
    @Published var proposal: ReminderProposal?
    @Published var agentProposal: AgentTaskProposal?
    private var pendingAgent: AgentClient?
    @Published private(set) var liveText = ""
    var autoRead = false
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private let historyKey = "chat-history-v2"
    private let historyFile = ChatHistoryDisk()
    private let speaker = AVSpeechSynthesizer()

    func speak(_ text: String) {
        speaker.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: String(text.prefix(1500)))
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
        do { try config.validate(key: key) } catch { self.error = error.localizedDescription; return }
        let snapshot = turns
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
                    }
                }
                guard generation == token, !Task.isCancelled else { return }
                liveText = ""
                turns.append(ChatTurn(role: "assistant", text: reply.text))
                proposal = reply.reminder
                agentProposal = reply.agentTask
                pendingAgent = reply.agentTask == nil ? nil : agent
                persist()
                WKInterfaceDevice.current().play(.success)
                if autoRead { speak(reply.text) }
            } catch is CancellationError {
                // User cancelled. Nothing is retried automatically.
            } catch {
                guard generation == token else { return }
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
        NavigationStack {
            ScrollViewReader { proxy in
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        OrbitMark().frame(width: 20, height: 20)
                        Text("星语").font(.caption.bold())
                        Spacer()
                        Button { showAgent = true } label: { Image(systemName: "tray").accessibilityLabel("任务与收件箱") }
                            .buttonStyle(.borderless).foregroundStyle(StarTheme.accent)
                        Button { showMore = true } label: { Image(systemName: "ellipsis").accessibilityLabel("更多") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                    }.padding(.horizontal, 3)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 9) {
                            if !settings.hasKey {
                                Text("先配置 API").font(.headline)
                                Text("在 iPhone 上的星语填写模型设置并同步。").font(.caption2).foregroundStyle(.secondary)
                                Button("配置") { showSettings = true }.tint(StarTheme.accent)
                            } else if chat.turns.isEmpty {
                                VStack(spacing: 8) {
                                    OrbitMark().frame(width: 46, height: 46)
                                    Text("你好，我是星语").font(.headline)
                                    Text("点按输入，长按麦克风说话。").font(.caption2).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity).padding(.vertical, 8)
                            }
                            if chat.turns.count > displayedCount {
                                Button("显示更早消息") { displayedCount += 80 }.font(.caption2).buttonStyle(.borderless)
                            }
                            ForEach(Array(chat.turns.suffix(displayedCount))) { turn in
                                if turn.role == "user" {
                                    HStack { Spacer(minLength: 12)
                                        Text(turn.text).font(.body).padding(8)
                                            .background(StarTheme.message, in: RoundedRectangle(cornerRadius: 12))
                                    }
                                } else {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(turn.text).font(.body).fixedSize(horizontal: false, vertical: true)
                                        HStack(spacing: 13) {
                                            Button { chat.speak(turn.text) } label: { Image(systemName: "speaker.wave.2").accessibilityLabel("朗读") }
                                            Button { chat.stopSpeech() } label: { Image(systemName: "stop.fill").accessibilityLabel("停止朗读") }
                                        }.font(.caption2).buttonStyle(.borderless).foregroundStyle(StarTheme.accent)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 3)
                                }
                            }
                            if !chat.liveText.isEmpty {
                                Text(chat.liveText).font(.body).fixedSize(horizontal: false, vertical: true).id("live")
                            }
                            if chat.busy {
                                HStack { ProgressView().controlSize(.small); Text("处理中").font(.caption2); Spacer()
                                    if !chat.agentMutationBusy { Button { chat.stop() } label: { Image(systemName: "xmark.circle").accessibilityLabel("停止请求") }.buttonStyle(.borderless) }
                                }
                            }
                            if !chat.error.isEmpty {
                                Text(chat.error).font(.caption2).foregroundStyle(.orange)
                                if chat.turns.last?.role == "user" {
                                    Button("重试（可能计费）") { chat.retry(settings: settings) }.font(.caption2).disabled(chat.busy)
                                }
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
                            if !press.message.isEmpty { Text(press.message).font(.caption2).foregroundStyle(.secondary) }
                            Color.clear.frame(height: 1).id("bottom")
                        }.padding(.horizontal, 3)
                    }
                    if settings.hasKey {
                        HStack(spacing: 6) {
                            TextFieldLink(prompt: Text("输入或听写"), label: {
                                HStack { Text("问点什么…").font(.caption2).foregroundStyle(StarTheme.muted); Spacer(minLength: 2); Image(systemName: "arrow.up.circle").font(.caption) }
                                    .padding(.horizontal, 8).frame(minHeight: 35)
                                    .background(StarTheme.panel, in: Capsule())
                            }, onSubmit: { text in chat.autoRead = false; chat.send(text, settings: settings) })
                            .buttonStyle(.plain).disabled(chat.busy || press.phase != .idle)
                            ZStack {
                                Circle().fill(press.phase == .recording ? Color.red.opacity(0.70) : StarTheme.panel)
                                if press.phase == .processing { ProgressView().controlSize(.small) }
                                else { Image(systemName: press.phase == .recording ? "waveform" : "mic.fill").font(.system(size: 17, weight: .medium)).foregroundStyle(StarTheme.accent) }
                            }.frame(width: 38, height: 38).contentShape(Circle())
                                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                                    guard !chat.busy else { return }
                                    press.begin(onText: { text in chat.autoRead = true; chat.send(text, settings: settings) },
                                                onFallback: { inputMode = .voice })
                                }.onEnded { _ in press.release() })
                                .accessibilityLabel("长按说话，松开发送")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { inputMode = .voice }
                        }.padding(.horizontal, 2)
                    }
                }
                .background(StarTheme.ink)
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
                .onDisappear { press.cancel() }
                .onChange(of: scenePhase) { _, phase in if phase != .active { press.cancel() } }
                .onChange(of: chat.turns.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: chat.liveText.isEmpty) { _, empty in if !empty { proxy.scrollTo("live", anchor: .bottom) } }
                .onChange(of: chat.busy) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: settings.revision) { _, _ in press.cancel(); chat.clear() }
            }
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
                chat.stopSpeech()
            }) { mode in
                QuickInputView(mode: mode, chat: chat).environmentObject(settings)
            }
            .onOpenURL(perform: openShortcut)
            .tint(StarTheme.accent)
            .confirmationDialog("清除当前对话历史？", isPresented: $showClear) {
                Button("新对话", role: .destructive) { chat.clear() }
            }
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

// The relay is text-only. Voice mode uses native keyboard dictation and on-device
// speech synthesis rather than sending audio to a separate service.
private struct QuickInputView: View {
    let mode: InputMode
    @ObservedObject var chat: ChatStore
    @EnvironmentObject private var settings: DeviceSettings
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private var isVoice: Bool { mode == .voice }
    private var latestAnswer: String? { chat.turns.last(where: { $0.role == "assistant" })?.text }
    private var canSend: Bool {
        settings.hasKey && !chat.busy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        let message = text
        text = ""
        focused = false
        chat.stopSpeech()
        chat.send(message, settings: settings)
        if !isVoice { dismiss() }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                OrbitMark(voice: true, active: chat.busy)
                    .frame(width: 74, height: 74)
                Text(isVoice ? "随时开口" : "快速听写").font(.headline)
                Text(isVoice ? "使用系统听写，发送后自动朗读回答。" : "点输入框的麦克风，确认文字后发送。")
                    .font(.caption2).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if isVoice, !chat.liveText.isEmpty {
                    Text(chat.liveText).font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if isVoice, let answer = latestAnswer {
                    Text(answer).font(.footnote)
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
                    Text(chat.error).font(.caption2).foregroundStyle(.orange)
                    if chat.turns.last?.role == "user" && !chat.busy {
                        Button("重试（可能计费）") { chat.retry(settings: settings) }.font(.caption2)
                    }
                }
                TextField("开始听写 / 输入", text: $text)
                    .focused($focused)
                    .onSubmit(send)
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
        .background(StarTheme.ink)
        .onAppear { chat.autoRead = isVoice }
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
                Toggle("流式回复", isOn: $draft.streamReplies)
                Picker("上下文上限", selection: $draft.contextCharacters) {
                    ForEach(RelayConfig.contextOptions, id: \.self) { count in
                        Text("\(count / 1000) 千字符").tag(count)
                    }
                }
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
