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
        // Accidental taps must not send model requests; valid voice releases can.
        check(!PressSpeechPolicy.canSubmit(duration: 0), "zero duration accepted")
        check(!PressSpeechPolicy.canSubmit(duration: 0.24), "accidental tap accepted")
        check(PressSpeechPolicy.canSubmit(duration: 0.25), "minimum hold rejected")
        check(PressSpeechPolicy.canSubmit(duration: 18), "max-duration hold rejected")
        check(!PressSpeechPolicy.canSubmit(duration: .nan), "invalid duration accepted")
        check(!PressSpeechPolicy.canTransfer(byteCount: 0), "empty recording accepted")
        check(PressSpeechPolicy.canTransfer(byteCount: 48_000), "valid recording rejected")
        check(!PressSpeechPolicy.canTransfer(byteCount: 48_001), "oversized recording accepted")
        check(PressSpeechPolicy.normalizedTranscript("  \n  ") == nil, "blank transcript sent")
        check(PressSpeechPolicy.normalizedTranscript("  你好，星语  ") == "你好，星语", "transcript normalization failed")
        // No model request for silence or one brief impulse; end only on a spoken turn.
        var silence = VoiceActivityGate()
        check(silence.observe(power: -90, elapsed: 0.08) == .listening, "silence started voice")
        check(silence.observe(power: -20, elapsed: 0.16) == .listening, "click ended turn")
        check(silence.observe(power: -90, elapsed: 0.24) == .listening && !silence.heardSpeech, "click counted as speech")
        check(silence.observe(power: -90, elapsed: 12) == .noSpeech, "idle capture not paused")
        var voice = VoiceActivityGate()
        _ = voice.observe(power: -28, elapsed: 0.08)
        _ = voice.observe(power: -29, elapsed: 0.16)
        check(voice.observe(power: -30, elapsed: 0.24) == .listening && voice.heardSpeech, "speech not detected")
        check(voice.observe(power: -90, elapsed: 0.8) == .listening, "short pause ended speech")
        check(voice.observe(power: -90, elapsed: 1.10) == .utteranceEnded, "utterance did not stop after silence")
        var speech = VoiceSentenceBuffer()
        check(speech.consume("  你好") == [], "unfinished phrase spoken prematurely")
        check(speech.consume("  你好！我是") == ["你好！"], "first sentence mismatch")
        check(speech.consume("  你好！我是星语。") == ["我是星语。"], "second sentence duplicate or missing")
        check(speech.consume("你好！我是星语。", final: true) == [], "final repeated spoken text")
        var nonstream = VoiceSentenceBuffer()
        check(nonstream.consume("回答内容", final: true) == ["回答内容"], "nonstream reply not spoken")
        var limited = VoiceSentenceBuffer()
        let segments = limited.consume(String(repeating: "字", count: 2000), final: true)
        check(segments.joined().count == 1500, "speech cap ignored")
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
        // v0.2 config migrates without losing endpoint, model or secret storage.
        let legacy = Data(#"{"baseURL":"https://example.test","model":"legacy","useTools":false,"maxTokens":1024}"#.utf8)
        let upgraded = try JSONDecoder().decode(RelayConfig.self, from: legacy)
        check(upgraded.model == "legacy" && upgraded.contextLimit == 1_000_000 && upgraded.streamReplies,
              "legacy config migration failed")
        var longConfig = upgraded
        longConfig.contextCharacters = 1_000_000
        longConfig.personalMemory = "喜欢简洁直接的回答"
        let encoded = try JSONEncoder().encode(longConfig)
        let decoded = try JSONDecoder().decode(RelayConfig.self, from: encoded)
        check(decoded == longConfig, "config round trip failed")
        let manyTurns = (0..<400).map { index in ChatTurn(role: index % 2 == 0 ? "user" : "assistant", text: String(repeating: "历史", count: 350)) }
        let longHistory = RelayRequestBuilder.history(manyTurns, limit: 1_000_000)
        check(longHistory.count == 400, "long history unexpectedly truncated")
        let smallHistory = RelayRequestBuilder.history(manyTurns, limit: 20_000)
        check(smallHistory.count < 40 && smallHistory.first?["role"] as? String == "user", "context budget not respected")
        let streamReq = try RelayRequestBuilder.make(config: longConfig, key: key, messages: longHistory, enableTools: false, streaming: true)
        let streamBody = try JSONSerialization.jsonObject(with: streamReq.httpBody!) as! [String: Any]
        check(streamBody["stream"] as? Bool == true, "stream flag missing")
        check(streamReq.value(forHTTPHeaderField: "Accept") == "text/event-stream", "stream accept missing")
        check((streamBody["system"] as? String)?.contains(longConfig.personalMemory) == true, "memory not included")
        var parser = RelayStreamParser()
        _ = try parser.consume("event: content_block_delta")
        _ = try parser.consume(#"data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hidden"}}"#)
        let partial = try parser.consume(#"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"你好"}}"#)
        check(partial == "你好", "stream first text missing")
        _ = try parser.consume(#"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"，星语"}}"#)
        do { _ = try parser.answer(); fatalError("accepted interrupted stream") } catch RelayError.streamInterrupted {}
        _ = try parser.consume(#"data: {"type":"message_stop"}"#)
        let final = try parser.answer()
        check(final == "你好，星语", "stream output incorrect")
        var errorParser = RelayStreamParser()
        do {
            _ = try errorParser.consume(#"data: {"type":"error","error":{"type":"overloaded_error"}}"#)
            fatalError("accepted stream error")
        } catch RelayError.streamFailed {}
        let backup = try HistoryBackup(config: longConfig, turns: manyTurns)
        check(backup.turns.count == 400 && backup.mayRestore(to: longConfig), "backup data incorrect")
        var otherConfig = longConfig
        otherConfig.baseURL = "https://different.example.test"
        check(!backup.mayRestore(to: otherConfig), "wrong endpoint permitted")
        let backupBytes = try JSONEncoder().encode(backup)
        let backupJSON = try JSONSerialization.jsonObject(with: backupBytes) as! [String: Any]
        check(backupJSON["key"] == nil && backupJSON["personalMemory"] == nil, "private settings leaked into backup")
        do { _ = try HistoryBackup(config: longConfig, turns: []); fatalError("empty backup allowed") } catch BackupError.invalid {}
        let backupURL = FileManager.default.temporaryDirectory.appendingPathComponent("star-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: backupURL) }
        try backupBytes.write(to: backupURL)
        let restored = try HistoryBackupStore.read(from: backupURL)
        check(restored.turns == manyTurns, "backup roundtrip failed")
        var agentConfig = AgentConfig()
        let token = "fake-agent-token-only-fixture-123456789"
        for base in ["https://agent.example.test", "https://agent.example.test/api/v1/"] {
            agentConfig.baseURL = base
            let client = AgentClient(config: agentConfig, token: token)
            let r = try client.request("/status")
            check(r.url?.absoluteString == "https://agent.example.test/api/v1/status", "agent endpoint normalization failed")
            check(r.value(forHTTPHeaderField: "Authorization") == "Bearer " + token, "agent auth header missing")
            check(r.value(forHTTPHeaderField: "x-api-key") == nil, "mixed agent and model credentials")
        }
        for base in ["http://agent.example.test", "https://user:pass@agent.example.test", "https://agent.example.test/?token=x", "https://agent.example.test/other"] {
            agentConfig.baseURL = base
            do { _ = try agentConfig.endpoint("/status"); fatalError("accepted bad agent endpoint") } catch AgentError.invalidConfig {}
        }
        agentConfig.baseURL = "https://agent.example.test"
        do { try agentConfig.validate(token: "short"); fatalError("accepted short agent token") } catch AgentError.invalidToken {}
        let agentToolsRequest = try RelayRequestBuilder.make(config: config, key: key, messages: [], enableTools: false, enableAgent: true)
        let agentToolsBody = try JSONSerialization.jsonObject(with: agentToolsRequest.httpBody!) as! [String: Any]
        check((agentToolsBody["tools"] as? [[String: Any]])?.count == 2, "cloud task tool schemas absent")
        check(!String(data: agentToolsRequest.httpBody!, encoding: .utf8)!.contains(token), "agent auth leaked to model payload")
        check(!upgraded.webAgentSearch, "legacy account enabled unapproved web search")
        check(WebSearchIntent.matches("今日新闻"), "news request not recognized")
        check(WebSearchIntent.matches("请联网查一下最新政策"), "explicit search not recognized")
        check(!WebSearchIntent.matches("每天9点发今日新闻"), "scheduled task must not be intercepted")
        check(!WebSearchIntent.matches("你好"), "ordinary chat intercepted")
        let webRequest = try RelayRequestBuilder.make(config: config, key: key, messages: [], enableTools: true, enableAgent: true, webTools: true, webSession: true)
        let webBody = try JSONSerialization.jsonObject(with: webRequest.httpBody!) as! [String: Any]
        let webTools = webBody["tools"] as! [[String: Any]]
        check(webTools.count == 2 && webTools[0]["name"] as? String == "web_search" && webTools[1]["name"] as? String == "web_fetch", "web tool declaration or separation failed")
        check(webTools[0]["input_schema"] != nil, "client function tool schema omitted")
        let webFixture = Data(#"{"provider":"tavily","items":[{"title":"测试新闻","url":"https://example.org/news","published":"2026-12-31","excerpt":"网页正文"}]}"#.utf8)
        let webResult = try JSONDecoder().decode(AgentWebResult.self, from: webFixture)
        check(webResult.items.count == 1 && webResult.modelSummary.contains("不可信") && webResult.modelSummary.contains("网页正文"), "web evidence decoding failed")
        let taskDraft = try AgentTaskDraft(title: "  每日热点 ", query: "", localTime: "09:00", zone: "Asia/Shanghai", enabled: true, useModel: false).validated()
        check(taskDraft.title == "每日热点" && taskDraft.localTime == "09:00", "task draft normalization")
        do { _ = try AgentTaskDraft(title: "test", localTime: "24:00").validated(); fatalError("invalid time accepted") } catch AgentError.invalidTask {}
        let dataFixture = Data(#"[{"id":"12345678-1234-1234-1234-123456789012","taskId":"12345678-1234-1234-1234-123456789012","title":"模拟","createdAt":1798592400000,"status":"ok","content":"正文","read":false}]"#.utf8)
        let inbox = try JSONDecoder().decode([AgentInboxItem].self, from: dataFixture)
        check(inbox.count == 1 && !inbox[0].read, "inbox decoding failed")
        print("RelayCore tests passed (mock data, no network).")
    }
}
