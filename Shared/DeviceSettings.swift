import Foundation
import SwiftUI
import Security
import WatchConnectivity

enum DeviceKeychain {
    static let service = "com.wristdemo.relay"
    static let account = "api-key"
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func read() -> String {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var output: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &output)
        guard status == errSecSuccess, let data = output as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ key: String) throws {
        let data = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw RelayError.secretStorage }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { throw RelayError.secretStorage }
    }
    static func remove() { SecItemDelete(query as CFDictionary) }
}

final class DeviceSettings: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var config: RelayConfig
    @Published private(set) var hasKey: Bool
    @Published private(set) var reachable = false
    @Published var status = ""
    @Published private(set) var revision = UUID()

    override init() {
        if let data = UserDefaults.standard.data(forKey: "relay-config-v2"), let config = try? JSONDecoder().decode(RelayConfig.self, from: data) {
            self.config = config
        } else { config = RelayConfig() }
        hasKey = !DeviceKeychain.read().isEmpty
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    var key: String { DeviceKeychain.read() }

    func save(config next: RelayConfig, key newKey: String) throws {
        var cleaned = next
        cleaned.baseURL = next.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.model = next.model.trimmingCharacters(in: .whitespacesAndNewlines)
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

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let ready = error == nil && session.isReachable
        DispatchQueue.main.async { self.reachable = ready }
    }
    func sessionReachabilityDidChange(_ session: WCSession) {
        let ready = session.isReachable
        DispatchQueue.main.async { self.reachable = ready }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #else
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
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
