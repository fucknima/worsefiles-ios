//
//  AssistantSettings.swift
//  WorseFiles
//
//  Preferences for the on-device assistant. The OpenCode Go API key lives in
//  the Keychain; everything else is ordinary local defaults.
//

import Foundation
import Security

enum AssistantPrefs {
    static let baseURLKey = "assistantBaseURL"
    static let modelKey = "assistantModel"
    static let thinkingKey = "assistantThinking"
    static let modelInfoIDKey = "assistantModelInfoID"
    static let contextKey = "assistantModelContext"
    static let outputKey = "assistantModelOutput"
    static let effortsKey = "assistantModelEfforts"
    static let toolsKey = "assistantModelTools"

    static let defaultBaseURL = "https://opencode.ai/zen/go/v1"
    static let defaultContextWindow = 128_000
    static let commonEfforts = ["low", "medium", "high", "max"]

    static var baseURL: String {
        let value = UserDefaults.standard.string(forKey: baseURLKey) ?? ""
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultBaseURL : trimmed
    }

    static var model: String {
        (UserDefaults.standard.string(forKey: modelKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var thinking: String {
        let value = UserDefaults.standard.string(forKey: thinkingKey) ?? ""
        return value.isEmpty ? "auto" : value
    }

    static var modelInfoID: String {
        UserDefaults.standard.string(forKey: modelInfoIDKey) ?? ""
    }

    static func saveModelInfo(_ info: AssistantModelInfo) {
        let defaults = UserDefaults.standard
        defaults.set(info.id, forKey: modelInfoIDKey)
        defaults.set(info.contextWindow ?? 0, forKey: contextKey)
        defaults.set(info.maxOutput ?? 0, forKey: outputKey)
        defaults.set(info.reasoningEfforts, forKey: effortsKey)
        defaults.set(info.supportsTools, forKey: toolsKey)
        if thinking != "auto", !info.reasoningEfforts.contains(thinking) {
            defaults.set("auto", forKey: thinkingKey)
        }
    }

    static func ensureModelInfo(from models: [AssistantModelInfo]) {
        let current = model
        guard !current.isEmpty,
              let info = models.first(where: { $0.id == current }) else { return }
        if modelInfoID != current || contextWindow == defaultContextWindow {
            saveModelInfo(info)
        }
    }

    static func resetModelInfo() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: modelInfoIDKey)
        defaults.removeObject(forKey: contextKey)
        defaults.removeObject(forKey: outputKey)
        defaults.removeObject(forKey: effortsKey)
        defaults.removeObject(forKey: toolsKey)
    }

    static var contextWindow: Int {
        guard modelInfoID == model, modelInfoID.isEmpty == false else {
            return defaultContextWindow
        }
        let value = UserDefaults.standard.integer(forKey: contextKey)
        return value > 0 ? value : defaultContextWindow
    }

    static var maxOutput: Int? {
        guard modelInfoID == model else { return nil }
        let value = UserDefaults.standard.integer(forKey: outputKey)
        return value > 0 ? value : nil
    }

    static var efforts: [String] {
        guard modelInfoID == model else { return commonEfforts }
        return UserDefaults.standard.stringArray(forKey: effortsKey) ?? []
    }

    static var supportsTools: Bool {
        guard modelInfoID == model else { return true }
        if UserDefaults.standard.object(forKey: toolsKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: toolsKey)
    }

    static var effort: String? {
        let value = thinking
        return value == "auto" || value == "off" ? nil : value
    }
}

enum AssistantKeychain {
    private static let service = "com.kestrel.worsefiles.assistant"
    private static let account = "opencode-go-api-key"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> String {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let string = String(data: data, encoding: .utf8) else {
            return ""
        }
        return string
    }

    static func save(_ raw: String) throws {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            SecItemDelete(query as CFDictionary)
            return
        }
        let data = Data(value.utf8)
        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(add as CFDictionary, nil)
            guard added == errSecSuccess else {
                throw NSError(domain: "WorseFilesKeychain", code: Int(added),
                              userInfo: [NSLocalizedDescriptionKey: "无法保存 API Key（\(added)）"])
            }
        } else if status != errSecSuccess {
            throw NSError(domain: "WorseFilesKeychain", code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "无法更新 API Key（\(status)）"])
        }
    }

    static func hasKey() -> Bool { !load().isEmpty }
}
