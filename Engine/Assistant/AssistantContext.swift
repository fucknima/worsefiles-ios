//
//  AssistantContext.swift
//  WorseFiles
//
//  Token estimation and wire conversion for the assistant. The estimate is
//  deliberately conservative: CJK counts near one token per character, ASCII
//  around four characters per token. It is only used to decide when to compact;
//  the model's real context limit comes from OpenCode Go's /models metadata.
//

import Foundation

enum AssistantContext {
    static func estimateTokens(_ text: String) -> Int {
        var units = 0.0
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (value >= 0x4E00 && value <= 0x9FFF)
                || (value >= 0x3400 && value <= 0x4DBF)
                || (value >= 0x3040 && value <= 0x30FF)
                || (value >= 0xAC00 && value <= 0xD7AF) {
                units += 1.0
            } else if value < 0x80 {
                units += 0.25
            } else {
                units += 0.75
            }
        }
        return max(1, Int(units.rounded(.up)))
    }

    static func wireMessages(_ messages: [AssistantMessage], system: String? = nil) -> [[String: Any]] {
        var wire: [[String: Any]] = []
        if let system {
            wire.append(["role": "system", "content": system])
        }
        for message in messages {
            switch message.role {
            case .user:
                wire.append(["role": "user", "content": message.content])
            case .assistant:
                if message.toolCalls.isEmpty {
                    wire.append(["role": "assistant", "content": message.content])
                } else {
                    let calls: [[String: Any]] = message.toolCalls.map { call in
                        [
                            "id": call.id,
                            "type": "function",
                            "function": [
                                "name": call.name,
                                "arguments": call.arguments.isEmpty ? "{}" : call.arguments,
                            ],
                        ]
                    }
                    wire.append([
                        "role": "assistant",
                        "content": message.content.isEmpty ? NSNull() : message.content,
                        "tool_calls": calls,
                    ])
                }
            case .tool:
                var item: [String: Any] = [
                    "role": "tool",
                    "tool_call_id": message.toolCallID ?? "",
                    "content": message.content,
                ]
                if let name = message.toolName { item["name"] = name }
                wire.append(item)
            case .summary:
                wire.append([
                    "role": "assistant",
                    "content": "【此前对话的压缩摘要】\n\(message.content)",
                ])
            }
        }
        return wire
    }

    static func estimate(messages: [AssistantMessage], tools: [[String: Any]]) -> Int {
        var total = estimateTokens(AssistantPrompt.system())
        for message in messages {
            total += 8
            total += estimateTokens(message.content)
            for call in message.toolCalls {
                total += 12 + estimateTokens(call.name) + estimateTokens(call.arguments)
            }
            if let name = message.toolName { total += estimateTokens(name) }
        }
        if JSONSerialization.isValidJSONObject(tools),
           let data = try? JSONSerialization.data(withJSONObject: tools),
           let text = String(data: data, encoding: .utf8) {
            total += estimateTokens(text)
        }
        return total
    }

    static func messageTokens(_ message: AssistantMessage) -> Int {
        var total = 8 + estimateTokens(message.content)
        for call in message.toolCalls {
            total += 12 + estimateTokens(call.name) + estimateTokens(call.arguments)
        }
        if let name = message.toolName { total += estimateTokens(name) }
        return total
    }

    static func summaryTranscript(_ messages: [AssistantMessage], maxChars: Int) -> String {
        var lines: [String] = []
        var used = 0
        for message in messages {
            let role: String
            switch message.role {
            case .user: role = "用户"
            case .assistant: role = "助手"
            case .tool: role = "工具 \(message.toolName ?? "")"
            case .summary: role = "旧摘要"
            }
            var body = message.content
            if !message.toolCalls.isEmpty {
                let calls = message.toolCalls.map { "\($0.name)(\($0.arguments))" }.joined(separator: "; ")
                body = body.isEmpty ? "调用工具：\(calls)" : "\(body)\n调用工具：\(calls)"
            }
            if body.count > 1400 { body = String(body.prefix(1400)) + "…" }
            let line = "[\(role)] \(body)"
            if used + line.count > maxChars {
                lines.append("…（更早的 \(messages.count) 条消息已省略）")
                break
            }
            lines.append(line)
            used += line.count + 1
        }
        return lines.joined(separator: "\n")
    }

    static func isContextLengthError(_ text: String) -> Bool {
        let lower = text.lowercased()
        let needles = [
            "context_length_exceeded", "context length", "context window",
            "maximum context", "too many tokens", "request too large",
            "prompt is too long", "tokens exceed", "exceeds the maximum",
            "maximum number of tokens", "input is too long",
        ]
        return needles.contains { lower.contains($0) }
    }
}
