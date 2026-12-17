//
//  AssistantView.swift
//  WorseFiles
//

import SwiftUI
import UIKit

struct AssistantView: View {
    @StateObject private var model = AssistantModel()
    @ObservedObject private var approvals = AssistantApprovalCenter.shared
    @State private var showSettings = false
    @State private var confirmNew = false
    @FocusState private var composing: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if model.messages.isEmpty {
                        welcome
                    }
                    ForEach(model.messages) { message in
                        AssistantMessageRow(message: message)
                    }
                    if model.isRunning {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(model.status.isEmpty ? "处理中…" : model.status)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    if let error = model.errorMessage, !error.isEmpty {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if model.pausedAfterBackground && !model.isRunning {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "pause.circle.fill")
                                .foregroundStyle(.orange)
                                .font(.title3)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("后台运行已暂停")
                                    .font(.subheadline.weight(.semibold))
                                Text("系统回收了后台任务；对话和已完成的步骤已保存。点“继续”从断点接着执行。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button("继续") {
                                model.resumeFromBackgroundPause()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color.orange.opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    Color.clear.frame(height: 1).id("assistant-bottom")
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                composer
            }
            .onChange(of: model.messages.last?.content) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: model.messages.count) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: model.isRunning) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: model.pausedAfterBackground) { _, _ in
                scrollToBottom(proxy)
            }
        }
        .navigationTitle("智能助手")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("助手设置")

                Menu {
                    Button(role: .destructive) {
                        confirmNew = true
                    } label: {
                        Label("新对话", systemImage: "square.and.pencil")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多")
            }
        }
        .sheet(isPresented: $showSettings) {
            AssistantSettingsView()
        }
        .sheet(item: $approvals.pending) { request in
            AssistantApprovalSheet(request: request)
        }
        .confirmationDialog("开始新对话？", isPresented: $confirmNew, titleVisibility: .visible) {
            Button("清空当前对话", role: .destructive) {
                model.newConversation()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前对话和工具结果会从本机删除。")
        }
        .task {
            model.reloadSettings()
        }
        .onChange(of: showSettings) { _, shown in
            if !shown {
                model.reloadSettings()
            }
        }
    }

    // MARK: - Welcome

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundStyle(.purple)
                    .frame(width: 36, height: 36)
                    .background(Color.purple.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("本机文件助手")
                        .font(.headline)
                    Text(model.modelName.isEmpty ? "先配置 OpenCode Go 和模型" : model.modelName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Text("可以查看和修改其他 App 的容器：找 App、列目录、读写文件、复制/移动/删除、备份/恢复、预览并清理缓存。所有敏感操作都会先弹出原生确认，只有你点允许才会执行。")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if !model.hasKey {
                Button {
                    showSettings = true
                } label: {
                    Label("配置 OpenCode Go", systemImage: "key.fill")
                }
                .buttonStyle(.borderedProminent)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button {
                            model.draft = suggestion
                            composing = true
                        } label: {
                            Text(suggestion)
                                .font(.footnote)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var suggestions: [String] {
        [
            "哪个 App 的容器占空间最大？",
            "列出系统 App，并说明哪些是顶层 App。",
            "找一个你认识的 App，列出它 Documents 里最大的文件。",
            "解释一个 App 里的 Info.plist，挑最重要的字段告诉我。",
        ]
    }

    // MARK: - Composer

    private var composer: some View {
        VStack(spacing: 6) {
            contextBar
            HStack(alignment: .bottom, spacing: 8) {
                TextField("问点什么…", text: $model.draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .focused($composing)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .disabled(model.isRunning)

                if model.isRunning {
                    Button {
                        model.stop()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(.red)
                    }
                    .accessibilityLabel("停止")
                } else {
                    Button {
                        model.send()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondary.opacity(0.4) : Color.accentColor)
                    }
                    .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送")
                }
            }
            HStack {
                Text("文件内容会发送给 OpenCode 模型")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("写入需确认")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(.bar)
    }

    private var contextBar: some View {
        let window = max(1, model.contextWindow)
        let fraction = min(1, max(0, Double(model.contextUsed) / Double(window)))
        let percent = Int((Double(model.contextUsed) / Double(window) * 100).rounded())
        return HStack(spacing: 6) {
            Image(systemName: "rectangle.stack")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("上下文 \(model.contextUsed.formatted()) / \(model.contextWindow.formatted())")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            ProgressView(value: fraction)
                .frame(width: 58)
                .tint(fraction >= 0.78 ? .orange : .accentColor)
            Text("\(percent)%")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(fraction >= 0.78 ? .orange : .secondary)
        }
        .padding(.horizontal, 4)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.12)) {
                proxy.scrollTo("assistant-bottom", anchor: .bottom)
            }
        }
    }
}

// MARK: - Rows

private struct AssistantMessageRow: View {
    let message: AssistantMessage

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 36)
                Text(message.content)
                    .font(.body)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if !message.content.isEmpty {
                    Text(message.content)
                        .font(.body)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                ForEach(message.toolCalls) { call in
                    ToolCallCard(call: call)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .tool:
            ToolResultCard(message: message)
        case .summary:
            VStack(alignment: .leading, spacing: 6) {
                Label("上下文已压缩", systemImage: "arrow.triangle.merge")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(message.content)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

private struct ToolCallCard: View {
    let call: AssistantToolCall

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.caption)
                .foregroundStyle(.purple)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text("调用工具 · \(call.name)")
                    .font(.caption.weight(.semibold))
                Text(prettyArguments(call.arguments))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func prettyArguments(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object,
                                                        options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: pretty, encoding: .utf8) else {
            return trimmed.isEmpty ? "{}" : trimmed
        }
        return text
    }
}

private struct ToolResultCard: View {
    let message: AssistantMessage

    var body: some View {
        DisclosureGroup {
            ScrollView {
                Text(prettyContent)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 260)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.teal)
                Text("工具结果 · \(message.toolName ?? "tool")")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(message.content.count) 字")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(10)
        .background(Color.teal.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var prettyContent: String {
        let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = 16_000
        if trimmed.count <= limit { return trimmed }
        return String(trimmed.prefix(limit)) + "\n…（界面预览已截断）"
    }
}

// MARK: - Settings

struct AssistantSettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var apiKey = AssistantKeychain.load()
    @AppStorage(AssistantPrefs.baseURLKey) private var baseURL = AssistantPrefs.defaultBaseURL
    @AppStorage(AssistantPrefs.modelKey) private var model = ""
    @AppStorage(AssistantPrefs.thinkingKey) private var thinking = "auto"

    @State private var models: [AssistantModelInfo] = []
    @State private var loading = false
    @State private var message: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("API Key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        saveKey()
                    } label: {
                        Label("保存 API Key", systemImage: "key.fill")
                    }
                    if AssistantKeychain.hasKey() {
                        Label("API Key 已保存在 Keychain", systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                    }
                } header: {
                    Text("OpenCode Go")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("在 OpenCode 控制台订阅 Go 后生成 API Key。Key 只保存在本机 Keychain，不写入日志。")
                        Link("打开 OpenCode 控制台", destination: URL(string: "https://opencode.ai/console/go")!)
                    }
                }

                Section {
                    TextField("Base URL", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                    Button {
                        fetchModels()
                    } label: {
                        if loading {
                            HStack {
                                ProgressView()
                                Text("获取模型列表…")
                            }
                        } else {
                            Label("保存并获取模型列表", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(loading)
                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("服务地址")
                } footer: {
                    Text("默认使用 https://opencode.ai/zen/go/v1（OpenAI 兼容）。请求会携带 x-opencode-session。")
                }

                Section {
                    TextField("模型 ID", text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                    if !models.isEmpty {
                        ForEach(models) { item in
                            Button {
                                select(model: item)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.id)
                                            .font(.footnote.monospaced())
                                            .foregroundStyle(.primary)
                                        if let owner = item.ownedBy, !owner.isEmpty {
                                            Text(owner)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if item.id == model {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    Text("模型")
                } footer: {
                    Text("模型列表来自 /models；也可以手动填写支持 tool calling 的模型 ID。")
                }

                Section {
                    Picker("思考强度", selection: $thinking) {
                        Text("自动（不传）").tag("auto")
                        ForEach(AssistantPrefs.efforts, id: \.self) { effort in
                            Text(thinkingTitle(effort)).tag(effort)
                        }
                    }
                } header: {
                    Text("模型能力")
                } footer: {
                    Text("当前模型上下文窗口约 \(AssistantPrefs.contextWindow) tokens。\n自动不传 reasoning_effort，由 OpenCode Go 决定；其他值作为 reasoning_effort 发送。\n接近上下文上限时会自动压缩较早的对话，没有工具步数限制。")
                }

                Section {
                    Text("助手拥有 WorseFiles 的文件权限；写入、编辑、删除、移动、恢复、清理等敏感操作都会先弹出原生确认。文件片段会发送到 OpenCode 模型，敏感文件不要提问；不确定的操作先备份。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("说明")
                }
            }
            .onAppear {
                if thinking != "auto", !AssistantPrefs.efforts.contains(thinking) {
                    thinking = "auto"
                }
            }
            .onChange(of: model) { _, newValue in
                if let info = models.first(where: { $0.id == newValue }) {
                    AssistantPrefs.saveModelInfo(info)
                } else if AssistantPrefs.modelInfoID != newValue {
                    AssistantPrefs.resetModelInfo()
                }
                if thinking != "auto", !AssistantPrefs.efforts.contains(thinking) {
                    thinking = "auto"
                }
            }
            .navigationTitle("助手设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        saveKey()
                        dismiss()
                    }
                    .bold()
                }
            }
        }
    }

    private func select(model info: AssistantModelInfo) {
        model = info.id
        AssistantPrefs.saveModelInfo(info)
        if thinking != "auto", !info.reasoningEfforts.contains(thinking) {
            thinking = "auto"
        }
    }

    private func thinkingTitle(_ value: String) -> String {
        switch value.lowercased() {
        case "minimal": return "最低（minimal）"
        case "low": return "低（low）"
        case "medium": return "中（medium）"
        case "high": return "高（high）"
        case "xhigh": return "很高（xhigh）"
        case "max": return "最大（max）"
        default: return value
        }
    }

    private func saveKey(silent: Bool = false) {
        do {
            try AssistantKeychain.save(apiKey)
            if !silent { message = AssistantKeychain.hasKey() ? "已保存" : "已清除 API Key" }
            errorMessage = nil
        } catch {
            if !silent { errorMessage = error.localizedDescription }
        }
    }

    private func fetchModels() {
        guard !loading else { return }
        saveKey(silent: true)
        guard AssistantKeychain.hasKey() else {
            errorMessage = "先填写 API Key"
            return
        }
        loading = true
        errorMessage = nil
        message = nil
        Task {
            do {
                let list = try await OpenCodeClient.shared.fetchModels(apiKey: apiKey, baseURL: baseURL)
                models = list
                message = list.isEmpty ? "没有返回模型" : "已获取 \(list.count) 个模型"
                if model.isEmpty, let first = list.first?.id {
                    model = first
                }
                if let selected = list.first(where: { $0.id == model }) {
                    select(model: selected)
                } else {
                    AssistantPrefs.ensureModelInfo(from: list)
                }
            } catch {
                models = []
                errorMessage = error.localizedDescription
            }
            loading = false
        }
    }
}


// MARK: - Approval sheet

struct AssistantApprovalSheet: View {
    let request: AssistantApprovalRequest

    @ObservedObject private var approvals = AssistantApprovalCenter.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(request.title,
                              systemImage: request.destructive ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                            .font(.headline)
                            .foregroundStyle(request.destructive ? .orange : .primary)
                        Text(request.destructive ? "这是敏感/破坏性操作，请核对路径和影响范围。" : "请确认是否允许助手执行此操作。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }

                Section {
                    Text(request.detail)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } header: {
                    Text("内容")
                }

                Section {
                    Button {
                        approvals.approve()
                        dismiss()
                    } label: {
                        Label(request.confirmTitle,
                              systemImage: request.destructive ? "trash" : "checkmark.circle.fill")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .foregroundStyle(request.destructive ? .red : .accentColor)

                    Button("取消") {
                        approvals.deny()
                        dismiss()
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("需要确认")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear {
                if approvals.pending?.id == request.id {
                    approvals.deny()
                }
            }
        }
    }
}
