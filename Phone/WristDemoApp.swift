import SwiftUI

@main
struct WristDemoApp: App {
    @StateObject private var settings = DeviceSettings()
    var body: some Scene {
        WindowGroup { PhoneHomeView().environmentObject(settings) }
    }
}

struct PhoneHomeView: View {
    @EnvironmentObject private var settings: DeviceSettings
    @State private var draft = RelayConfig()
    @State private var keyDraft = ""
    @State private var confirmWipe = false
    @State private var confirmDeleteBackup = false
    @State private var showAgent = false
    @State private var showAgentSettings = false
    @State private var speechStatus = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        OrbitMark().frame(width: 66, height: 66)
                        Text("星语").font(.largeTitle.bold())
                        Text("你的腕上智能伙伴").font(.headline).foregroundStyle(StarTheme.accent)
                        Text("在 iPhone 配置自定义 API，再把设置发送给你的 Apple Watch。").foregroundStyle(.secondary)
                    }.padding(.vertical, 5)
                }
                Section("Anthropic Messages") {
                    TextField("HTTPS Base URL", text: $draft.baseURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("模型 ID", text: $draft.model).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(settings.hasKey ? "已保存，留空保持原 Key" : "API Key", text: $keyDraft)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Stepper("最大输出：\(draft.maxTokens)", value: $draft.maxTokens, in: 256...4096, step: 256)
                    Toggle("本地智能工具（实验）", isOn: $draft.useTools)
                    Text("默认只进行对话。开启后可查询时间、提出提醒建议（必须在手表确认）。中转站不支持工具时关闭。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("长期记忆与速度") {
                    Toggle("全网搜索工具", isOn: $draft.webAgentSearch)
                    Text("实时查询通过星语云端搜索、阅读网页。每次最多 3 次工具调用、4 轮模型请求；中转站可能计费。").font(.caption2).foregroundStyle(.secondary)
                    Toggle("流式回复", isOn: $draft.streamReplies)
                    Picker("上下文上限", selection: $draft.contextCharacters) {
                        ForEach(RelayConfig.contextOptions, id: \.self) { count in
                            Text("\(count / 1000) 千字符").tag(count)
                        }
                    }
                    Text("默认最高 100 万字符（不是 token）。实际容量取决于模型和中转站。流式可边生成边显示；工具模式使用普通回复。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("我的长期记忆").font(.headline)
                    TextEditor(text: $draft.personalMemory)
                        .frame(minHeight: 100)
                        .onChange(of: draft.personalMemory) { _, value in
                            if value.count > 16_000 { draft.personalMemory = String(value.prefix(16_000)) }
                        }
                    Text("可填写你的称呼、偏好、工作、目标；保存并同步手表后，每次请求都会发送到你配置的 API。不要填写密码、密钥或单位机密。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button {
                        do {
                            let secret = keyDraft.isEmpty ? settings.key : keyDraft
                            try settings.save(config: draft, key: secret)
                            keyDraft = ""
                            settings.status = "已安全保存到 iPhone 钥匙串。"
                        } catch { settings.status = error.localizedDescription }
                    } label: { Label("保存设置", systemImage: "lock.shield") }
                    Button {
                        do {
                            let secret = keyDraft.isEmpty ? settings.key : keyDraft
                            try settings.save(config: draft, key: secret)
                            keyDraft = ""
                            settings.sendToWatch()
                        } catch { settings.status = error.localizedDescription }
                    } label: { Label("保存并发送到 Apple Watch", systemImage: "applewatch.radiowaves.left.and.right") }
                    HStack {
                        Circle().fill(settings.reachable ? Color.green : Color.orange).frame(width: 8, height: 8)
                        Text(settings.reachable ? "手表可连接" : "先打开手表应用，保持亮屏").font(.footnote)
                    }
                    if !settings.status.isEmpty { Text(settings.status).font(.footnote) }
                } footer: {
                    Text("API Key 存在设备系统钥匙串中，不写入源码、日志或 iCloud。请求正文会直接发送给你配置的 HTTPS 服务；不要输入公司机密、密码或个人敏感信息。服务商可能计费。")
                }
                Section("本机语音识别") {
                    Button("开启 iPhone 本机语音识别") {
                        PhoneSpeechBridge.shared.enable { speechStatus = $0 }
                    }
                    Text("手表轻点麦克风进入连续语音，按住则松手发送。连续模式检测停顿后自动转为文字并发送，回复后再次收听。首次需授权手表麦克风；每段最长 18 秒，音频只发送到已配对 iPhone 本机识别。").font(.footnote).foregroundStyle(.secondary)
                    Text(speechStatus.isEmpty
                        ? (UserDefaults.standard.bool(forKey: "press-speech-local-enabled") ? "本机语音识别已开启" : "尚未开启本机语音识别")
                        : speechStatus)
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("停用本机语音识别") { UserDefaults.standard.set(false, forKey: "press-speech-local-enabled"); speechStatus = "已停用本机语音识别。" }
                }
                Section("星语免费云端") {
                    Button { showAgentSettings = true } label: { Label("服务端连接 / 同步", systemImage: "cloud") }
                    Button { showAgent = true } label: { Label("任务管理与收件箱", systemImage: "tray") }
                    Text("任务与新闻由云端按计划执行，打开手表收件箱即可读取；暂不支持后台推送。").font(.footnote).foregroundStyle(.secondary)
                }
                Section("聊天记录本地备份") {
                    if let info = settings.backupInfo {
                        LabeledContent("备份记录", value: "\(info.count) 条")
                        LabeledContent("最后备份", value: info.created.formatted(date: .abbreviated, time: .shortened))
                        Button {
                            settings.restoreToWatch()
                        } label: { Label("发送备份到 Apple Watch", systemImage: "arrow.down.to.line") }
                        Button("删除本机备份", role: .destructive) { confirmDeleteBackup = true }
                    } else {
                        Text("暂无备份。在手表点击右上角本地备份图标，选择备份到 iPhone。")
                            .foregroundStyle(.secondary)
                    }
                    if !settings.backupStatus.isEmpty { Text(settings.backupStatus).font(.footnote) }
                    Text("备份保存在本机应用沙盒，不含 API Key，不进入 iCloud。恢复须在手表再次确认；卸载手机端 App 会丢失本机备份。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button("清除 iPhone 端密钥与设置", role: .destructive) { confirmWipe = true }
                    Text("此操作不会清除手表端密钥，请在手表设置中单独清除。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .sheet(isPresented: $showAgentSettings) { AgentSettingsView().environmentObject(settings) }
            .sheet(isPresented: $showAgent) { AgentDashboardView().environmentObject(settings) }
            .navigationTitle("星语 · 配置")
            .tint(StarTheme.accent)
            .preferredColorScheme(.dark)
            .onAppear { draft = settings.config }
            .confirmationDialog("删除 iPhone 本地聊天备份？", isPresented: $confirmDeleteBackup) {
                Button("删除", role: .destructive) { settings.removeBackup() }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("清除本机密钥和设置？", isPresented: $confirmWipe) {
                Button("清除", role: .destructive) { settings.clear(); draft = settings.config; keyDraft = ""; settings.status = "本机设置已清除。" }
            }
        }
    }
}
