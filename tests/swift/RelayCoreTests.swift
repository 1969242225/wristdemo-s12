import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@main
struct RelayCoreTests {
    static func main() throws {
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { fatalError(message) }
        }
        var config = RelayConfig()
        for base in ["https://example.test", "https://example.test/", "https://example.test/v1", "https://example.test/v1/messages"] {
            config.baseURL = base
            let actual = try config.endpoint().absoluteString
            check(actual == "https://example.test/v1/messages", "Endpoint normalization failed")
        }
        config.baseURL = "https://example.test/custom"
        let custom = try config.endpoint().absoluteString
        check(custom == "https://example.test/custom/v1/messages", "Custom paths failed")
        for bad in ["http://example.test", "https://user:secret@example.test", "https://example.test?q=key", "https://example.test/#fragment"] {
            config.baseURL = bad
            do { _ = try config.endpoint(); fatalError("Accepted invalid endpoint") } catch {}
        }
        config.baseURL = "https://example.test"
        let key = "fixture-not-a-real-key"
        let turns = [ChatTurn(role: "user", text: "你好"), ChatTurn(role: "assistant", text: "你好！"), ChatTurn(role: "user", text: "请介绍自己")]
        let request = try RelayRequestBuilder.make(config: config, key: key, messages: RelayRequestBuilder.history(turns), enableTools: false)
        check(request.httpMethod == "POST", "wrong method")
        check(request.value(forHTTPHeaderField: "x-api-key") == key, "wrong auth header")
        check(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01", "wrong version")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        check(body["tools"] == nil, "tools should be off by default")
        check(body["stream"] as? Bool == false, "unexpected streaming")
        check((body["messages"] as? [[String: Any]])?.count == 3, "multi-turn history failed")
        check(!String(data: request.httpBody!, encoding: .utf8)!.contains(key), "credential included in body")
        let toolReq = try RelayRequestBuilder.make(config: config, key: key, messages: RelayRequestBuilder.history(turns), enableTools: true)
        let toolBody = try JSONSerialization.jsonObject(with: toolReq.httpBody!) as! [String: Any]
        check((toolBody["tools"] as? [[String: Any]])?.count == 2, "tool schemas missing")
        let fixture = Data(#"{"content":[{"type":"thinking","thinking":"private"},{"type":"text","text":"你好"},{"type":"text","text":"世界"}]}"#.utf8)
        let parsed = try RelayRequestBuilder.parse(fixture)
        check(RelayRequestBuilder.text(parsed) == "你好\n世界", "text block handling failed")
        check(ReminderProposal(title: "  ", minutes: 1) == nil, "blank reminder")
        check(ReminderProposal(title: "测试", minutes: 0) == nil, "invalid interval")
        check(ReminderProposal(title: "测试", minutes: 10081) == nil, "unbounded interval")
        check(ReminderProposal(title: "测试", minutes: 5) != nil, "valid reminder")
        print("RelayCore tests passed (mock data, no network).")
    }
}
