//
//  OpenCodeClient.swift
//  WorseFiles
//
//  OpenAI-compatible client for OpenCode Go. OpenCode Go rejects a chat
//  request without the x-opencode-session header (HTTP 400), so every request
//  carries the stable id of the conversation that produced it. Parts of this
//  protocol were verified against OpenMinis' OpenCodeChannel implementation.
//

import Foundation

struct AssistantModelInfo: Identifiable, Hashable {
    let id: String
    let ownedBy: String?
    let contextWindow: Int?
    let maxOutput: Int?
    let reasoningEfforts: [String]
    let supportsTools: Bool
}

struct AssistantTurn {
    var content: String = ""
    var reasoning: String = ""
    var toolCalls: [AssistantToolCall] = []
    var finishReason: String?
}

enum AssistantClientError: LocalizedError {
    case missingKey
    case badURL(String)
    case http(Int, String)
    case emptyResponse
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingKey: return "还没有配置 OpenCode Go API Key。"
        case .badURL(let value): return "API 地址无效：\(value)"
        case .http(let code, let text):
            return text.isEmpty ? "模型服务返回 HTTP \(code)" : "模型服务返回 HTTP \(code)：\(text)"
        case .emptyResponse: return "模型没有返回内容。"
        case .cancelled: return "已停止。"
        }
    }
}

@MainActor
final class OpenCodeClient {
    static let shared = OpenCodeClient()

    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.ephemeral
        // Reasoning models can think for a while before the first SSE byte;
        // background network can be slow to wake. Keep one turn alive longer
        // instead of failing a backgrounded assistant after two minutes.
        config.timeoutIntervalForRequest = 600
        config.timeoutIntervalForResource = 3600
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        session = URLSession(configuration: config)
    }

    // MARK: - URL / headers

    private func normalizedBase(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") && value.count > 1 { value.removeLast() }
        return value
    }

    private func chatURL(_ base: String) -> URL? {
        let value = normalizedBase(base)
        if value.hasSuffix("/chat/completions") { return URL(string: value) }
        return URL(string: value + "/chat/completions")
    }

    private func modelsURL(_ base: String) -> URL? {
        var value = normalizedBase(base)
        if value.hasSuffix("/chat/completions") {
            value.removeLast("/chat/completions".count)
        }
        return URL(string: value + "/models")
    }

    private func headers(apiKey: String, sessionID: String?, stream: Bool) -> [String: String] {
        var result = [
            "Authorization": "Bearer \(apiKey)",
            "Content-Type": "application/json",
            "Accept": stream ? "text/event-stream" : "application/json",
        ]
        if let sessionID, !sessionID.isEmpty {
            result["x-opencode-session"] = sessionID
        }
        return result
    }

    // MARK: - Models

    func fetchModels(apiKey: String, baseURL: String) async throws -> [AssistantModelInfo] {
        guard !apiKey.isEmpty else { throw AssistantClientError.missingKey }
        guard let url = modelsURL(baseURL) else { throw AssistantClientError.badURL(baseURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (key, value) in headers(apiKey: apiKey, sessionID: UUID().uuidString, stream: false) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AssistantClientError.emptyResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw AssistantClientError.http(http.statusCode, Self.errorText(data))
        }
        let json = try JSONSerialization.jsonObject(with: data)
        let rows: [[String: Any]]
        if let object = json as? [String: Any], let list = object["data"] as? [[String: Any]] {
            rows = list
        } else if let list = json as? [[String: Any]] {
            rows = list
        } else {
            rows = []
        }
        var seen = Set<String>()
        var models: [AssistantModelInfo] = []
        for row in rows {
            guard let identifier = row["id"] as? String, !identifier.isEmpty else { continue }
            guard seen.insert(identifier).inserted else { continue }
            let limit = row["limit"] as? [String: Any]
            let context = (limit?["context"] as? NSNumber)?.intValue
            let output = (limit?["output"] as? NSNumber)?.intValue
            let capabilities = row["capabilities"] as? [String: Any]
            let tools = capabilities?["tools"] as? [String: Any]
            let supportsTools = (tools?["supported"] as? Bool) ?? true
            let reasoning = capabilities?["reasoning"] as? [String: Any]
            let efforts = (reasoning?["effort"] as? [String]) ?? []
            models.append(AssistantModelInfo(id: identifier,
                                             ownedBy: row["owned_by"] as? String,
                                             contextWindow: context,
                                             maxOutput: output,
                                             reasoningEfforts: efforts,
                                             supportsTools: supportsTools))
        }
        return models.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
    }

    // MARK: - Chat

    func streamChat(apiKey: String,
                    baseURL: String,
                    model: String,
                    sessionID: String,
                    messages: [[String: Any]],
                    tools: [[String: Any]],
                    reasoningEffort: String? = nil,
                    onDelta: @escaping (String) -> Void) async throws -> AssistantTurn {
        guard !apiKey.isEmpty else { throw AssistantClientError.missingKey }
        guard let url = chatURL(baseURL) else { throw AssistantClientError.badURL(baseURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (key, value) in headers(apiKey: apiKey, sessionID: sessionID, stream: true) {
            request.setValue(value, forHTTPHeaderField: key)
        }

        var body: [String: Any] = [
            "model": model,
            "messages": messages,
            "stream": true,
        ]
        if !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = "auto"
        }
        if let reasoningEffort, !reasoningEffort.isEmpty, reasoningEffort != "auto", reasoningEffort != "off" {
            body["reasoning_effort"] = reasoningEffort
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw AssistantClientError.emptyResponse }
        guard (200..<300).contains(http.statusCode) else {
            let data = try await Self.collect(bytes)
            throw AssistantClientError.http(http.statusCode, Self.errorText(data))
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if !contentType.contains("text/event-stream") {
            let data = try await Self.collect(bytes)
            let turn = try Self.parseNonStreaming(data)
            if !turn.content.isEmpty { onDelta(turn.content) }
            return turn
        }

        return try await Self.parseEventStream(bytes, onDelta: onDelta)
    }

    private static func collect(_ bytes: URLSession.AsyncBytes) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            if Task.isCancelled { throw CancellationError() }
            data.append(byte)
        }
        return data
    }

    private static func parseEventStream(_ bytes: URLSession.AsyncBytes,
                                         onDelta: @escaping (String) -> Void) async throws -> AssistantTurn {
        var content = ""
        var reasoning = ""
        var finishReason: String?
        var parts: [Int: (id: String, name: String, arguments: String)] = [:]
        var order: [Int] = []

        for try await rawLine in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                continue
            }
            if object["error"] != nil {
                throw AssistantClientError.http(200, Self.errorText(data))
            }
            guard let choices = object["choices"] as? [[String: Any]],
                  let first = choices.first else { continue }

            if let finish = first["finish_reason"] as? String, !finish.isEmpty {
                finishReason = finish
            }
            let delta = (first["delta"] as? [String: Any]) ?? (first["message"] as? [String: Any])
            guard let delta else { continue }

            if let piece = delta["content"] as? String, !piece.isEmpty {
                content += piece
                onDelta(piece)
            }
            if let piece = delta["reasoning_content"] as? String, !piece.isEmpty {
                reasoning += piece
            } else if let piece = delta["reasoning"] as? String, !piece.isEmpty {
                reasoning += piece
            }
            if let calls = delta["tool_calls"] as? [[String: Any]] {
                for call in calls {
                    let index = call["index"] as? Int ?? 0
                    var part = parts[index] ?? (id: "", name: "", arguments: "")
                    if let id = call["id"] as? String, !id.isEmpty { part.id = id }
                    if let function = call["function"] as? [String: Any] {
                        if let name = function["name"] as? String, !name.isEmpty {
                            part.name = name
                        }
                        if let arguments = function["arguments"] as? String {
                            part.arguments += arguments
                        }
                    }
                    parts[index] = part
                    if !order.contains(index) { order.append(index) }
                }
            }
        }

        var calls: [AssistantToolCall] = []
        for index in order {
            guard let part = parts[index], !part.name.isEmpty else { continue }
            let id = part.id.isEmpty ? "call_\(UUID().uuidString.prefix(8))_\(index)" : part.id
            calls.append(AssistantToolCall(id: id, name: part.name, arguments: part.arguments))
        }

        if content.isEmpty && reasoning.isEmpty && calls.isEmpty && finishReason == nil {
            throw AssistantClientError.emptyResponse
        }
        return AssistantTurn(content: content, reasoning: reasoning,
                             toolCalls: calls, finishReason: finishReason)
    }

    private static func parseNonStreaming(_ data: Data) throws -> AssistantTurn {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AssistantClientError.emptyResponse
        }
        if let error = object["error"] {
            let message = (error as? [String: Any])?["message"] as? String ?? errorText(data)
            throw AssistantClientError.http(200, message)
        }
        guard let choices = object["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AssistantClientError.emptyResponse
        }
        let content = message["content"] as? String ?? ""
        let reasoning = message["reasoning_content"] as? String ?? message["reasoning"] as? String ?? ""
        var calls: [AssistantToolCall] = []
        if let rows = message["tool_calls"] as? [[String: Any]] {
            for (index, row) in rows.enumerated() {
                guard let function = row["function"] as? [String: Any],
                      let name = function["name"] as? String, !name.isEmpty else { continue }
                let id = row["id"] as? String ?? "call_\(UUID().uuidString.prefix(8))_\(index)"
                let arguments = function["arguments"] as? String ?? ""
                calls.append(AssistantToolCall(id: id, name: name, arguments: arguments))
            }
        }
        return AssistantTurn(content: content, reasoning: reasoning,
                             toolCalls: calls, finishReason: first["finish_reason"] as? String)
    }

    private static func errorText(_ data: Data) -> String {
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let error = object["error"] as? [String: Any] {
                if let message = error["message"] as? String { return message }
            }
            if let message = object["message"] as? String { return message }
        }
        return String(data: Data(data.prefix(600)), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
