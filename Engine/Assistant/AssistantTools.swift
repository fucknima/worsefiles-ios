//
//  AssistantTools.swift
//  WorseFiles
//
//  Read-only tools exposed to the on-device assistant. Every path is checked
//  against the same roots the browser can reach, and every blocking filesystem
//  call runs off the main actor. Tools return compact JSON text.
//

import Foundation

enum AssistantToolRouter {
    // MARK: - Definitions

    static var definitions: [[String: Any]] {
        [
            tool("list_roots",
                 "列出 WorseFiles 可访问的容器根目录及每个根目录的索引数量。无需参数。",
                 properties: [:], required: []),
            tool("list_apps",
                 "列出应用数据根目录下的 App/服务。kind=user 只列用户 App（默认），system 列系统 App，service 列服务与扩展，all 列全部。支持 query 搜索名称或 bundle id。",
                 properties: [
                    "query": ["type": "string", "description": "可选，按 App 名称或 bundle id 过滤"],
                    "kind": ["type": "string", "description": "user/system/service/all，默认 user"],
                    "limit": ["type": "integer", "description": "最多返回条数，默认 60，最大 200"],
                    "offset": ["type": "integer", "description": "跳过条数，默认 0"],
                 ], required: []),
            tool("find_app",
                 "按名称或 bundle id 查找 App 或服务，返回容器路径、bundle path、类型和已缓存大小。先查 App 再列目录，避免猜 UUID。",
                 properties: [
                    "query": ["type": "string", "description": "App 名称、bundle id 或其中一段"],
                 ], required: ["query"]),
            tool("list_dir",
                 "列出一个目录的直接子项。返回名称、完整路径、是否目录、大小、修改时间、bundle id 等。默认最多 60 项。",
                 properties: [
                    "path": ["type": "string", "description": "要列的目录绝对路径"],
                    "limit": ["type": "integer", "description": "最多条数，默认 60，最大 200"],
                    "offset": ["type": "integer", "description": "跳过条数，默认 0"],
                 ], required: ["path"]),
            tool("stat_path",
                 "查看一个文件或目录的元数据、大小、权限、修改时间、是否可读和 bundle id。",
                 properties: [
                    "path": ["type": "string", "description": "绝对路径"],
                 ], required: ["path"]),
            tool("read_text",
                 "读取文本文件，按行分页。默认从第 1 行开始最多 400 行、最多 12000 字符。二进制文件会报错，不要用它读二进制。",
                 properties: [
                    "path": ["type": "string", "description": "绝对路径"],
                    "offset": ["type": "integer", "description": "起始行，1-based，默认 1"],
                    "lines": ["type": "integer", "description": "最多行数，默认 400，最大 1000"],
                 ], required: ["path"]),
            tool("read_plist",
                 "读取 plist（XML 或二进制）并转成可读 XML 文本，返回内容最多 20000 字符。",
                 properties: [
                    "path": ["type": "string", "description": "plist 文件绝对路径"],
                 ], required: ["path"]),
            tool("grep_text",
                 "在目录或文件里按文本搜索，返回匹配的文件、行号、行内容。最多 30 条匹配，忽略二进制文件和超过 512KB 的文件。",
                 properties: [
                    "path": ["type": "string", "description": "目录或文件绝对路径"],
                    "pattern": ["type": "string", "description": "要搜索的字面文本"],
                    "ignore_case": ["type": "boolean", "description": "是否忽略大小写，默认 true"],
                 ], required: ["path", "pattern"]),
            tool("get_app_size",
                 "测量一个容器的实际占用空间（递归统计已分配块）。这是慢操作，只查询用户明确关心的一两个 App。",
                 properties: [
                    "path": ["type": "string", "description": "App 数据容器路径（通常来自 find_app）"],
                 ], required: ["path"]),
        ]
    }

    private static func tool(_ name: String,
                             _ description: String,
                             properties: [String: Any],
                             required: [String]) -> [String: Any] {
        [
            "type": "function",
            "function": [
                "name": name,
                "description": description,
                "parameters": [
                    "type": "object",
                    "properties": properties,
                    "required": required,
                ],
            ],
        ]
    }

    // MARK: - Execute

    @MainActor
    static func execute(name: String, arguments: String) async -> String {
        do {
            let args = try parseArguments(arguments)
            switch name {
            case "list_roots":
                return encode(listRoots())
            case "list_apps":
                return encode(listApps(args))
            case "find_app":
                return try encode(findApp(args))
            case "list_dir":
                return try await listDir(args)
            case "stat_path":
                return try await statPath(args)
            case "read_text":
                return try await readText(args)
            case "read_plist":
                return try await readPlist(args)
            case "grep_text":
                return try await grepText(args)
            case "get_app_size":
                return try await getAppSize(args)
            default:
                throw ToolError("未知工具：\(name)")
            }
        } catch {
            return encode(["error": error.localizedDescription])
        }
    }

    // MARK: - App tools

    private static func listRoots() -> [String: Any] {
        var roots: [[String: Any]] = []
        for root in Roots.all {
            roots.append([
                "title": root.title,
                "path": root.path,
                "count": Catalog.shared.count(for: root.path),
                "subtitle": root.subtitle,
            ])
        }
        roots.append(["title": "本应用沙盒", "path": Roots.ownSandbox, "count": 0])
        return ["roots": roots]
    }

    private static func appKind(_ value: String?) -> AppDataKind? {
        switch (value ?? "user").lowercased() {
        case "user": return .user
        case "system": return .system
        case "service", "services": return .service
        case "all", "": return nil
        default: return .user
        }
    }

    @MainActor
    private static func listApps(_ args: [String: Any]) -> [String: Any] {
        let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = appKind(args["kind"] as? String)
        let limit = max(1, min(200, intValue(args["limit"]) ?? 60))
        let offset = max(0, intValue(args["offset"]) ?? 0)
        let paths = Catalog.shared.scanRecord(for: Roots.dataApplication.path)?.paths ?? []

        var rows: [[String: Any]] = []
        for path in paths {
            let itemKind = AppCatalog.shared.kind(forContainerPath: path)
            if let kind, itemKind != kind { continue }
            let identifier = AppCatalog.shared.identifier(forContainerPath: path) ?? ""
            let name = appName(identifier: identifier, path: path)
            if !query.isEmpty {
                let haystack = [name, identifier, path].joined(separator: " ").lowercased()
                if !haystack.contains(query.lowercased()) { continue }
            }
            var row: [String: Any] = [
                "name": name,
                "bundleID": identifier,
                "containerPath": path,
                "kind": itemKind.rawValue,
            ]
            if let bundle = AppCatalog.shared.bundlePath(for: identifier) {
                row["bundlePath"] = bundle
            }
            if let bytes = AppSizeStore.shared.cachedSize(for: path) {
                row["sizeBytes"] = bytes
                row["size"] = Format.bytes(bytes)
            }
            rows.append(row)
        }

        rows.sort {
            (($0["name"] as? String) ?? "").localizedStandardCompare(($1["name"] as? String) ?? "") == .orderedAscending
        }
        let total = rows.count
        let page = Array(rows.dropFirst(offset).prefix(limit))
        return [
            "total": total,
            "offset": offset,
            "limit": limit,
            "kind": kind?.rawValue ?? "all",
            "apps": page,
            "note": page.isEmpty ? "没有匹配项；可能需要先在 WorseFiles 里打开一次应用数据完成扫描。" : "",
        ]
    }

    @MainActor
    private static func findApp(_ args: [String: Any]) throws -> [String: Any] {
        guard let query = stringValue(args["query"]), !query.isEmpty else {
            throw ToolError("find_app 需要 query")
        }
        let paths = Catalog.shared.scanRecord(for: Roots.dataApplication.path)?.paths ?? []
        let needle = query.lowercased()
        var rows: [[String: Any]] = []
        for path in paths {
            let identifier = AppCatalog.shared.identifier(forContainerPath: path) ?? ""
            let name = appName(identifier: identifier, path: path)
            let haystack = [name, identifier, path].joined(separator: " ").lowercased()
            if !haystack.contains(needle) { continue }
            let kind = AppCatalog.shared.kind(forContainerPath: path)
            var row: [String: Any] = [
                "name": name,
                "bundleID": identifier,
                "containerPath": path,
                "kind": kind.rawValue,
            ]
            if let bundle = AppCatalog.shared.bundlePath(for: identifier) {
                row["bundlePath"] = bundle
            }
            if let bytes = AppSizeStore.shared.cachedSize(for: path) {
                row["sizeBytes"] = bytes
                row["size"] = Format.bytes(bytes)
            }
            rows.append(row)
        }
        rows.sort {
            (($0["name"] as? String) ?? "").localizedStandardCompare(($1["name"] as? String) ?? "") == .orderedAscending
        }
        return ["query": query, "total": rows.count, "matches": Array(rows.prefix(20))]
    }

    @MainActor
    private static func appName(identifier: String, path: String) -> String {
        if !identifier.isEmpty, let name = AppNames.shared.name(for: identifier), !name.isEmpty {
            return name
        }
        if let name = Catalog.shared.appName(for: identifier), !name.isEmpty { return name }
        return identifier.isEmpty ? PathTool.name(of: path) : identifier
    }

    // MARK: - Filesystem tools

    @MainActor
    private static func listDir(_ args: [String: Any]) async throws -> String {
        let path = try checkedPath(try requireString(args, "path"))
        let limit = max(1, min(200, intValue(args["limit"]) ?? 60))
        let offset = max(0, intValue(args["offset"]) ?? 0)
        let items = try await detached { () -> [FSItem] in
            try FileService.shared.list(path: path, includeHidden: true, resolveIdentifiers: true)
        }
        let total = items.count
        let page = Array(items.dropFirst(offset).prefix(limit))
        var rows: [[String: Any]] = []
        for item in page {
            var row: [String: Any] = [
                "name": item.name,
                "path": item.path,
                "isDirectory": item.isDirectory,
                "isSymbolicLink": item.isSymbolicLink,
                "sizeBytes": item.size,
            ]
            if let modified = item.modified { row["modified"] = iso(modified) }
            if let identifier = item.identifier, !identifier.isEmpty {
                row["bundleID"] = identifier
                if let name = AppNames.shared.name(for: identifier), !name.isEmpty {
                    row["appName"] = name
                }
            }
            rows.append(row)
        }
        return encode([
            "path": path,
            "total": total,
            "offset": offset,
            "limit": limit,
            "entries": rows,
            "truncated": total > offset + page.count,
        ])
    }

    @MainActor
    private static func statPath(_ args: [String: Any]) async throws -> String {
        let path = try checkedPath(try requireString(args, "path"))
        let info = try await detached { () -> FileInfo in
            FileService.shared.info(path: path)
        }
        var row: [String: Any] = [
            "path": info.path,
            "name": info.name,
            "isDirectory": info.isDirectory,
            "isSymbolicLink": info.isSymbolicLink,
            "readable": info.readable,
            "sizeBytes": info.size,
            "permissions": info.permissions,
            "owner": info.owner,
            "group": info.group,
            "inode": info.inode,
        ]
        if let count = info.itemCount { row["itemCount"] = count }
        if let modified = info.modified { row["modified"] = iso(modified) }
        if let created = info.created { row["created"] = iso(created) }
        if let identifier = info.identifier, !identifier.isEmpty {
            row["bundleID"] = identifier
            if let name = AppNames.shared.name(for: identifier), !name.isEmpty { row["appName"] = name }
        }
        if let target = info.symlinkTarget { row["symlinkTarget"] = target }
        return encode(row)
    }

    private static func readText(_ args: [String: Any]) async throws -> String {
        let path = try checkedPath(try requireString(args, "path"))
        let offset = max(1, intValue(args["offset"]) ?? 1)
        let lineLimit = max(1, min(1000, intValue(args["lines"]) ?? 400))
        return try await detached { () -> String in
            let result = try FileService.shared.readText(path: path, maxBytes: 1_500_000)
            let lines = result.text.components(separatedBy: "\n")
            let start = min(max(0, offset - 1), lines.count)
            let end = min(lines.count, start + lineLimit)
            var numbered: [String] = []
            numbered.reserveCapacity(max(0, end - start))
            for index in start..<end {
                numbered.append(String(format: "%5d  %@", index + 1, lines[index]))
            }
            var payload: [String: Any] = [
                "path": path,
                "bytes": result.bytes,
                "encoding": result.encoding,
                "totalLines": lines.count,
                "startLine": start + 1,
                "endLine": end,
                "readTruncated": result.truncated,
                "text": numbered.joined(separator: "\n"),
            ]
            if end < lines.count {
                payload["nextOffset"] = end + 1
                payload["moreLines"] = lines.count - end
            }
            return encode(payload)
        }
    }

    private static func readPlist(_ args: [String: Any]) async throws -> String {
        let path = try checkedPath(try requireString(args, "path"))
        return try await detached { () -> String in
            let data = try readData(path: path, maxBytes: 2_000_000)
            let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            let xml = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            let text = String(data: xml, encoding: .utf8) ?? ""
            let limit = 20_000
            let clipped = text.count > limit ? String(text.prefix(limit)) : text
            return encode([
                "path": path,
                "bytes": data.count,
                "xml": clipped,
                "truncated": text.count > limit,
            ])
        }
    }

    private static func grepText(_ args: [String: Any]) async throws -> String {
        let path = try checkedPath(try requireString(args, "path"))
        let pattern = try requireString(args, "pattern")
        let ignoreCase = (args["ignore_case"] as? Bool) ?? true
        return try await detached { () -> String in
            let broker = SandboxBroker.shared
            guard (try? broker.access(path, quiet: true)) != nil else {
                throw ToolError("无法取得该路径的访问权限")
            }
            defer { broker.release(path, quiet: true) }

            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
                throw ToolError("路径不存在")
            }

            struct StopSearch: Error {}
            let needle = ignoreCase ? pattern.lowercased() : pattern
            var matches: [[String: Any]] = []
            var scannedFiles = 0
            let maxMatches = 30
            let maxFiles = 180

            func inspect(_ filePath: String, relative: String) throws {
                scannedFiles += 1
                if scannedFiles > maxFiles { throw StopSearch() }
                let attrs = try? FileManager.default.attributesOfItem(atPath: filePath)
                if let size = (attrs?[.size] as? NSNumber)?.int64Value, size > 512 * 1024 { return }
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)),
                      !data.contains(0) else { return }
                guard let text = String(data: data, encoding: .utf8) else { return }
                for (index, line) in text.components(separatedBy: "\n").enumerated() {
                    let haystack = ignoreCase ? line.lowercased() : line
                    guard haystack.contains(needle) else { continue }
                    matches.append([
                        "path": filePath,
                        "relative": relative,
                        "line": index + 1,
                        "text": String(line.prefix(300)),
                    ])
                    if matches.count >= maxMatches { throw StopSearch() }
                }
            }

            do {
                if isDirectory.boolValue {
                    var options = FileWalk.Options()
                    options.maxDepth = 5
                    _ = try FileWalk.walk(root: path, options: options) { entry in
                        if entry.isDirectory || entry.isSymbolicLink { return }
                        try inspect(entry.path, relative: entry.relative)
                    }
                } else {
                    try inspect(path, relative: PathTool.name(of: path))
                }
            } catch is StopSearch {
                // expected when the caps are reached
            }

            return encode([
                "path": path,
                "pattern": pattern,
                "matches": matches,
                "scannedFiles": scannedFiles,
                "truncated": matches.count >= maxMatches || scannedFiles >= maxFiles,
            ])
        }
    }

    @MainActor
    private static func getAppSize(_ args: [String: Any]) async throws -> String {
        let path = try checkedPath(try requireString(args, "path"))
        let bytes = await AppSizeStore.shared.measureNow(for: path)
        guard let bytes else { throw ToolError("无法测量该路径的大小（权限不足或路径不存在）") }
        return encode([
            "path": path,
            "bytes": bytes,
            "size": Format.bytes(bytes),
        ])
    }

    // MARK: - Helpers

    private struct ToolError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static func parseArguments(_ raw: String) throws -> [String: Any] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [:] }
        guard let data = trimmed.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ToolError("工具参数不是合法 JSON 对象")
        }
        return object
    }

    private static func requireString(_ args: [String: Any], _ key: String) throws -> String {
        guard let value = stringValue(args[key]), !value.isEmpty else {
            throw ToolError("缺少参数 \(key)")
        }
        return value
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        if let value = value as? NSNumber { return value.intValue }
        if let value = value as? String { return Int(value) }
        return nil
    }

    private static func checkedPath(_ raw: String) throws -> String {
        let path = PathTool.canonical(raw)
        guard path.hasPrefix("/") else { throw ToolError("路径必须是绝对路径") }
        let allowed = Roots.all.map { PathTool.canonical($0.path) } + [Roots.ownSandbox]
        guard allowed.contains(where: { PathTool.isDescendant(path, of: $0) }) else {
            throw ToolError("路径不在 WorseFiles 允许访问的根目录内")
        }
        return path
    }

    private static func readData(path: String, maxBytes: Int) throws -> Data {
        let broker = SandboxBroker.shared
        guard (try? broker.access(path, quiet: true)) != nil else {
            throw ToolError("无法取得该文件的访问权限")
        }
        defer { broker.release(path, quiet: true) }
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        return try handle.read(upToCount: maxBytes) ?? Data()
    }

    private static func detached<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated) {
            try work()
        }.value
    }

    private static func iso(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private static func encode(_ object: Any, limit: Int = 14_000) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"error\":\"无法编码工具结果\"}"
        }
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "\n…（结果已截断）"
    }
}
