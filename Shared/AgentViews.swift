import SwiftUI

struct AgentSettingsView: View {
    @EnvironmentObject private var settings: DeviceSettings
    @Environment(\.dismiss) private var dismiss
    @State private var draft = AgentConfig()
    @State private var token = ""
    @State private var busy = false
    @State private var confirmClear = false
    @State private var status = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("星语云端").font(.headline)
                Text("独立服务端地址与访问令牌；不是聊天模型的 API Key。").font(.caption2).foregroundStyle(.secondary)
                TextField("HTTPS 服务端地址", text: $draft.baseURL)
                SecureField(settings.hasAgentToken ? "留空保留令牌" : "访问令牌", text: $token)
                Toggle("允许 AI 调用云端工具", isOn: $draft.useTools)
                Text("开启后，AI 可以查询云端任务、提出每日任务建议。任务按配置使用 RSS；即时全网搜索需开启连接设置中的全网搜索工具。实际创建需确认。").font(.caption2).foregroundStyle(.secondary)
                Button("保存") { save(sync: false) }.tint(StarTheme.accent).disabled(busy)
                #if os(iOS)
                Button("保存并同步手表") { save(sync: true) }.tint(StarTheme.accent).disabled(busy)
                #endif
                Button("测试连接") { test() }.disabled(busy)
                if busy { ProgressView().controlSize(.small) }
                if !status.isEmpty { Text(status).font(.caption2).foregroundStyle(.secondary) }
                if !settings.agentStatus.isEmpty { Text(settings.agentStatus).font(.caption2) }
                Button("清除本机服务端连接", role: .destructive) { confirmClear = true }.font(.caption)
                Button("返回") { dismiss() }.buttonStyle(.borderless)
            }.padding(6)
        }
        .onAppear { draft = settings.agentConfig }
        .confirmationDialog("仅清除本机连接，不删除云端任务。", isPresented: $confirmClear) {
            Button("清除", role: .destructive) { settings.clearAgent(); draft = AgentConfig(); token = "" }
        }
    }
    private func save(sync: Bool) {
        do {
            let proposed = token.isEmpty ? settings.agentToken : token
            if token.isEmpty && settings.hasAgentToken && draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines) != settings.agentConfig.baseURL {
                status = "更改服务端地址时，请重新输入访问令牌。"; return
            }
            try settings.saveAgent(config: draft, token: proposed)
            token = ""; status = "✓ 已安全保存到本机钥匙串。"
            #if os(iOS)
            if sync { settings.sendAgentToWatch() }
            #endif
        } catch { status = error.localizedDescription }
    }
    private func test() {
        guard !busy else { return }
        if token.isEmpty && settings.hasAgentToken && draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines) != settings.agentConfig.baseURL {
            status = "更改服务端地址时，请重新输入访问令牌。"; return
        }
        let client = AgentClient(config: draft, token: token.isEmpty ? settings.agentToken : token)
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let x = try await client.status()
                status = "✓ 已连接 · 定时器\(x.schedulerEnabled ? "开启" : "关闭") · RSS \(x.sources) 个 · 模型\(x.modelConfigured ? "已配置" : "未配置") · 搜索\(x.webSearchConfigured == true ? "已配置" : "未配置")"
            } catch { status = error.localizedDescription }
        }
    }
}

@MainActor
final class AgentDashboardStore: ObservableObject {
    @Published var tasks: [AgentTask] = []
    @Published var inbox: [AgentInboxItem] = []
    @Published var status: AgentStatus?
    @Published var busy = false
    @Published var message = ""
    func refresh(_ client: AgentClient) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do {
            // Independent reads; no mutations, no model calls.
            async let state = client.status()
            async let newTasks = client.tasks()
            async let newInbox = client.inbox()
            let (s,t,i) = try await (state,newTasks,newInbox)
            status = s; tasks = t; inbox = i; message = ""
        } catch { message = error.localizedDescription }
    }
    func save(_ client: AgentClient, id: String?, draft: AgentTaskDraft) async -> Bool {
        guard !busy else { return false }; busy = true
        do {
            let updated: AgentTask
            if let id { updated = try await client.update(id: id, draft: draft) }
            else { updated = try await client.create(draft) }
            tasks.removeAll { $0.id == updated.id }; tasks.append(updated)
            message = "✓ 任务已保存"; busy = false
            await refresh(client)
            return true
        } catch { message = error.localizedDescription; busy = false; return false }
    }
    func delete(_ client: AgentClient, item: AgentTask) async {
        guard !busy else { return }; busy = true
        do { try await client.delete(id: item.id); tasks.removeAll { $0.id == item.id }; message = "✓ 任务已删除" }
        catch { message = error.localizedDescription }
        busy = false
    }
    func markRead(_ client: AgentClient, item: AgentInboxItem) async {
        guard !busy, !item.read else { return }; busy = true
        do { try await client.markRead(id: item.id); message = "✓ 已读"; busy = false; await refresh(client) }
        catch { message = error.localizedDescription; busy = false }
    }
}
private struct AgentEditItem: Identifiable {
    let id = UUID()
    let task: AgentTask?
}
struct AgentDashboardView: View {
    @EnvironmentObject private var settings: DeviceSettings
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = AgentDashboardStore()
    @State private var editor: AgentEditItem?
    @State private var showSettings = false
    @State private var deleteTarget: AgentTask?
    @State private var confirmDelete = false
    @State private var showInbox = true
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("星语云端").font(.headline)
                        Spacer()
                        Button { showSettings = true } label: { Image(systemName: "gearshape").accessibilityLabel("连接设置") }.buttonStyle(.borderless)
                    }
                    if let client = settings.agentClient {
                        if let info = store.status {
                            Text("定时器\(info.schedulerEnabled ? "开启" : "关闭") · RSS \(info.sources) · 模型\(info.modelConfigured ? "已配置" : "未配置")")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        HStack {
                            Button("刷新") { Task { await store.refresh(client) } }.font(.caption2).disabled(store.busy)
                            Button { showInbox.toggle() } label: { Text(showInbox ? "任务 \(store.tasks.count)" : "收件箱 \(store.inbox.filter { !$0.read }.count)") }.font(.caption2)
                        }
                        if store.busy { ProgressView().controlSize(.small) }
                        if !store.message.isEmpty { Text(store.message).font(.caption2).foregroundStyle(.secondary) }
                        if showInbox {
                            Text("收件箱").font(.caption.bold())
                            if store.inbox.isEmpty { Text("暂无消息").font(.caption2).foregroundStyle(.secondary) }
                            ForEach(store.inbox) { item in
                                NavigationLink {
                                    ScrollView {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Text(item.title).font(.headline)
                                            Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                                            Text(item.content).font(.body)
                                            if !item.read { Button("标为已读") { Task { await store.markRead(client, item: item) } }.disabled(store.busy) }
                                            if !store.message.isEmpty { Text(store.message).font(.caption2) }
                                        }.padding(3)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack { if !item.read { Circle().fill(StarTheme.accent).frame(width: 6,height: 6) }; Text(item.title).font(.caption.bold()) }
                                        Text(item.date.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        } else {
                            HStack { Text("每日任务").font(.caption.bold()); Spacer(); Button { editor = AgentEditItem(task: nil) } label: { Image(systemName: "plus").accessibilityLabel("新建任务") }.buttonStyle(.borderless).disabled(store.busy) }
                            if store.tasks.isEmpty { Text("暂无任务").font(.caption2).foregroundStyle(.secondary) }
                            ForEach(store.tasks) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).font(.caption.bold())
                                    Text("\(item.localTime) · \(item.enabled ? "启用" : "暂停")\(item.running ? " · 运行中" : "")").font(.caption2).foregroundStyle(.secondary)
                                    if item.enabled { Text("下次：\(item.nextDate.formatted(date: .abbreviated, time: .shortened))").font(.caption2).foregroundStyle(.secondary) }
                                    HStack {
                                        Button("编辑") { editor = AgentEditItem(task: item) }.font(.caption2).disabled(store.busy || item.running)
                                        Button("删除", role: .destructive) { deleteTarget = item; confirmDelete = true }.font(.caption2).disabled(store.busy || item.running)
                                    }.buttonStyle(.borderless)
                                }.padding(7).frame(maxWidth: .infinity, alignment: .leading).background(StarTheme.panel, in: RoundedRectangle(cornerRadius: 9))
                            }
                        }
                    } else {
                        Text("先在 iPhone 配置服务端地址和访问令牌。").font(.caption2)
                        Button("设置") { showSettings = true }
                    }
                    Button("返回聊天") { dismiss() }.font(.caption).buttonStyle(.borderless)
                }.padding(4)
            }
            .background(StarTheme.ink)
            .task { if let client = settings.agentClient { await store.refresh(client) } }
            .sheet(isPresented: $showSettings, onDismiss: { if let client = settings.agentClient { Task { await store.refresh(client) } } }) { AgentSettingsView().environmentObject(settings) }
            .sheet(item: $editor) { item in
                if let client = settings.agentClient {
                    AgentTaskEditor(store: store, client: client, task: item.task, modelConfigured: store.status?.modelConfigured ?? false)
                }
            }
            .confirmationDialog("删除这个云端任务？已有收件箱消息不会被删除。", isPresented: $confirmDelete) {
                Button("删除", role: .destructive) { if let target = deleteTarget, let client = settings.agentClient { Task { await store.delete(client, item: target) } }; deleteTarget = nil }
                Button("取消", role: .cancel) { deleteTarget = nil }
            }
            .tint(StarTheme.accent)
            .preferredColorScheme(.dark)
        }
    }
}
private struct AgentTaskEditor: View {
    @ObservedObject var store: AgentDashboardStore
    let client: AgentClient
    let task: AgentTask?
    let modelConfigured: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var draft = AgentTaskDraft()
    @State private var message = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text(task == nil ? "新建每日任务" : "编辑任务").font(.headline)
                TextField("任务名称", text: $draft.title)
                TextField("关键词（可为空）", text: $draft.query)
                TextField("每日时间 HH:mm", text: $draft.localTime)
                Picker("时区", selection: $draft.zone) { ForEach(AgentTaskDraft.zones, id: \.self) { Text($0).tag($0) } }
                Toggle("启用任务", isOn: $draft.enabled)
                Toggle("AI 摘要（可能计费）", isOn: $draft.useModel).disabled(!modelConfigured && !draft.useModel)
                if !modelConfigured { Text("服务端尚未配置模型，先使用 RSS 原始摘要。").font(.caption2).foregroundStyle(.secondary) }
                if draft.useModel { Text("创建启用的摘要任务后，中转站可能按每日调用计费。").font(.caption2).foregroundStyle(.orange) }
                Button("确认保存") {
                    do {
                        let validated = try draft.validated()
                        Task { if await store.save(client, id: task?.id, draft: validated) { dismiss() } else { message = store.message } }
                    } catch { message = error.localizedDescription }
                }.tint(StarTheme.accent).disabled(store.busy)
                if !message.isEmpty { Text(message).font(.caption2).foregroundStyle(.orange) }
                Button("取消") { dismiss() }.buttonStyle(.borderless)
            }.padding(5)
        }
        .onAppear { if let task { draft = task.draft } }
    }
}
