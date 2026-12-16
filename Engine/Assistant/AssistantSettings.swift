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
    static let maxStepsKey = "assistantMaxSteps"

    static let defaultBaseURL = "https://opencode.ai/zen/go/v1"

    static var baseURL: String {
        let value = UserDefaults.standard.string(forKey: baseURLKey) ?? ""
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultBaseURL : trimmed
    }

    static var model: String {
        (UserDefaults.standard.string(forKey: modelKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var maxSteps: Int {
        let value = UserDefaults.standard.integer(forKey: maxStepsKey)
        return value > 0 ? min(max(value, 2), 20) : 8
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
