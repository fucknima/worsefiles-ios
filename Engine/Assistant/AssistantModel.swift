//
//  AssistantModel.swift
//  WorseFiles
//
//  The on-device agent loop. The model only proposes tool calls; every tool
//  runs in this process against WorseFiles' checked roots.
//

import Foundation
import Combine

@MainActor
final class AssistantModel: ObservableObject {
    @Published var messages: [AssistantMessage] = []
    @Published var draft = ""
    @Published var isRunning = false
    @Published var status = ""
    @Published var errorMessage: String?
    @Published private(set) var modelName = AssistantPrefs.model
    @Published private(set) var hasKey = AssistantKeychain.hasKey()

    private var sessionID: String
    private var runTask: Task<Void, Never>?
    private var activeRunID: UUID?

    init() {
        if let disk = AssistantStore.load() {
            messages = disk.messages.filter { !($0.role == .assistant && $0.content.isEmpty && $0.toolCalls.isEmpty) }
            sessionID = disk.sessionID.isEmpty ? UUID().uuidString : disk.sessionID
        } else {
            messages = []
            sessionID = UUID().uuidString
        }
    }

    func reloadSettings() {
        modelName = AssistantPrefs.model
        hasKey = AssistantKeychain.hasKey()
    }

    func newConversation() {
        stop()
        messages = []
        sessionID = UUID().uuidString
        errorMessage = nil
        save()
    }

    func stop() {
        activeRunID = nil
        runTask?.cancel()
        runTask = nil
        isRunning = false
        status = ""
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isRunning else { return }
        guard AssistantKeychain.hasKey() else {
            errorMessage = "请先在右上角设置里填写 OpenCode Go API Key。"
            return
        }
        guard !AssistantPrefs.model.isEmpty else {
            errorMessage = "请先在设置里选择模型。"
            return
        }

        draft = ""
        errorMessage = nil
        messages.append(AssistantMessage(role: .user, content: text))
        save()

        let runID = UUID()
        activeRunID = runID
        isRunning = true
        status = "思考中…"
        runTask = Task { [weak self] in
            await self?.runLoop(runID: runID)
        }
    }

    // MARK: - Loop

    private func runLoop(runID: UUID) async {
        defer {
            if activeRunID == runID {
                activeRunID = nil
                runTask = nil
                isRunning = false
                status = ""
                save()
            }
        }

        let key = AssistantKeychain.load()
        let model = AssistantPrefs.model
        let baseURL = AssistantPrefs.baseURL
        let maxSteps = AssistantPrefs.maxSteps
        var step = 0

        while !Task.isCancelled, activeRunID == runID {
            if step >= maxSteps {
                errorMessage = "已达到最大工具步数（\(maxSteps)），先停在这里；可以继续提问让我接着查。"
                return
            }

            let placeholderID = UUID()
            messages.append(AssistantMessage(id: placeholderID, role: .assistant))
            let wire = wireMessages()
            let tools = AssistantToolRouter.definitions
            status = step == 0 ? "思考中…" : "分析工具结果…"

            do {
                let turn = try await OpenCodeClient.shared.streamChat(
                    apiKey: key,
                    baseURL: baseURL,
                    model: model,
                    sessionID: sessionID,
                    messages: wire,
                    tools: tools
                ) { [weak self] piece in
                    self?.appendDelta(placeholderID, piece)
                }
                guard activeRunID == runID, !Task.isCancelled else { return }

                if let index = messages.firstIndex(where: { $0.id == placeholderID }) {
                    messages[index].content = turn.content
                    messages[index].toolCalls = turn.toolCalls
                }
                save()

                if turn.toolCalls.isEmpty {
                    if turn.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        errorMessage = "模型没有返回可显示内容。"
                    }
                    return
                }

                for call in turn.toolCalls {
                    if Task.isCancelled || activeRunID != runID { return }
                    status = "调用 \(call.name)…"
                    let result = await AssistantToolRouter.execute(name: call.name, arguments: call.arguments)
                    if Task.isCancelled || activeRunID != runID { return }
                    messages.append(AssistantMessage(role: .tool,
                                                     content: result,
                                                     toolCallID: call.id,
                                                     toolName: call.name))
                    save()
                }
                step += 1
                status = "分析工具结果…"
            } catch is CancellationError {
                return
            } catch {
                if let index = messages.firstIndex(where: { $0.id == placeholderID }),
                   messages[index].content.isEmpty,
                   messages[index].toolCalls.isEmpty {
                    messages.remove(at: index)
                }
                errorMessage = error.localizedDescription
                save()
                return
            }
        }
    }

    private func appendDelta(_ id: UUID, _ piece: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].content += piece
        status = "生成中…"
    }

    // MARK: - Wire format

    private func wireMessages() -> [[String: Any]] {
        var wire: [[String: Any]] = [["role": "system", "content": AssistantPrompt.system()]]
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
            }
        }
        return wire
    }

    private func save() {
        AssistantStore.save(AssistantDisk(sessionID: sessionID,
                                          messages: messages,
                                          updatedAt: Date()))
    }
}
