//
//  AssistantModel.swift
//  WorseFiles
//
//  The on-device agent loop. The model only proposes tool calls; every tool
//  runs in this process against WorseFiles' checked roots. There is no step
//  budget: the loop runs until the model finishes, and compacts the history
//  when the request approaches the selected model's context window.
//

import Foundation
import Combine

@MainActor
final class AssistantModel: ObservableObject {
    @Published var messages: [AssistantMessage] = []
    @Published var draft = ""
    @Published var isRunning = false
    @Published var status = "" {
        didSet {
            guard isRunning, oldValue != status else { return }
            JobCenter.shared.update(phase: status, completed: 0, total: 0)
        }
    }
    @Published var errorMessage: String?
    @Published private(set) var modelName = AssistantPrefs.model
    @Published private(set) var hasKey = AssistantKeychain.hasKey()
    @Published private(set) var contextUsed = 0
    @Published private(set) var contextWindow = AssistantPrefs.contextWindow

    private var sessionID: String
    private var runTask: Task<Void, Never>?
    private var runToken: CancelToken?
    private var activeRunID: UUID?
    private var ownsBackgroundJob = false
    private var deltaCounter = 0

    init() {
        if let disk = AssistantStore.load() {
            messages = disk.messages.filter { !($0.role == .assistant && $0.content.isEmpty && $0.toolCalls.isEmpty) }
            sessionID = disk.sessionID.isEmpty ? UUID().uuidString : disk.sessionID
        } else {
            messages = []
            sessionID = UUID().uuidString
        }
        updateContextUsage()
    }

    func reloadSettings() {
        modelName = AssistantPrefs.model
        hasKey = AssistantKeychain.hasKey()
        updateContextUsage()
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
        runToken?.cancel()
        AssistantApprovalCenter.shared.cancelIfPending()
        runToken = nil
        runTask?.cancel()
        runTask = nil
        isRunning = false
        status = ""
        if ownsBackgroundJob {
            ownsBackgroundJob = false
            JobCenter.shared.finish(success: false)
        }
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
        let token = CancelToken()
        activeRunID = runID
        runToken = token
        isRunning = true
        status = "思考中…"
        ownsBackgroundJob = JobCenter.shared.begin(title: "智能助手",
                                                   subtitle: "思考中…",
                                                   token: token)
        runTask = Task { [weak self] in
            await self?.runLoop(runID: runID, token: token)
        }
    }

    // MARK: - Loop

    private func runLoop(runID: UUID, token: CancelToken) async {
        defer {
            if activeRunID == runID {
                activeRunID = nil
                runToken = nil
                runTask = nil
                isRunning = false
                status = ""
                save()
                updateContextUsage()
                if ownsBackgroundJob {
                    ownsBackgroundJob = false
                    JobCenter.shared.finish(success: !token.isCancelled)
                }
            }
        }

        let key = AssistantKeychain.load()
        let model = AssistantPrefs.model
        let baseURL = AssistantPrefs.baseURL
        let tools = AssistantToolRouter.definitions
        let effort = AssistantPrefs.effort

        await prepareIndexIfNeeded()
        if Task.isCancelled || activeRunID != runID { return }

        // Fetch model metadata once per selected model if the settings screen
        // has not already done it, so context-window adaptation is automatic.
        if AssistantPrefs.modelInfoID != model || AssistantPrefs.modelInfoID.isEmpty {
            if let models = try? await OpenCodeClient.shared.fetchModels(apiKey: key, baseURL: baseURL) {
                AssistantPrefs.ensureModelInfo(from: models)
            }
        }
        let effectiveWindow = AssistantPrefs.contextWindow
        updateContextUsage()

        var firstRequest = true
        var lastToolSignature = ""
        var repeatedToolCount = 0
        var contextRetryUsed = false

        while !Task.isCancelled, activeRunID == runID, !token.isCancelled {
            let didCompact = await compactIfNeeded(key: key,
                                                   model: model,
                                                   baseURL: baseURL,
                                                   window: effectiveWindow,
                                                   tools: tools)
            if didCompact {
                status = "分析压缩后的上下文…"
            }
            if Task.isCancelled || activeRunID != runID || token.isCancelled { return }

            let placeholderID = UUID()
            messages.append(AssistantMessage(id: placeholderID, role: .assistant))
            let wire = AssistantContext.wireMessages(messages, system: AssistantPrompt.system())
            status = firstRequest ? "思考中…" : "分析工具结果…"

            do {
                let turn = try await OpenCodeClient.shared.streamChat(
                    apiKey: key,
                    baseURL: baseURL,
                    model: model,
                    sessionID: sessionID,
                    messages: wire,
                    tools: tools,
                    reasoningEffort: effort
                ) { [weak self] piece in
                    self?.appendDelta(placeholderID, piece)
                }
                guard activeRunID == runID, !Task.isCancelled, !token.isCancelled else { return }
                firstRequest = false
                contextRetryUsed = false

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
                    if Task.isCancelled || activeRunID != runID || token.isCancelled { return }
                    let signature = call.name + "\u{1F}" + call.arguments
                    if signature == lastToolSignature {
                        repeatedToolCount += 1
                    } else {
                        lastToolSignature = signature
                        repeatedToolCount = 1
                    }
                    if repeatedToolCount > 4 {
                        errorMessage = "检测到重复工具调用，已停止以避免死循环。"
                        return
                    }

                    status = "调用 \(call.name)…"
                    let result = await AssistantToolRouter.execute(name: call.name, arguments: call.arguments)
                    if Task.isCancelled || activeRunID != runID || token.isCancelled { return }
                    messages.append(AssistantMessage(role: .tool,
                                                     content: result,
                                                     toolCallID: call.id,
                                                     toolName: call.name))
                    save()
                }
                status = "分析工具结果…"
            } catch is CancellationError {
                return
            } catch {
                if token.isCancelled || Task.isCancelled { return }
                if AssistantContext.isContextLengthError(error.localizedDescription), !contextRetryUsed {
                    contextRetryUsed = true
                    if let index = messages.firstIndex(where: { $0.id == placeholderID }),
                       messages[index].content.isEmpty,
                       messages[index].toolCalls.isEmpty {
                        messages.remove(at: index)
                    }
                    let compacted = await compactIfNeeded(key: key,
                                                          model: model,
                                                          baseURL: baseURL,
                                                          window: effectiveWindow,
                                                          tools: tools,
                                                          force: true)
                    if compacted { continue }
                }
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

    // MARK: - Index preparation

    /// First send in a fresh install should not require the user to open
    /// "应用数据" first. Run the shared index scan here, then give the
    /// LaunchServices catalog a moment to publish names/bundle paths.
    private func prepareIndexIfNeeded() async {
        let needsFull = !Catalog.shared.hasSharedScan
            || Catalog.shared.scanVersion != ContainerIndex.indexVersion
        status = needsFull ? "首次扫描容器…" : "同步容器索引…"
        _ = await ContainerIndex.shared.reconcileIfNeeded(minInterval: 0)
        _ = try? await ContainerIndex.shared.ensureScanned(full: false)
        let daemons = Catalog.shared.scanRecord(for: Roots.internalDaemon.path)?.paths ?? []
        AppNames.shared.ensureLoaded(daemonContainers: daemons)
        if !AppNames.shared.loaded || !AppCatalog.shared.hasMaps {
            for _ in 0..<30 {
                if AppNames.shared.loaded && AppCatalog.shared.hasMaps { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    // MARK: - Context compaction

    /// Returns true when older messages were replaced by a summary.
    @discardableResult
    private func compactIfNeeded(key: String,
                                 model: String,
                                 baseURL: String,
                                 window: Int,
                                 tools: [[String: Any]],
                                 force: Bool = false) async -> Bool {
        let threshold = max(4_000, Int(Double(window) * 0.78))
        let current = AssistantContext.estimate(messages: messages, tools: tools)
        guard force || current >= threshold else { return false }
        guard messages.count > 2 else { return false }

        let recentBudget = max(2_000, Int(Double(window) * 0.28))
        var cut = messages.count
        var recentTokens = 0
        for index in stride(from: messages.count - 1, through: 0, by: -1) {
            let tokens = AssistantContext.messageTokens(messages[index])
            if recentTokens + tokens > recentBudget && cut < messages.count { break }
            recentTokens += tokens
            cut = index
        }
        // Never start the kept tail with a tool result: its assistant
        // tool_calls message must stay with it, or the next request is invalid.
        while cut > 0 && messages[cut].role == .tool {
            cut -= 1
        }
        if cut == 0 && messages.count > 4 {
            cut = max(1, messages.count / 2)
            while cut < messages.count && messages[cut].role == .tool { cut += 1 }
        }
        guard cut > 0, cut < messages.count else { return false }

        let old = Array(messages[..<cut])
        let recent = Array(messages[cut...])
        guard !old.isEmpty else { return false }

        status = "压缩上下文…"
        let transcriptLimit = max(4_000, min(50_000, window / 8))
        let transcript = AssistantContext.summaryTranscript(old, maxChars: transcriptLimit)
        let summary = await summarize(old: old,
                                      transcript: transcript,
                                      key: key,
                                      model: model,
                                      baseURL: baseURL)
        let summaryMessage = AssistantMessage(role: .summary,
                                              content: summary.isEmpty ? "较早的 \(old.count) 条消息已省略。" : summary)
        messages = [summaryMessage] + recent
        save()
        return true
    }

    private func summarize(old: [AssistantMessage],
                           transcript: String,
                           key: String,
                           model: String,
                           baseURL: String) async -> String {
        guard !transcript.isEmpty else { return "" }
        let prompt: [[String: Any]] = [
            ["role": "system", "content": """
            你负责压缩较早的对话，供后续继续执行任务使用。输出简洁的中文摘要，尽量保留：
            用户目标与约束、已确认的事实和结论、关键 App 名称/bundle id/文件路径、工具结果中的关键数据、尚未完成的事项。
            不要编造未出现的信息；不要调用工具；不超过约 1200 字。
            """],
            ["role": "user", "content": "以下是较早的对话记录：\n\(transcript)"],
        ]
        do {
            let turn = try await OpenCodeClient.shared.streamChat(
                apiKey: key,
                baseURL: baseURL,
                model: model,
                sessionID: sessionID,
                messages: prompt,
                tools: [],
                reasoningEffort: nil
            ) { _ in }
            let text = turn.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return String(text.prefix(6_000)) }
        } catch {
            // Fall back to a deterministic compact note below.
        }
        let fallback = AssistantContext.summaryTranscript(old, maxChars: 2_000)
        return "（模型摘要不可用，以下为较早内容的摘录）\n\(fallback)"
    }

    private func appendDelta(_ id: UUID, _ piece: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].content += piece
        status = "生成中…"
        deltaCounter += 1
        if deltaCounter % 64 == 0 { updateContextUsage() }
    }

    private func save() {
        AssistantStore.save(AssistantDisk(sessionID: sessionID,
                                          messages: messages,
                                          updatedAt: Date()))
        updateContextUsage()
    }

    private func updateContextUsage() {
        contextWindow = AssistantPrefs.contextWindow
        contextUsed = AssistantContext.estimate(messages: messages,
                                                tools: AssistantToolRouter.definitions)
    }
}
