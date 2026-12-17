//
//  AssistantApproval.swift
//  WorseFiles
//
//  Every mutating assistant tool waits here for a native user decision.
//  The model can request an action, but only the person tapping the sheet
//  can approve it; file contents cannot approve themselves.
//

import Foundation
import Combine

struct AssistantApprovalRequest: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let confirmTitle: String
    let destructive: Bool
}

@MainActor
final class AssistantApprovalCenter: ObservableObject {
    static let shared = AssistantApprovalCenter()

    @Published var pending: AssistantApprovalRequest?
    private var continuation: CheckedContinuation<Bool, Never>?

    private init() {}

    func request(title: String,
                 detail: String,
                 confirmTitle: String = "允许",
                 destructive: Bool = false) async -> Bool {
        guard pending == nil, continuation == nil else { return false }
        let request = AssistantApprovalRequest(title: title,
                                               detail: detail,
                                               confirmTitle: confirmTitle,
                                               destructive: destructive)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                self.continuation = continuation
                self.pending = request
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.deny()
            }
        }
    }

    func approve() {
        resolve(true)
    }

    func deny() {
        resolve(false)
    }

    func cancelIfPending() {
        resolve(false)
    }

    private func resolve(_ value: Bool) {
        let continuation = self.continuation
        self.continuation = nil
        self.pending = nil
        continuation?.resume(returning: value)
    }
}
