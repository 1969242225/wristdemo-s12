import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct RelayConfig: Codable, Equatable {
    var baseURL = ""
    var model = "deepseek-v4.1-flash-1017"
    var useTools = false
    var maxTokens = 1024

    func endpoint() throws -> URL {
        guard var parts = URLComponents(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw RelayError.invalidURL
        }
        let path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.hasSuffix("v1/messages") {
            parts.path = "/" + path
        } else if path.hasSuffix("v1") {
            parts.path = "/" + path + "/messages"
        } else {
            parts.path = (path.isEmpty ? "" : "/" + path) + "/v1/messages"
        }
        guard let url = parts.url else { throw RelayError.invalidURL }
        return url
    }

    func validate(key: String) throws {
        _ = try endpoint()
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RelayError.invalidModel }
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !key.contains("\n"), !key.contains("\r") else { throw RelayError.missingKey }
    }
}

enum RelayError: LocalizedError {
    case invalidURL, invalidModel, missingKey, badResponse, emptyReply, http(Int), secretStorage, missingConnection
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "请输入有效 HTTPS Base URL，不能包含用户名、密码或查询参数。"
        case .invalidModel: return "请输入模型 ID。"
        case .missingKey: return "请在 iPhone 或手表设置 API Key。"
        case .badResponse: return "中转站响应格式不是 Anthropic Messages。"
        case .emptyReply: return "模型未返回可显示的文字，请提高输出上限或更换模型。"
        case .http(let code):
            switch code {
            case 400: return "请求错误 (400)：检查模型 ID、API 格式；尝试关闭实验工具。"
            case 401, 403: return "API 认证失败 (\(code))：检查 Key、模型权限或中转站账户。"
            case 429: return "额度或请求频率受限 (429)。请查看中转站余额后重试。"
            case 500...599: return "中转站服务异常 (\(code))，稍后手动重试。"
            default: return "HTTP \(code)：检查地址及中转站状态。"
            }
        case .secretStorage: return "无法保存到系统钥匙串，请重新打开应用后再试。"
        case .missingConnection: return "请先打开手表上的腕上AI，再从 iPhone 发送设置。"
        }
    }
}

struct ChatTurn: Codable, Identifiable, Equatable {
    var id = UUID()
    var role: String
    var text: String
}

struct ReminderProposal: Identifiable, Equatable {
    var id = UUID()
    var title: String
    var minutes: Int

    init?(title: String, minutes: Int) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, (1...10080).contains(minutes) else { return nil }
        self.title = String(trimmed.prefix(100))
        self.minutes = minutes
    }
}

struct RelayReply {
    var text: String
    var reminder: ReminderProposal?
}

struct RelayRequestBuilder {
    static let system = "你是一个运行在 Apple Watch 上的中文微型助手。回答直接简洁，适合小屏阅读，通常不超过200字。不能声称联网搜索、读取手机数据或执行没有提供的工具。普通对话不调用工具。用户明确要求设置提醒时可以提出提醒建议，但必须由用户确认后才会实际安排。"

    static func history(_ turns: [ChatTurn]) -> [[String: Any]] {
        var remaining = 20000
        var messages: [[String: Any]] = []
        for turn in turns.suffix(24).reversed() {
            let text = String(turn.text.prefix(4000))
            guard !text.isEmpty, ["user", "assistant"].contains(turn.role), text.count <= remaining else { break }
            remaining -= text.count
            messages.insert(["role": turn.role, "content": text], at: 0)
        }
        while messages.first?["role"] as? String == "assistant" { messages.removeFirst() }
        return messages
    }

    static let tools: [[String: Any]] = [
        ["name": "get_local_time", "description": "获取手表当前本地日期和时间。", "input_schema": ["type": "object", "properties": [:] as [String: Any]]],
        ["name": "propose_reminder", "description": "仅当用户明确要求设置提醒时提出本地提醒建议；实际安排须用户确认。", "input_schema": ["type": "object", "properties": ["title": ["type": "string"], "minutes": ["type": "integer", "minimum": 1, "maximum": 10080]], "required": ["title", "minutes"]]]
    ]

    static func make(config: RelayConfig, key: String, messages: [[String: Any]], enableTools: Bool) throws -> URLRequest {
        try config.validate(key: key)
        var request = URLRequest(url: try config.endpoint())
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        var body: [String: Any] = ["model": config.model, "max_tokens": min(max(config.maxTokens, 256), 4096), "system": system, "messages": messages, "stream": false]
        if enableTools { body["tools"] = tools }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
    
    static func parse(_ data: Data) throws -> [[String: Any]] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]] else { throw RelayError.badResponse }
        return content
    }

    static func text(_ content: [[String: Any]]) -> String {
        content.compactMap { part in
            (part["type"] as? String == "text") ? part["text"] as? String : nil
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never follow an HTTP redirect carrying a credential.
        completionHandler(nil)
    }
}

struct RelayClient {
    private func call(_ request: URLRequest) async throws -> [[String: Any]] {
        let delegate = NoRedirects()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RelayError.badResponse }
        guard (200..<300).contains(http.statusCode) else { throw RelayError.http(http.statusCode) }
        return try RelayRequestBuilder.parse(data)
    }

    func respond(config: RelayConfig, key: String, turns: [ChatTurn]) async throws -> RelayReply {
        var messages = RelayRequestBuilder.history(turns)
        let initial = try await call(RelayRequestBuilder.make(config: config, key: key, messages: messages, enableTools: config.useTools))
        let answer = RelayRequestBuilder.text(initial)
        let invocations = initial.filter { $0["type"] as? String == "tool_use" }
        if config.useTools, !invocations.isEmpty {
            var results: [[String: Any]] = []
            var proposal: ReminderProposal?
            for invocation in invocations {
                guard let id = invocation["id"] as? String, let name = invocation["name"] as? String else { continue }
                let input = invocation["input"] as? [String: Any] ?? [:]
                var result = "该工具不可用。"
                if name == "get_local_time" {
                    result = Date().formatted(date: .abbreviated, time: .standard)
                } else if name == "propose_reminder", proposal == nil,
                          let title = input["title"] as? String, let minutes = input["minutes"] as? Int,
                          let parsed = ReminderProposal(title: title, minutes: minutes) {
                    proposal = parsed
                    result = "已提出提醒建议，尚未安排，等待手表用户确认。"
                }
                results.append(["type": "tool_result", "tool_use_id": id, "content": result])
            }
            if let proposal {
                // Do not schedule or send data elsewhere automatically; let the person approve.
                return RelayReply(text: "建议提醒：\(proposal.title)（\(proposal.minutes) 分钟后）。等待你的确认。", reminder: proposal)
            }
            if !results.isEmpty {
                messages.append(["role": "assistant", "content": initial])
                messages.append(["role": "user", "content": results])
                let followup = try await call(RelayRequestBuilder.make(config: config, key: key, messages: messages, enableTools: false))
                let text = RelayRequestBuilder.text(followup)
                guard !text.isEmpty else { throw RelayError.emptyReply }
                return RelayReply(text: text)
            }
        }
        guard !answer.isEmpty else { throw RelayError.emptyReply }
        return RelayReply(text: answer)
    }
}
