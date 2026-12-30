import Foundation
import SwiftUI
import Security
import WatchConnectivity

enum DeviceKeychain {
    static let service = "com.wristdemo.relay"
    static let account = "api-key"
    static func query(_ account: String = DeviceKeychain.account) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func read(_ account: String = DeviceKeychain.account) -> String {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var output: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &output)
        guard status == errSecSuccess, let data = output as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ key: String, account: String = DeviceKeychain.account) throws {
        let data = Data(key.utf8)
        let status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw RelayError.secretStorage }
        var add = query(account)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw RelayError.secretStorage }
    }
    static func remove(_ account: String = DeviceKeychain.account) { SecItemDelete(query(account) as CFDictionary) }
}

final class DeviceSettings: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var config: RelayConfig
    @Published private(set) var hasKey: Bool
    @Published private(set) var agentConfig: AgentConfig
    @Published private(set) var hasAgentToken: Bool
    @Published var agentStatus = ""
    private static let agentAccount = "agent-token"
    @Published private(set) var reachable = false
    @Published var status = ""
    @Published private(set) var revision = UUID()
    @Published private(set) var backupInfo: HistoryBackupInfo?
    @Published var backupStatus = ""
    private let backupStore = HistoryBackupStore()

    override init() {
        if let data = UserDefaults.standard.data(forKey: "relay-config-v2"), let config = try? JSONDecoder().decode(RelayConfig.self, from: data) {
            self.config = config
        } else { config = RelayConfig() }
        hasKey = !DeviceKeychain.read().isEmpty
        if let data = UserDefaults.standard.data(forKey: "agent-config-v1"), let saved = try? JSONDecoder().decode(AgentConfig.self, from: data) { agentConfig = saved } else { agentConfig = AgentConfig() }
        hasAgentToken = !DeviceKeychain.read(Self.agentAccount).isEmpty
        super.init()
        if let backup = try? backupStore.current() { backupInfo = HistoryBackupInfo(backup) }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    var key: String { DeviceKeychain.read() }
    var agentToken: String { DeviceKeychain.read(Self.agentAccount) }
    var agentClient: AgentClient? {
        let token = agentToken
        guard (try? agentConfig.validate(token: token)) != nil else { return nil }
        return AgentClient(config: agentConfig, token: token)
    }
    func saveAgent(config next: AgentConfig, token: String) throws {
        var clean = next
        clean.baseURL = next.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        try clean.validate(token: secret)
        try DeviceKeychain.save(secret, account: Self.agentAccount)
        UserDefaults.standard.set(try JSONEncoder().encode(clean), forKey: "agent-config-v1")
        agentConfig = clean; hasAgentToken = true
    }
    func clearAgent() {
        DeviceKeychain.remove(Self.agentAccount)
        UserDefaults.standard.removeObject(forKey: "agent-config-v1")
        agentConfig = AgentConfig(); hasAgentToken = false; agentStatus = "本机服务端连接已清除。"
    }

    func save(config next: RelayConfig, key newKey: String) throws {
        var cleaned = next
        cleaned.baseURL = next.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.model = next.model.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.contextCharacters = cleaned.contextLimit
        cleaned.personalMemory = String(cleaned.personalMemory.prefix(16_000))
        let secret = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        try cleaned.validate(key: secret)
        let changed = config.baseURL != cleaned.baseURL || config.model != cleaned.model
        try DeviceKeychain.save(secret)
        UserDefaults.standard.set(try JSONEncoder().encode(cleaned), forKey: "relay-config-v2")
        config = cleaned
        hasKey = true
        if changed { revision = UUID() }
    }

    func clear() {
        DeviceKeychain.remove()
        UserDefaults.standard.removeObject(forKey: "relay-config-v2")
        config = RelayConfig()
        hasKey = false
        revision = UUID()
    }

    #if os(iOS)
    func sendAgentToWatch() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            agentStatus = RelayError.missingConnection.localizedDescription; return
        }
        guard let data = try? JSONEncoder().encode(agentConfig), hasAgentToken else { agentStatus = "请先保存服务端设置。"; return }
        let token = agentToken
        WCSession.default.sendMessage(["kind": "agent-settings-v1", "config": data, "token": token]) { [weak self] reply in
            DispatchQueue.main.async { self?.agentStatus = reply["ok"] as? Bool == true ? "✓ 服务端设置已发送到手表。" : "手表未保存服务端设置。" }
        } errorHandler: { [weak self] _ in DispatchQueue.main.async { self?.agentStatus = "发送失败，请打开手表后再试。" } }
    }
    func sendToWatch() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            status = RelayError.missingConnection.localizedDescription; return
        }
        let secret = key
        guard !secret.isEmpty, let encoded = try? JSONEncoder().encode(config) else {
            status = RelayError.missingKey.localizedDescription; return
        }
        status = "正在发送到已配对手表…"
        // A live, user-initiated device-to-device message only. No cloud or queued payload.
        WCSession.default.sendMessage(["kind": "relay-settings-v2", "config": encoded, "key": secret]) { [weak self] response in
            let ok = response["ok"] as? Bool == true
            DispatchQueue.main.async { self?.status = ok ? "✓ 手表已保存，可打开对话。" : "手表未保存，请检查手表设置。" }
        } errorHandler: { [weak self] _ in
            DispatchQueue.main.async { self?.status = "发送失败，请使手表应用保持亮屏，再试一次。" }
        }
    }
    #endif

    private func enqueueBackup(_ backup: HistoryBackup, kind: String) throws {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated else {
            backupStatus = "请先连接并打开手机、手表上的星语。"; return
        }
        guard !session.outstandingFileTransfers.contains(where: {
            $0.file.metadata?["kind"] as? String == kind
        }) else { backupStatus = "已有备份正在传输，请稍后查看。"; return }
        let url = try backupStore.stage(backup)
        session.transferFile(url, metadata: ["kind": kind, "backupID": backup.id.uuidString])
        backupStatus = "已加入后台传输队列，请在接收设备上确认。"
    }

    #if os(watchOS)
    func backupToPhone(turns: [ChatTurn]) {
        do {
            let backup = try HistoryBackup(config: config, turns: turns)
            try enqueueBackup(backup, kind: "star-history-backup-v1")
        } catch { backupStatus = error.localizedDescription }
    }

    func pendingRestore() throws -> HistoryBackup {
        guard let backup = try backupStore.current() else { throw BackupError.noBackup }
        guard backup.mayRestore(to: config) else { throw BackupError.differentAPI }
        return backup
    }
    #else
    func restoreToWatch() {
        do {
            guard let backup = try backupStore.current() else { throw BackupError.noBackup }
            try enqueueBackup(backup, kind: "star-history-restore-v1")
        } catch { backupStatus = error.localizedDescription }
    }
    #endif

    func removeBackup() {
        do {
            try backupStore.removeCurrent()
            backupInfo = nil
            backupStatus = "已清除本机备份。"
        } catch { backupStatus = "备份清除失败。" }
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        #if os(iOS)
        let expected = "star-history-backup-v1"
        #else
        let expected = "star-history-restore-v1"
        #endif
        guard file.metadata?["kind"] as? String == expected else { return }
        do {
            let info = try backupStore.accept(file: file.fileURL)
            DispatchQueue.main.async {
                self.backupInfo = info
                #if os(iOS)
                self.backupStatus = "✓ 手机本地备份已保存。"
                #else
                self.backupStatus = "✓ 备份已收到，等待你确认恢复。"
                #endif
            }
        } catch {
            DispatchQueue.main.async { self.backupStatus = "接收备份失败，原有记录未变更。" }
        }
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard let identifier = fileTransfer.file.metadata?["backupID"] as? String,
              let id = UUID(uuidString: identifier) else { return }
        backupStore.cleanupOutgoing(id: id)
        DispatchQueue.main.async {
            self.backupStatus = error == nil ? "传输完成，请在接收设备确认已保存。" : "传输失败，请打开两端 App 后重试。"
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let ready = error == nil && session.isReachable
        DispatchQueue.main.async { self.reachable = ready }
    }
    func sessionReachabilityDidChange(_ session: WCSession) {
        let ready = session.isReachable
        DispatchQueue.main.async { self.reachable = ready }
    }

    #if os(iOS)
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message["kind"] as? String == "press-speech-local-v1", let audio = message["audio"] as? Data else { replyHandler(["ok": false]); return }
        DispatchQueue.main.async { PhoneSpeechBridge.shared.transcribe(audio, completion: replyHandler) }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #else
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if message["kind"] as? String == "agent-settings-v1" {
            guard let encoded = message["config"] as? Data, let config = try? JSONDecoder().decode(AgentConfig.self, from: encoded), let token = message["token"] as? String else { replyHandler(["ok": false]); return }
            DispatchQueue.main.async {
                do { try self.saveAgent(config: config, token: token); self.agentStatus = "已从 iPhone 收到星语服务端设置"; replyHandler(["ok": true]) }
                catch { self.agentStatus = "无法保存服务端设置"; replyHandler(["ok": false]) }
            }
            return
        }
        guard message["kind"] as? String == "relay-settings-v2",
              let data = message["config"] as? Data,
              let config = try? JSONDecoder().decode(RelayConfig.self, from: data),
              let key = message["key"] as? String else { replyHandler(["ok": false]); return }
        DispatchQueue.main.async {
            do { try self.save(config: config, key: key); self.status = "已从 iPhone 收到设置"; replyHandler(["ok": true]) }
            catch { self.status = "无法保存设置"; replyHandler(["ok": false]) }
        }
    }
    #endif
}
