import Darwin
import Foundation

enum HistoryImport {
    private static let archiveName = "imported-history"
    // Metadata travels with the directory in the exclusive rename; no sidecar or source path.
    private static let cutoffAttribute = "com.luma.history-import.cutoff-v1"
    private static let summaryName = "last_usage.json"
    private static let optionalNames = ["ledger.json", "quota_history.json"]
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private static let mib = 1024 * 1024

    private enum ImportError: LocalizedError {
        case source, base, duplicate, summary, invalidFile, write, date

        var errorDescription: String? {
            switch self {
            case .source: "无法安全打开所选统计目录。"
            case .base: "无法安全打开或创建 Luma 数据目录。"
            case .duplicate: "已存在历史统计归档，不会重复导入或覆盖。"
            case .summary: "所选目录没有可用的用量摘要（last_usage.json）。"
            case .invalidFile: "统计文件不安全、过大、正在更新或格式不兼容。"
            case .write: "无法保存历史统计归档，原有文件未被覆盖。"
            case .date: "导入时间无效。"
            }
        }
    }

    static func archive(in base: URL) -> URL {
        base.appendingPathComponent(archiveName, isDirectory: true)
    }

    static func prepareBase(_ base: URL) throws {
        let fd = openRoot(base, createLeaf: true)
        guard fd >= 0 else { throw ImportError.base }
        close(fd)
    }

    static func cutoff(in base: URL) -> Date? {
        let root = openRoot(base)
        guard root >= 0 else { return nil }
        defer { close(root) }
        let directory = openNamedDirectory(archiveName, in: root)
        guard directory >= 0 else { return nil }
        defer { close(directory) }
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = bytes.withUnsafeMutableBytes {
            fgetxattr(directory, cutoffAttribute, $0.baseAddress, $0.count, 0, 0)
        }
        guard count > 0, count <= bytes.count, let text = String(bytes: bytes.prefix(count), encoding: .utf8),
              let seconds = Double(text), seconds.isFinite else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func capture(from source: URL, into base: URL, now: Date = Date()) throws {
        var seconds = now.timeIntervalSince1970
        guard seconds.isFinite else { throw ImportError.date }
        let root = openRoot(base, createLeaf: true)
        guard root >= 0 else { throw ImportError.base }
        defer { close(root) }
        var existing = stat()
        if fstatat(root, archiveName, &existing, AT_SYMLINK_NOFOLLOW) == 0 { throw ImportError.duplicate }
        guard errno == ENOENT else { throw ImportError.base }

        let input = openRoot(source)
        guard input >= 0 else { throw ImportError.source }
        defer { close(input) }
        guard let summary = try? readFile(summaryName, in: input, limit: 32 * mib) else { throw ImportError.summary }
        let snapshot = LocalSnapshot.decode(summary.data)
        // A measured zero is usable; an empty range or a scan error alone is not.
        guard !snapshot.activeTools(now: now).isEmpty || Tool.registry.contains(where: { tool in
            Period.allCases.contains { snapshot.summary(tool, $0, visible: [tool]).knownTools > 0 }
        }) else { throw ImportError.summary }

        let stageName = ".\(archiveName)-\(UUID().uuidString)"
        guard mkdirat(root, stageName, 0o700) == 0 else { throw ImportError.write }
        var published = false
        defer { if !published { unlinkat(root, stageName, AT_REMOVEDIR) } }
        let stage = openNamedDirectory(stageName, in: root)
        guard stage >= 0 else { throw ImportError.write }
        defer { close(stage) }
        var shardNames: [String] = []
        defer { if !published { discardFiles(in: stage, shards: shardNames) } }
        guard fchmod(stage, 0o700) == 0 else { throw ImportError.write }

        // 已归档的汇总可能在导入开始后才写入。采用实际复制文件的时间上界。
        func includeInCutoff(_ file: ImportFile) {
            seconds = max(seconds, Double(file.modified.tv_sec) + Double(file.modified.tv_nsec) / 1_000_000_000)
        }
        try writeFile(summaryName, in: stage, file: summary)
        includeInCutoff(summary)
        for name in optionalNames {
            guard let file = try? readFile(name, in: input, limit: 64 * mib) else { continue }
            let status = name == "ledger.json" ? DailyLedger.decode(file.data).status : QuotaHistory.decode(file.data).status
            if status == "已读取" {
                try writeFile(name, in: stage, file: file)
                if name == "ledger.json" { includeInCutoff(file) }
            }
        }
        if let projects = readProjects(in: input) {
            shardNames = projects.files.map(\.name)
            let cache = try makeDirectory("cache", in: stage)
            defer { close(cache) }
            let shards = try makeDirectory("scan_cache.d", in: cache)
            defer { close(shards) }
            for file in projects.files { try writeFile(file.name, in: shards, file: file) }
            try writeFile("manifest.json", in: shards, file: projects.manifest)
        }

        let metadata = Data(String(seconds).utf8)
        guard metadata.withUnsafeBytes({
            fsetxattr(stage, cutoffAttribute, $0.baseAddress, $0.count, 0, XATTR_CREATE)
        }) == 0 else { throw ImportError.write }
        guard renameatx_np(root, stageName, root, archiveName, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST || errno == ENOTEMPTY { throw ImportError.duplicate }
            throw ImportError.write
        }
        published = true
    }

    private static func openRoot(_ url: URL, createLeaf: Bool = false) -> Int32 {
        let path = url.path
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              path.hasPrefix("/"), !path.utf8.contains(0) else { return -1 }
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.contains("."), !parts.contains(".."), !createLeaf || !parts.isEmpty else { return -1 }
        var fd = open("/", directoryFlags)
        guard fd >= 0 else { return -1 }
        for (index, part) in parts.enumerated() {
            var created = false
            if createLeaf && index == parts.count - 1 {
                created = mkdirat(fd, part, 0o700) == 0
                if !created && errno != EEXIST { close(fd); return -1 }
            }
            let next = openat(fd, part, directoryFlags)
            close(fd)
            guard next >= 0 else { return -1 }
            if created && fchmod(next, 0o700) != 0 { close(next); return -1 }
            fd = next
        }
        return fd
    }

    // APFS often looks up names case-insensitively. Match the actual entry name,
    // not just a successful lookup of an allowlisted spelling.
    private static func hasExactName(_ fd: Int32, _ name: String) -> Bool {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        guard buffer.withUnsafeMutableBytes({ fcntl(fd, F_GETPATH, $0.baseAddress!) }) == 0 else { return false }
        let path = buffer.prefix { $0 != 0 }
        guard let slash = path.lastIndex(of: 47) else { return false }
        return path.suffix(from: slash + 1).elementsEqual(name.utf8)
    }

    private static func openNamedDirectory(_ name: String, in parent: Int32) -> Int32 {
        let fd = openat(parent, name, directoryFlags)
        guard fd >= 0 else { return -1 }
        guard hasExactName(fd, name) else { close(fd); return -1 }
        return fd
    }

    private static func makeDirectory(_ name: String, in parent: Int32) throws -> Int32 {
        guard mkdirat(parent, name, 0o700) == 0 else { throw ImportError.write }
        let fd = openNamedDirectory(name, in: parent)
        guard fd >= 0 else { throw ImportError.write }
        return fd
    }

    private struct ImportFile {
        let name: String, data: Data, modified: timespec
    }

    private static func readFile(_ name: String, in directory: Int32, limit: Int) throws -> ImportFile {
        var named = stat(), before = stat(), after = stat()
        func eligible(_ value: stat) -> Bool {
            value.st_mode & S_IFMT == S_IFREG && value.st_nlink == 1 && value.st_size > 0 && value.st_size <= limit
        }
        func sameTime(_ a: timespec, _ b: timespec) -> Bool { a.tv_sec == b.tv_sec && a.tv_nsec == b.tv_nsec }
        func same(_ a: stat, _ b: stat) -> Bool {
            a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
                sameTime(a.st_mtimespec, b.st_mtimespec) && sameTime(a.st_ctimespec, b.st_ctimespec)
        }
        guard fstatat(directory, name, &named, AT_SYMLINK_NOFOLLOW) == 0, eligible(named) else { throw ImportError.invalidFile }
        // Nonblocking also covers a FIFO substituted between fstatat and openat.
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw ImportError.invalidFile }
        defer { close(fd) }
        guard fstat(fd, &before) == 0, eligible(before), same(named, before), hasExactName(fd, name) else { throw ImportError.invalidFile }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let data = try handle.read(upToCount: Int(before.st_size) + 1) ?? Data()
        guard data.count == before.st_size, fstat(fd, &after) == 0, eligible(after), same(before, after),
              fstatat(directory, name, &named, AT_SYMLINK_NOFOLLOW) == 0, eligible(named), same(before, named),
              hasExactName(fd, name) else { throw ImportError.invalidFile }
        return ImportFile(name: name, data: data, modified: before.st_mtimespec)
    }

    private static func writeFile(_ name: String, in directory: Int32, file: ImportFile) throws {
        let fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { throw ImportError.write }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: file.data)
            guard futimens(fd, [file.modified, file.modified]) == 0 else { throw ImportError.write }
            try handle.close()
        } catch { throw ImportError.write }
    }

    private static func discardFiles(in stage: Int32, shards: [String]) {
        let cache = openNamedDirectory("cache", in: stage)
        if cache >= 0 {
            let directory = openNamedDirectory("scan_cache.d", in: cache)
            if directory >= 0 {
                for name in shards + ["manifest.json"] { unlinkat(directory, name, 0) }
                close(directory)
            }
            unlinkat(cache, "scan_cache.d", AT_REMOVEDIR)
            close(cache)
        }
        unlinkat(stage, "cache", AT_REMOVEDIR)
        for name in [summaryName] + optionalNames { unlinkat(stage, name, 0) }
    }

    private enum Shards: Codable {
        case direct(String), buckets([String])

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let name = try? value.decode(String.self) { self = .direct(name) }
            else { self = .buckets(try value.decode([String].self)) }
        }

        func encode(to encoder: Encoder) throws {
            var value = encoder.singleValueContainer()
            switch self {
            case .direct(let name): try value.encode(name)
            case .buckets(let names): try value.encode(names)
            }
        }
    }

    private struct Manifest: Codable {
        private enum CodingKeys: String, CodingKey { case format, shards }
        private enum Provider: String, CodingKey, CaseIterable { case claude, codex }
        let format: Int
        let shards: [String: Shards]

        init(shards: [String: Shards]) { self.format = 1; self.shards = shards }

        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: CodingKeys.self)
            if root.contains(.format), try root.decode(Int.self, forKey: .format) != 1 { throw ImportError.invalidFile }
            let providers = try root.nestedContainer(keyedBy: Provider.self, forKey: .shards)
            self.init(shards: Provider.allCases.reduce(into: [:]) { result, provider in
                result[provider.rawValue] = try? providers.decode(Shards.self, forKey: provider)
            })
        }
    }

    // Samples.swift keeps the cache wire types private. Check the record and
    // tuple shapes here, without asking the runtime reader to reopen the source.
    private struct ProjectEntry: Decodable, Equatable {
        let proj: String?
        let days: [String: ProjectDay]?
    }

    private struct ProjectCounters: Decodable, Equatable {
        let `in`, out, cr, cw, reason: Int?
    }

    private struct ProjectDay: Decodable, Equatable {
        let counts: ProjectCounters
        let cost: Double?
        let models: [String: ProjectCounters]?
        private enum CodingKeys: String, CodingKey { case cost, models }

        init(from decoder: Decoder) throws {
            counts = try ProjectCounters(from: decoder)
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            cost = try fields.decodeIfPresent(Double.self, forKey: .cost)
            models = try fields.decodeIfPresent([String: ProjectCounters].self, forKey: .models)
        }
    }

    private struct Bucket: Decodable {
        let items: [Item]
        struct Item: Decodable {
            let position: Int, key: String, entry: ProjectEntry

            init(from decoder: Decoder) throws {
                var tuple = try decoder.unkeyedContainer()
                position = try tuple.decode(Int.self)
                key = try tuple.decode(String.self)
                entry = try tuple.decode(ProjectEntry.self)
                guard position >= 0, !key.isEmpty, tuple.isAtEnd else { throw ImportError.invalidFile }
            }
        }
    }

    private static func safeName(_ name: String, tool: String) -> Bool {
        name.hasPrefix(tool + ".") && name.hasSuffix(".json") && !name.contains("..") &&
            name.utf8.count <= 255 && name.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
            }
    }

    private static func readProjects(in root: Int32) -> (files: [ImportFile], manifest: ImportFile)? {
        let cache = openNamedDirectory("cache", in: root)
        guard cache >= 0 else { return nil }
        defer { close(cache) }
        let directory = openNamedDirectory("scan_cache.d", in: cache)
        guard directory >= 0 else { return nil }
        defer { close(directory) }
        let decoder = JSONDecoder()
        guard let original = try? readFile("manifest.json", in: directory, limit: mib),
              let manifest = try? decoder.decode(Manifest.self, from: original.data) else { return nil }
        var remaining = 256 * mib
        var approved: [String: Shards] = [:]
        var files: [ImportFile] = []
        for (tool, shards) in manifest.shards.sorted(by: { $0.key < $1.key }) {
            func readShard(_ name: String) throws -> ImportFile {
                guard safeName(name, tool: tool) else { throw ImportError.invalidFile }
                let file = try readFile(name, in: directory, limit: remaining)
                remaining -= file.data.count
                return file
            }
            do {
                switch shards {
                case .direct(let name):
                    let file = try readShard(name)
                    _ = try decoder.decode([String: ProjectEntry].self, from: file.data)
                    files.append(file)
                    approved[tool] = shards
                case .buckets(let names):
                    guard !names.isEmpty, names.count <= 4096, names.allSatisfy({ safeName($0, tool: tool) }) else { continue }
                    var seen = Set<String>(), group: [ImportFile] = []
                    var byKey: [String: Bucket.Item] = [:]
                    for name in names where seen.insert(name).inserted {
                        let file = try readShard(name)
                        for item in try decoder.decode(Bucket.self, from: file.data).items {
                            if let previous = byKey[item.key] {
                                if previous.position == item.position {
                                    guard previous.entry == item.entry else { throw ImportError.invalidFile }
                                    continue
                                }
                                if previous.position > item.position { continue }
                            }
                            byKey[item.key] = item
                        }
                        group.append(file)
                    }
                    files.append(contentsOf: group)
                    approved[tool] = .buckets(group.map(\.name))
                }
            } catch {
                // Incomplete bucket sets are unsafe to treat as partial statistics.
                continue
            }
        }
        guard !approved.isEmpty, let latest = try? readFile("manifest.json", in: directory, limit: mib),
              latest.data == original.data,
              let filtered = try? JSONEncoder().encode(Manifest(shards: approved)) else { return nil }
        return (files, ImportFile(name: original.name, data: filtered, modified: original.modified))
    }

    static func selfCheck() {
        let fm = FileManager.default
        // Only the OS-provided test temp directory may be canonicalized (macOS /var is a symlink).
        guard let tempPath = realpath(fm.temporaryDirectory.path, nil) else { preconditionFailure("无法打开测试临时目录") }
        let temp = URL(fileURLWithPath: String(cString: tempPath), isDirectory: true)
        free(tempPath)
        let root = temp.appendingPathComponent("luma-import-test-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("source", isDirectory: true)
        let base = root.appendingPathComponent("base", isDirectory: true)
        let selected = Date(timeIntervalSince1970: 1_765_000_000.25)
        let modified = selected.addingTimeInterval(-90_000)
        let day = ReportRange(.today, now: modified).key(modified)
        let usage = #"{"claude":{"q7":25,"ranges":{"today":{"in":100,"out":200,"cr":0,"cw":0}}}}"#
        let entry = """
            {"proj":"/fixture/project","days":{"\(day)":{"in":500}}}
            """
        func write(_ text: String, to url: URL) throws {
            try Data(text.utf8).write(to: url)
            try fm.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        func names(_ directory: URL) throws -> Set<String> { Set(try fm.contentsOfDirectory(atPath: directory.path)) }
        func rejects(_ expected: ImportError, _ action: () throws -> Void) {
            do { try action(); preconditionFailure("应拒绝操作：\(expected)") }
            catch let error as ImportError { precondition(error == expected) }
            catch { preconditionFailure("意外错误：\(error)") }
        }
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: root) }
            let cache = source.appendingPathComponent("cache/scan_cache.d", isDirectory: true)
            try fm.createDirectory(at: cache, withIntermediateDirectories: true)
            let lastUsage = source.appendingPathComponent(summaryName)
            try write(usage, to: lastUsage)
            try write("""
                {"tools":{"claude":{"\(day)":{"in":300,"out":400,"cr":0,"cw":0}}}}
                """, to: source.appendingPathComponent("ledger.json"))
            try write("""
                {"points":[{"timestamp":\(modified.timeIntervalSince1970),"claudeWeekRemaining":75}]}
                """, to: source.appendingPathComponent("quota_history.json"))
            let manifest = cache.appendingPathComponent("manifest.json")
            let manifestText = #"{"format":1,"meta":{"unused":"/fixture/source"},"shards":{"claude":["claude.a.json","claude.a.json"],"codex":"codex.a.json","grok":"grok.a.json"}}"#
            try write(manifestText, to: manifest)
            try write("""
                {"items":[[0,"session",\(entry)]]}
                """, to: cache.appendingPathComponent("claude.a.json"))
            try write("{\"session\":\(entry)}", to: cache.appendingPathComponent("codex.a.json"))
            for url in ["credentials.json", "config.json", "session.jsonl"].map({ source.appendingPathComponent($0) }) +
                ["claude.unused.json", "grok.a.json"].map({ cache.appendingPathComponent($0) }) {
                try write("synthetic ignored file", to: url)
            }
            try prepareBase(base)
            let baseMode = try fm.attributesOfItem(atPath: base.path)[.posixPermissions] as? Int
            precondition(baseMode == 0o700 && cutoff(in: base) == nil)
            try capture(from: source, into: base, now: selected)
            let saved = archive(in: base)
            let savedCache = saved.appendingPathComponent("cache/scan_cache.d")
            precondition(try! names(base) == [archiveName])
            precondition(try! names(saved) == Set([summaryName, "cache"] + optionalNames))
            precondition(try! names(savedCache) == ["manifest.json", "claude.a.json", "codex.a.json"])
            let filtered = try JSONSerialization.jsonObject(with: Data(contentsOf: savedCache.appendingPathComponent("manifest.json"))) as? [String: Any]
            precondition(filtered?.count == 2 && (filtered?["shards"] as? [String: Any])?["claude"] as? [String] == ["claude.a.json"])
            precondition(try! Data(contentsOf: lastUsage) == Data(usage.utf8))
            precondition(try! Data(contentsOf: manifest) == Data(manifestText.utf8))
            precondition(try! fm.attributesOfItem(atPath: lastUsage.path)[.modificationDate] as? Date == modified)
            rejects(.duplicate) { try capture(from: source, into: base, now: selected.addingTimeInterval(100)) }
            try fm.removeItem(at: source)
            let snapshot = LocalSnapshot.read(directory: saved)
            precondition(cutoff(in: base) == selected && snapshot.modified == modified)
            precondition(snapshot.quota(.claude)?.primary?.window.remaining == 0.75)
            precondition(snapshot.ledger.days(.claude, range: ReportRange(.today, now: modified), visible: [.claude]).first?.tokens == 0.0007)
            precondition(snapshot.history.samples(.claudeWeek).first?.remaining == 0.75 && snapshot.projects.recordCount == 2)

            let other = root.appendingPathComponent("other", isDirectory: true)
            try fm.createDirectory(at: source, withIntermediateDirectories: false)
            let link = root.appendingPathComponent("link")
            try fm.createSymbolicLink(at: link, withDestinationURL: source)
            rejects(.base) { try prepareBase(link) }
            rejects(.base) { try prepareBase(link.appendingPathComponent("child")) }
            rejects(.source) { try capture(from: link, into: other, now: selected) }
            let wrongCase = source.appendingPathComponent("Last_usage.json")
            try write(usage, to: wrongCase)
            rejects(.summary) { try capture(from: source, into: other, now: selected) }
            try fm.removeItem(at: wrongCase)
            let target = root.appendingPathComponent("target.json")
            try write(usage, to: target)
            try fm.createSymbolicLink(at: lastUsage, withDestinationURL: target)
            rejects(.summary) { try capture(from: source, into: other, now: selected) }
            try fm.removeItem(at: lastUsage)
            precondition(mkfifo(lastUsage.path, 0o600) == 0)
            rejects(.summary) { try capture(from: source, into: other, now: selected) }
            try fm.removeItem(at: lastUsage)
            try write("{broken", to: lastUsage)
            rejects(.base) { try prepareBase(lastUsage) }
            rejects(.summary) { try capture(from: source, into: other, now: selected) }
            try write(#"{"claude":{"ranges":{"today":{}}}}"#, to: lastUsage)
            rejects(.summary) { try capture(from: source, into: other, now: selected) }
            precondition(cutoff(in: other) == nil && (try! names(other)).isEmpty)
            try write(usage, to: lastUsage)
            try write("[]", to: source.appendingPathComponent("quota_history.json"))
            try fm.createDirectory(at: cache, withIntermediateDirectories: true)
            try write(#"{"shards":{"claude":"claude.link.json","codex":"codex.bad.json"}}"#, to: manifest)
            try fm.createSymbolicLink(at: cache.appendingPathComponent("claude.link.json"), withDestinationURL: target)
            try write(#"{"entry":false}"#, to: cache.appendingPathComponent("codex.bad.json"))
            try capture(from: source, into: other, now: selected)
            precondition(try! names(archive(in: other)) == [summaryName])
        } catch { preconditionFailure("合成历史导入测试失败：\(error)") }
        print("PASS: 历史导入白名单、原文件与修改时间保留、离线归档、禁止重复与不安全输入")
    }
}
