//
//  JobCenter.swift
//  WorseFiles
//
//  Keeps one user-started operation alive after the app goes to the
//  background. iOS 26's BGContinuedProcessingTask shows a system progress
//  banner and gives the process runtime while the job reports real progress.
//
//  Measured rules from aermes' expo-continued-task (MIT) and its write-up
//  "What iOS 26 background tasks actually do" shape this file:
//    - every submission uses a fresh identifier, because an identifier is a
//      single task, not a reusable channel;
//    - the progress bar must keep moving, stay below 100% while work is owed,
//      and never be left short on completion;
//    - the system UI must never say "Failed": completion always reports
//      success, while the real result stays in the app;
//    - system expiry ends as "已暂停", fills the bar and tells the owner to
//      park cleanly so the user can resume from the same spot.
//

import Foundation
import BackgroundTasks
import UIKit

@MainActor
final class JobCenter: ObservableObject {
    static let shared = JobCenter()
    static let identifierPrefix = "com.kestrel.worsefiles.continued"

    private enum State {
        case idle
        case submitted
        case attached
        case finished
    }

    private var state: State = .idle
    private var token: CancelToken?
    private var bgTask: AnyObject?
    private var title = ""
    private var subtitle = ""
    private var total: Int64 = 0
    private var completed: Int64 = 0
    private var finishSuccess = false
    private var finishNote: String?
    private var timeoutTask: Task<Void, Never>?
    private var onExpire: (() -> Void)?
    private(set) var lastEvent = "尚未提交"

    private init() {}

    @discardableResult
    func begin(title: String,
               subtitle: String,
               token: CancelToken,
               total: Int64 = 0,
               onExpire: (() -> Void)? = nil) -> Bool {
        guard state == .idle else {
            Log.info("bg job skipped: \(title); another job is active")
            return false
        }
        self.title = title
        self.subtitle = clip(subtitle)
        self.token = token
        self.total = max(0, total)
        self.completed = 0
        self.finishSuccess = false
        self.onExpire = onExpire

        guard #available(iOS 26.0, *) else {
            lastEvent = "iOS < 26，仅前台"
            reset()
            return false
        }

        // An identifier is one BGContinuedProcessingTask. Register a fresh
        // one for this submission; the Info.plist entry is a wildcard prefix.
        let identifier = "\(Self.identifierPrefix).\(UUID().uuidString)"
        let accepted = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier,
            using: nil
        ) { task in
            guard let continued = task as? BGContinuedProcessingTask else {
                task.setTaskCompleted(success: true)
                return
            }
            Task { @MainActor in
                JobCenter.shared.attach(continued)
            }
        }
        guard accepted else {
            lastEvent = "提交失败：标识符未允许"
            Log.info("bg job submit refused: identifier not permitted")
            reset()
            return false
        }

        let request = BGContinuedProcessingTaskRequest(identifier: identifier,
                                                       title: title,
                                                       subtitle: clip(subtitle))
        request.strategy = .queue
        do {
            try BGTaskScheduler.shared.submit(request)
            state = .submitted
            lastEvent = "已提交"
            Log.info("bg job submitted: \(title)")
            return true
        } catch {
            lastEvent = "提交失败：\(error.localizedDescription)"
            Log.info("bg job submit failed: \(title): \(error.localizedDescription)")
            reset()
            return false
        }
    }

    func update(phase: String, completed: Int64, total: Int64, detail: String? = nil) {
        guard state == .submitted || state == .attached else { return }
        self.completed = max(0, completed)
        self.total = max(0, total)
        let cleanPhase = phase.trimmingCharacters(in: .whitespacesAndNewlines)
        if let detail, !detail.isEmpty {
            subtitle = clip("\(cleanPhase) · \(detail)")
        } else {
            subtitle = clip(cleanPhase)
        }
        guard #available(iOS 26.0, *),
              let task = bgTask as? BGContinuedProcessingTask else { return }
        apply(to: task)
    }

    func finish(success: Bool, note: String? = nil) {
        guard state != .idle else {
            token = nil
            onExpire = nil
            return
        }
        finishSuccess = success
        finishNote = note

        if #available(iOS 26.0, *),
           let task = bgTask as? BGContinuedProcessingTask {
            complete(task, success: success, note: note)
            reset()
            return
        }

        // The handler may not have attached yet. Keep the outcome for it and
        // free the slot if it never arrives.
        state = .finished
        timeoutTask?.cancel()
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            self?.reset()
        }
    }

    var isActive: Bool { state != .idle }

    var diagnostic: String {
        let base: String
        if #available(iOS 26.0, *) {
            base = lastEvent
        } else {
            base = "iOS < 26，仅前台运行"
        }
        return isActive ? "\(base) · 进行中" : base
    }

    // MARK: - Task lifecycle

    @available(iOS 26.0, *)
    private func attach(_ task: BGContinuedProcessingTask) {
        guard state == .submitted || state == .finished else {
            // A late handler from an earlier submission: complete it so the
            // system does not keep a task nobody is driving.
            task.setTaskCompleted(success: true)
            return
        }
        bgTask = task
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                self?.expireFromSystem()
            }
        }

        if state == .finished {
            complete(task, success: finishSuccess, note: finishNote)
            reset()
            return
        }

        state = .attached
        lastEvent = "后台运行中"
        apply(to: task)
        Log.info("bg job attached: \(title)")
    }

    @available(iOS 26.0, *)
    private func apply(to task: BGContinuedProcessingTask) {
        if total > 0 {
            task.progress.totalUnitCount = total
            // Keep one unit owed while the job is live, so the bar never
            // reads as finished before the work actually is.
            let ceiling = max(0, total - 1)
            task.progress.completedUnitCount = min(max(0, completed), ceiling)
        } else {
            // Unknown total (backup scan etc.): indeterminate.
            task.progress.totalUnitCount = 0
            task.progress.completedUnitCount = 0
        }
        task.updateTitle(title, subtitle: clip(subtitle))
    }

    @available(iOS 26.0, *)
    private func complete(_ task: BGContinuedProcessingTask, success: Bool, note: String?) {
        let units = max(1, total)
        task.progress.totalUnitCount = units
        task.progress.completedUnitCount = units
        let shownTitle = success ? "已完成" : "已结束"
        let shownSubtitle: String
        if let note, !note.isEmpty {
            shownSubtitle = note
        } else {
            shownSubtitle = success ? "回到 WorseFiles 查看" : "未完成，回 App 查看"
        }
        task.updateTitle(shownTitle, subtitle: clip(shownSubtitle))
        // Never report false: that paints "Failed" in the system UI and made
        // a user-stopped or expired job look like a broken one. The real
        // outcome lives in the app's own UI and log.
        task.setTaskCompleted(success: true)
        lastEvent = success ? "已完成" : "已结束（未完成）"
        Log.info("bg job finished: \(title) success=\(success)")
    }

    @available(iOS 26.0, *)
    private func expireFromSystem() {
        guard state == .attached else { return }
        let callback = onExpire
        token?.cancel()
        if let task = bgTask as? BGContinuedProcessingTask {
            let units = max(1, total)
            task.progress.totalUnitCount = units
            task.progress.completedUnitCount = units
            task.updateTitle("已暂停", subtitle: "点继续恢复")
            task.setTaskCompleted(success: true)
        }
        lastEvent = "已暂停（后台到期或系统停止）"
        Log.info("bg job expired/paused: \(title)")
        reset()
        callback?()
    }

    private func reset() {
        timeoutTask?.cancel()
        timeoutTask = nil
        bgTask = nil
        token = nil
        onExpire = nil
        title = ""
        subtitle = ""
        total = 0
        completed = 0
        finishSuccess = false
        finishNote = nil
        state = .idle
    }

    private func clip(_ text: String, limit: Int = 30) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit - 1)) + "…"
    }
}
