//
//  BlobswapSupport.swift
//  WorseFiles
//
//  Optional faster escape backend: blobswap grants a whole container root
//  with one VoiceShortcuts bookmark resolve. When a root grant succeeds the
//  process can use normal POSIX calls under it, so SandboxBroker stops asking
//  worse_query for every child path. If the 0-day is patched or the XPC
//  service is unavailable, no root is recorded and worse_query remains the
//  fallback.
//

import Foundation

enum BlobswapSupport {
    private static let lock = NSLock()
    private static var attempted = false
    private static var roots: [String] = []

    static var activeRoots: [String] {
        lock.lock()
        defer { lock.unlock() }
        return roots
    }

    static var activeCount: Int { activeRoots.count }

    static func covers(_ path: String) -> Bool {
        let key = PathTool.canonical(path)
        let snapshot = activeRoots
        return snapshot.contains { PathTool.isDescendant(key, of: $0) }
    }

    /// Runs on a utility thread at launch. Blocks until the XPC resolves (or
    /// times out) and consumes a process-wide sandbox extension for each root.
    static func bootstrapIfNeeded() {
        lock.lock()
        if attempted {
            lock.unlock()
            return
        }
        attempted = true
        lock.unlock()

        var granted: [String] = []
        let candidates = [
            Roots.dataApplication.path,
            Roots.pluginKit.path,
            Roots.appGroup.path,
        ]
        for path in candidates {
            let canonical = PathTool.canonical(path)
            canonical.withCString { bs_grant($0) }
            if FileManager.default.isReadableFile(atPath: canonical) {
                granted.append(canonical)
            }
        }

        lock.lock()
        roots = granted
        lock.unlock()
        Log.info("blobswap roots: \(granted.count) \(granted.joined(separator: ","))")
    }
}
