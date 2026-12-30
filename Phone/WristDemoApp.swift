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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "sparkle.magnifyingglass").font(.system(size: 40)).foregroundStyle(.mint)
                        Text("腕上AI").font(.largeTitle.bold())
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
                Section {
                    Button("清除 iPhone 端密钥与设置", role: .destructive) { confirmWipe = true }
                    Text("此操作不会清除手表端密钥，请在手表设置中单独清除。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("配置助手")
            .onAppear { draft = settings.config }
            .confirmationDialog("清除本机密钥和设置？", isPresented: $confirmWipe) {
                Button("清除", role: .destructive) { settings.clear(); draft = settings.config; keyDraft = ""; settings.status = "本机设置已清除。" }
            }
        }
    }
}
