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
            tool("write_text",
                 "写入或覆盖文本文件。会先弹出原生确认，列出路径、长度和新内容预览；用户同意后才写。适合配置、文本、plist（XML 文本）。",
                 properties: [
                    "path": ["type": "string", "description": "目标文件绝对路径；父目录必须已存在"],
                    "content": ["type": "string", "description": "要写入的完整文本，最大 200000 字符"],
                    "append": ["type": "boolean", "description": "是否追加而不是覆盖，默认 false"],
                 ], required: ["path", "content"]),
            tool("edit_text",
                 "对文本文件做精确替换（优先于 write_text）。先读取现有内容，old_string 必须唯一匹配；会弹出确认展示变更预览。",
                 properties: [
                    "path": ["type": "string", "description": "目标文件绝对路径"],
                    "old_string": ["type": "string", "description": "要替换的精确文本；默认必须只出现一次"],
                    "new_string": ["type": "string", "description": "替换后的文本，可为空字符串"],
                    "replace_all": ["type": "boolean", "description": "是否替换全部匹配，默认 false"],
                 ], required: ["path", "old_string", "new_string"]),
            tool("delete_path",
                 "永久删除文件或整个目录（递归）。不可撤销；会先弹出危险操作确认。不要删除允许根目录本身。",
                 properties: [
                    "path": ["type": "string", "description": "要永久删除的绝对路径"],
                 ], required: ["path"]),
            tool("copy_path",
                 "复制文件或目录到另一个目录。会先弹出确认。目标目录必须存在；同名项会由文件服务生成副本名。",
                 properties: [
                    "path": ["type": "string", "description": "源路径"],
                    "to_directory": ["type": "string", "description": "目标目录"],
                 ], required: ["path", "to_directory"]),
            tool("move_path",
                 "移动文件或目录到另一个目录。会先弹出确认。",
                 properties: [
                    "path": ["type": "string", "description": "源路径"],
                    "to_directory": ["type": "string", "description": "目标目录"],
                 ], required: ["path", "to_directory"]),
            tool("rename_path",
                 "重命名文件或目录（同一父目录内）。会先弹出确认。",
                 properties: [
                    "path": ["type": "string", "description": "原路径"],
                    "new_name": ["type": "string", "description": "新名称，不含斜杠"],
                 ], required: ["path", "new_name"]),
            tool("create_folder",
                 "在已有目录内新建一个文件夹。会先弹出确认。",
                 properties: [
                    "parent": ["type": "string", "description": "父目录绝对路径"],
                    "name": ["type": "string", "description": "新文件夹名称"],
                 ], required: ["parent", "name"]),
            tool("list_backups",
                 "列出 WorseFiles 的备份记录（只读），返回 id、名称、时间、大小、文件数、来源容器标识。可用于 restore_backup。",
                 properties: [:], required: []),
            tool("backup_path",
                 "把容器或容器内文件夹备份到 WorseFiles 的 Documents/Backups。会先弹出确认；备份保存于应用自己的 Documents。",
                 properties: [
                    "path": ["type": "string", "description": "要备份的目录路径"],
                    "title": ["type": "string", "description": "可选备份标题"],
                    "mode": ["type": "string", "description": "userdata（默认，跳过缓存）或 full（完整）"],
                 ], required: ["path"]),
            tool("restore_backup",
                 "恢复一个备份（按 list_backups 的 id），恢复前自动快照目标目录并覆盖同名文件。会先弹出危险确认。",
                 properties: [
                    "id": ["type": "string", "description": "备份记录 id"],
                 ], required: ["id"]),
            tool("cleanup_scan",
                 "扫描可清理缓存（只读），按 App 汇总 Caches/tmp/日志等大小。mode=safe（默认，只 Caches/tmp）或 standard（再加日志、状态快照、启动图缓存）。",
                 properties: [
                    "mode": ["type": "string", "description": "safe 或 standard，默认 safe"],
                    "limit": ["type": "integer", "description": "最多返回多少个目标，默认 40，最大 100"],
                 ], required: []),
            tool("cleanup_apply",
                 "按 cleanup_scan 返回的容器路径执行缓存清理（删除并重建白名单目录）。会先弹出危险确认。",
                 properties: [
                    "container_paths": ["type": "array", "items": ["type": "string"], "description": "要清理的容器路径列表"],
                    "mode": ["type": "string", "description": "safe 或 standard，默认 safe"],
                 ], required: ["container_paths"]),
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
            case "write_text":
                return try await writeText(args)
            case "edit_text":
                return try await editText(args)
            case "delete_path":
                return try await deletePath(args)
            case "copy_path":
                return try await copyPath(args, moving: false)
            case "move_path":
                return try await copyPath(args, moving: true)
            case "rename_path":
                return try await renamePath(args)
            case "create_folder":
                return try await createFolder(args)
            case "list_backups":
                return try await listBackups()
            case "backup_path":
                return try await backupPath(args)
            case "restore_backup":
                return try await restoreBackup(args)
            case "cleanup_scan":
                return try await cleanupScan(args)
            case "cleanup_apply":
                return try await cleanupApply(args)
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

    // MARK: - Mutating tools (always behind native approval)

    @MainActor
    private static func approve(_ title: String,
                                _ detail: String,
                                confirmTitle: String = "允许",
                                destructive: Bool = false) async throws {
        let ok = await AssistantApprovalCenter.shared.request(title: title,
                                                              detail: detail,
                                                              confirmTitle: confirmTitle,
                                                              destructive: destructive)
        guard ok else { throw ToolError("用户拒绝了该操作。") }
    }

    @MainActor
    private static func writeText(_ args: [String: Any]) async throws -> String {
        let path = try checkedPath(try requireString(args, "path"))
        guard let content = args["content"] as? String else { throw ToolError("缺少参数 content") }
        guard content.utf16.count <= 200_000 else { throw ToolError("content 超过 200000 字符上限") }
        let append = (args["append"] as? Bool) ?? false
        let old = try await detached { () -> String in
            guard FileManager.default.fileExists(atPath: path) else { return "" }
            return try FileService.shared.readText(path: path, maxBytes: 2_000_000).text
        }
        let final = append ? old + content : content
        let detail = """
        路径：\(path)
        模式：\(append ? "追加" : "覆盖")
        原长度：\(old.count) 字符 → 新长度：\(final.count) 字符
        \(preview(final))
        """
        try await approve("写入文件", detail, confirmTitle: "写入")
        try await detached { try FileService.shared.writeText(path: path, text: final) }
        invalidateSize(for: path)
        return encode(["ok": true, "path": path, "characters": final.count, "appended": append])
    }

    @MainActor
    private static func editText(_ args: [String: Any]) async throws -> String {
        let path = try checkedPath(try requireString(args, "path"))
        let oldString = try requireStringAllowEmpty(args, "old_string")
        let newString = args["new_string"] as? String ?? ""
        let replaceAll = (args["replace_all"] as? Bool) ?? false
        guard !oldString.isEmpty else { throw ToolError("old_string 不能为空") }
        let old = try await detached { try FileService.shared.readText(path: path, maxBytes: 2_000_000).text }
        let count = old.components(separatedBy: oldString).count - 1
        guard count > 0 else { throw ToolError("没有找到 old_string，请先 read_text 核对精确文本") }
        if !replaceAll && count > 1 { throw ToolError("old_string 出现 \(count) 次，请提供更长上下文或 replace_all") }
        let updated = old.replacingOccurrences(of: oldString, with: newString)
        let detail = """
        路径：\(path)
        替换：\(replaceAll ? "全部 \(count) 处" : "1 处")
        \(preview(updated))
        """
        try await approve("编辑文件", detail, confirmTitle: "替换")
        try await detached { try FileService.shared.writeText(path: path, text: updated) }
        invalidateSize(for: path)
        return encode(["ok": true, "path": path, "replacements": replaceAll ? count : 1])
    }

    @MainActor
    private static func deletePath(_ args: [String: Any]) async throws -> String {
        let path = try checkedMutablePath(try requireString(args, "path"))
        let isDir = try await detached {
            var flag: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &flag) && flag.boolValue
        }
        try await approve("永久删除", "路径：\(path)\n类型：\(isDir ? "目录（递归）" : "文件")\n无法撤销。",
                          confirmTitle: "删除", destructive: true)
        let result = try await detached { FileService.shared.remove(paths: [path]) }
        invalidateSize(for: path)
        return encode(["ok": result.failed == 0, "done": result.done, "messages": result.messages])
    }

    @MainActor
    private static func copyPath(_ args: [String: Any], moving: Bool) async throws -> String {
        let source = try checkedMutablePath(try requireString(args, "path"))
        let destination = try checkedPath(try requireString(args, "to_directory"))
        guard !PathTool.isDescendant(destination, of: source) else {
            throw ToolError("目标目录不能位于源路径内部")
        }
        let isDir = try await detached {
            var flag: ObjCBool = false
            return FileManager.default.fileExists(atPath: destination, isDirectory: &flag) && flag.boolValue
        }
        guard isDir else { throw ToolError("目标不是目录：\(destination)") }
        try await approve(moving ? "移动项目" : "复制项目",
                          "源：\(source)\n目标目录：\(destination)",
                          confirmTitle: moving ? "移动" : "复制",
                          destructive: moving)
        let result = try await detached { FileService.shared.transfer(paths: [source], to: destination, moving: moving) }
        invalidateSize(for: source)
        invalidateSize(for: destination)
        return encode(["ok": result.failed == 0, "done": result.done, "messages": result.messages])
    }

    @MainActor
    private static func renamePath(_ args: [String: Any]) async throws -> String {
        let path = try checkedMutablePath(try requireString(args, "path"))
        let newName = try requireString(args, "new_name")
        guard !newName.contains("/") else { throw ToolError("新名称不能包含 /") }
        try await approve("重命名", "原路径：\(path)\n新名称：\(newName)",
                          confirmTitle: "重命名")
        let newPath = try await detached { try FileService.shared.rename(path: path, to: newName) }
        invalidateSize(for: path)
        invalidateSize(for: newPath)
        return encode(["ok": true, "path": newPath, "name": newName])
    }

    @MainActor
    private static func createFolder(_ args: [String: Any]) async throws -> String {
        let parent = try checkedPath(try requireString(args, "parent"))
        let name = try requireString(args, "name")
        guard !name.contains("/") else { throw ToolError("文件夹名称不能包含 /") }
        try await approve("新建文件夹", "父目录：\(parent)\n名称：\(name)", confirmTitle: "创建")
        let path = try await detached { try FileService.shared.createFolder(in: parent, name: name) }
        invalidateSize(for: parent)
        return encode(["ok": true, "path": path])
    }

    @MainActor
    private static func listBackups() async throws -> String {
        let rows: [[String: Any]] = BackupStore.shared.records.map { record in
            var row: [String: Any] = [
                "id": record.id,
                "name": record.name,
                "createdAt": Format.date(record.createdAt),
                "bytes": record.bytes,
                "size": Format.bytes(record.bytes),
                "files": record.files,
                "mode": record.mode.title,
                "sourcePath": record.sourcePath,
            ]
            if let identifier = record.containerIdentifier { row["containerIdentifier"] = identifier }
            if let name = record.containerName { row["containerName"] = name }
            if !record.containerRelative.isEmpty { row["containerRelative"] = record.containerRelative }
            if let failures = record.failures { row["failures"] = failures }
            return row
        }
        return encode(["count": rows.count, "backups": rows])
    }

    @MainActor
    private static func backupPath(_ args: [String: Any]) async throws -> String {
        let path = try checkedPath(try requireString(args, "path"))
        let title = stringValue(args["title"]) ?? "助手备份 \(PathTool.name(of: path))"
        let rawMode = (stringValue(args["mode"]) ?? "userdata").lowercased()
        let mode: BackupMode = rawMode == "full" ? .full : .userData
        try await approve("创建备份", "来源：\(path)\n标题：\(title)\n模式：\(mode.title)",
                          confirmTitle: "备份", destructive: false)
        let request = BackupSupport.request(path: path, title: title)
        let token = CancelToken()
        let record = try await detached {
            try BackupEngine.shared.create(request: request, mode: mode, token: token) { _ in }
        }
        BackupStore.shared.add(record)
        return encode(["ok": true, "id": record.id, "name": record.name,
                       "bytes": record.bytes, "size": Format.bytes(record.bytes),
                       "files": record.files, "mode": mode.title])
    }

    @MainActor
    private static func restoreBackup(_ args: [String: Any]) async throws -> String {
        let identifier = try requireString(args, "id")
        guard let record = BackupStore.shared.records.first(where: { $0.id == identifier }) else {
            throw ToolError("找不到备份 id：\(identifier)")
        }
        guard let target = BackupSupport.restoreTarget(for: record) else {
            throw ToolError("找不到备份对应的目标容器，App 可能已卸载。")
        }
        try await approve("恢复备份",
                          "备份：\(record.name)（\(Format.bytes(record.bytes))）\n目标容器：\(target)\n恢复前会先创建目标目录快照；同名文件会被覆盖。",
                          confirmTitle: "恢复", destructive: true)
        let token = CancelToken()
        let report = try await detached {
            try BackupEngine.shared.restore(record: record,
                                            targetContainer: target,
                                            snapshot: true,
                                            token: token) { _ in }
        }
        if let snapshot = report.snapshot { BackupStore.shared.add(snapshot) }
        AppSizeStore.shared.invalidate(target)
        var payload: [String: Any] = [
            "ok": report.errors.isEmpty,
            "summary": report.summary,
            "files": report.files,
            "bytes": report.bytes,
            "skipped": report.skipped,
        ]
        if let snapshot = report.snapshot { payload["snapshot"] = snapshot.name }
        if !report.errors.isEmpty { payload["errors"] = report.errors }
        return encode(payload)
    }

    @MainActor
    private static func cleanupContainers(includeDaemons: Bool = false) -> [CleanupContainer] {
        var roots = [Roots.dataApplication, Roots.pluginKit]
        if includeDaemons { roots.append(Roots.internalDaemon) }
        return roots.flatMap { root in
            Catalog.shared.items(for: root.path).map { item in
                CleanupContainer(path: item.path,
                                 identifier: item.identifier,
                                 displayName: item.displayName)
            }
        }
    }

    private static func cleanupMode(_ args: [String: Any]) -> CleanupMode {
        (stringValue(args["mode"]) ?? "safe").lowercased() == "standard" ? .standard : .safe
    }

    @MainActor
    private static func cleanupScan(_ args: [String: Any]) async throws -> String {
        let mode = cleanupMode(args)
        let limit = max(1, min(100, intValue(args["limit"]) ?? 40))
        let containers = cleanupContainers()
        guard !containers.isEmpty else { throw ToolError("索引中没有可清理的容器，请先完成扫描。") }
        let plan = try await detached {
            CleanupEngine.shared.scan(mode: mode, containers: containers, token: CancelToken()) { _ in }
        }
        let rows: [[String: Any]] = plan.targets.prefix(limit).map { target in
            [
                "containerPath": target.containerPath,
                "name": displayName(target),
                "bundleID": target.identifier ?? "",
                "bytes": target.bytes,
                "size": Format.bytes(target.bytes),
                "files": target.files,
                "rules": target.rules.map { $0.title },
            ]
        }
        return encode([
            "mode": mode.title,
            "totalApps": plan.targets.count,
            "totalBytes": plan.totalBytes,
            "totalSize": Format.bytes(plan.totalBytes),
            "targets": rows,
            "truncated": plan.targets.count > rows.count,
        ])
    }

    @MainActor
    private static func cleanupApply(_ args: [String: Any]) async throws -> String {
        let mode = cleanupMode(args)
        let requested: [String] = (args["container_paths"] as? [Any] ?? []).compactMap { $0 as? String }
        guard !requested.isEmpty else { throw ToolError("container_paths 不能为空") }
        let wanted = Set(requested.map { PathTool.canonical($0) })
        let containers = cleanupContainers()
        let plan = try await detached {
            CleanupEngine.shared.scan(mode: mode, containers: containers, token: CancelToken()) { _ in }
        }
        let targets = plan.targets.filter { wanted.contains(PathTool.canonical($0.containerPath)) }
        guard !targets.isEmpty else { throw ToolError("没有匹配的可清理容器，请先 cleanup_scan。") }
        let bytes = targets.reduce(Int64(0)) { $0 + $1.bytes }
        let names = targets.prefix(8).map { displayName($0) }.joined(separator: "、")
        try await approve("清理缓存",
                          "App 数量：\(targets.count)（\(names)\(targets.count > 8 ? "…" : "")）\n预计释放：\(Format.bytes(bytes))\n只删除白名单缓存目录并重建目录，不含 Documents/App Group/系统容器。",
                          confirmTitle: "清理", destructive: true)
        let filtered = CleanupPlan(targets: targets,
                                   totalBytes: bytes,
                                   totalFiles: targets.reduce(0) { $0 + $1.files },
                                   scanned: plan.scanned,
                                   failed: plan.failed,
                                   date: Date())
        let report = try await detached {
            CleanupEngine.shared.clean(plan: filtered, token: CancelToken()) { _ in }
        }
        for path in report.cleaned { AppSizeStore.shared.invalidate(path) }
        return encode([
            "ok": report.failed.isEmpty,
            "cleaned": report.targets,
            "freed": report.freed,
            "freedSize": Format.bytes(report.freed),
            "failed": report.failed,
        ])
    }

    @MainActor
    private static func displayName(_ target: CleanupTarget) -> String {
        if let identifier = target.identifier,
           let name = AppNames.shared.name(for: identifier), !name.isEmpty {
            return name
        }
        return target.displayName
    }

    @MainActor
    private static func invalidateSize(for path: String) {
        if let container = BackupSupport.containerPath(for: path) {
            AppSizeStore.shared.invalidate(container)
        }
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

    private static func requireStringAllowEmpty(_ args: [String: Any], _ key: String) throws -> String {
        guard let value = args[key] as? String else { throw ToolError("缺少参数 \(key)") }
        return value
    }

    private static func checkedMutablePath(_ raw: String) throws -> String {
        let path = try checkedPath(raw)
        let roots = Roots.all.map { PathTool.canonical($0.path) } + [Roots.ownSandbox]
        guard !roots.contains(path) else { throw ToolError("不能直接操作根目录本身：\(path)") }
        return path
    }

    private static func preview(_ text: String, limit: Int = 600) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = trimmed.count > limit ? String(trimmed.prefix(limit)) + "…" : trimmed
        return "预览：\n" + visible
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
