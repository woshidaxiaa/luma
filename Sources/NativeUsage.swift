import CryptoKit
import Darwin
import Foundation

/// Local token accounting and Codex log quota observations. The caller supplies an existing,
/// trusted, user-private store directory and serializes collectors for it. Keep one store per source home.
struct NativeUsage: Codable, Sendable {
    struct Event: Codable, Sendable, Equatable {
        let tool: String
        let date: Date
        let model: String?
        let input: Int             // Excludes cache reads and writes.
        let output: Int            // Includes reasoning, when reported.
        let cacheRead: Int
        let cacheWrite: Int
        let reasoning: Int?
        var usd: Double? = nil
        var credits: Double? = nil
    }

    struct QuotaSample: Sendable, Equatable {
        let date: Date             // Log event time, not a live refresh time.
        let windowMinutes: Int
        let usedPercent: Double
        let reset: Date?
    }

    private(set) var events: [String: Event]
    private(set) var unavailableTools: Set<String> = []
    private(set) var backfillPending = false
    private let ledger: Ledger
    static let toolIDs = Set(Source.allCases.map(\.rawValue))

    /// All windows from the latest accepted Codex log observation, ordered by duration.
    /// No history or fallback windows. Empty means missing or ambiguous; a missing window is unknown.
    /// This does not identify the currently signed-in account or assess freshness.
    var codexQuotaSamples: [QuotaSample] {
        guard let snapshot = ledger.codexQuota else { return [] }
        return snapshot.windows.map { window in
            QuotaSample(date: snapshot.date, windowMinutes: window.windowMinutes,
                        usedPercent: window.usedPercent,
                        reset: window.resetEpoch.map { Date(timeIntervalSince1970: Double($0)) })
        }
    }

    /// Missing store means no history. An unreadable or invalid store is not reset.
    static func read(in directory: URL) throws -> Self {
        let fd = try storeDirectory(directory)
        defer { Darwin.close(fd) }
        return Self(try load(fd))
    }

    /// Imports events and quota observations dated in [since, now]; previously imported token history is not pruned.
    /// A wider lower bound can backfill sources that are still on disk. This is blocking I/O.
    static func collect(in directory: URL, home: URL, since: Date?, coveredTools: Set<String>? = nil, now: Date = Date()) throws -> Self {
        let fd = try storeDirectory(directory)
        defer { Darwin.close(fd) }
        let old = try load(fd)
        var scan = Scanner(ledger: old, since: since, coveredTools: coveredTools, now: now)
        try scan.run(home)
        if scan.ledger != old { try save(scan.ledger, to: fd) }
        var result = Self(scan.ledger)
        result.unavailableTools = scan.unavailableTools
        result.backfillPending = scan.backfillPending
        return result
    }

    private init(_ ledger: Ledger) {
        self.ledger = ledger
        events = ledger.visibleEvents()
    }

    init(from decoder: any Decoder) throws { self.init(try Ledger(from: decoder)) }
    func encode(to encoder: any Encoder) throws { try ledger.encode(to: encoder) }

    private enum Failure: LocalizedError {
        case directory, storeRead, storeWrite, source, limit(String), check(String)

        var errorDescription: String? {
            switch self {
            case .directory: "本地用量存储目录不可用。"
            case .storeRead: "无法读取本地用量存储：文件损坏、权限不安全或不可读。"
            case .storeWrite: "无法原子保存本地用量，旧数据未被替换。"
            case .source: "无法读取本地会话日志；本次采集未保存。"
            case .limit(let what): "本地用量采集超出上限（\(what)）；本次采集未保存。"
            case .check(let what): "本地用量自检失败：\(what)"
            }
        }
    }

    private static let storeName = "native-usage-v1.json"
    private static let storeLimit = 64 * 1024 * 1024
    private static let chunkSize = 64 * 1024
    private static let lineLimit = 8 * 1024 * 1024
    private static let fileLimit: Int64 = 1024 * 1024 * 1024
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private static let streamFlags = O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC

    private static func storeDirectory(_ url: URL) throws -> Int32 {
        guard url.isFileURL else { throw Failure.directory }
        let fd = Darwin.open(url.path, directoryFlags)
        guard fd >= 0 else { throw Failure.directory }
        return fd
    }

    private static func load(_ directory: Int32) throws -> Ledger {
        let fd = openat(directory, storeName, streamFlags)
        if fd < 0, errno == ENOENT { return Ledger() }
        guard fd >= 0 else { throw Failure.storeRead }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, isType(info, S_IFREG), info.st_uid == geteuid(),
              info.st_mode & 0o777 == 0o600, info.st_nlink == 1 else { throw Failure.storeRead }
        guard info.st_size <= storeLimit else { throw Failure.limit("存储文件 64 MiB") }
        var data = Data()
        while true {
            let part = try bytes(fd, at: Int64(data.count), count: min(chunkSize, storeLimit + 1 - data.count), error: .storeRead)
            if part.isEmpty { break }
            data.append(part)
            guard data.count <= storeLimit else { throw Failure.limit("存储文件 64 MiB") }
        }
        guard let ledger = try? JSONDecoder().decode(Ledger.self, from: data), ledger.isValid else {
            throw Failure.storeRead
        }
        return ledger
    }

    private static func save(_ ledger: Ledger, to directory: Int32) throws {
        guard let data = try? JSONEncoder().encode(ledger) else { throw Failure.storeWrite }
        guard data.count <= storeLimit else { throw Failure.limit("存储文件 64 MiB") }
        let temporary = ".native-usage-\(UUID().uuidString).tmp"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.storeWrite }
        defer { unlinkat(directory, temporary, 0) }
        var closed = false
        defer { if !closed { Darwin.close(fd) } }
        guard fchmod(fd, 0o600) == 0 else { throw Failure.storeWrite }
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { throw Failure.storeWrite }
                offset += written
            }
        }
        guard fsync(fd) == 0 else { throw Failure.storeWrite }
        let result = Darwin.close(fd)
        closed = true
        guard result == 0, renameat(directory, temporary, directory, storeName) == 0 else { throw Failure.storeWrite }
    }

    private static func isType(_ info: stat, _ kind: mode_t) -> Bool {
        (info.st_mode & S_IFMT) == kind
    }

    private static func bytes(_ fd: Int32, at offset: Int64, count: Int, error: Failure = .source) throws -> Data {
        var data = Data(count: count)
        let n = data.withUnsafeMutableBytes { buffer -> Int in
            while true {
                let result = pread(fd, buffer.baseAddress, count, offset)
                if result >= 0 || errno != EINTR { return result }
            }
        }
        guard n >= 0 else { throw error }
        data.removeLast(count - n)
        return data
    }

    // Never serialize source names, paths, raw IDs or log content.
    private static func digest(_ parts: String...) -> String {
        digest(Data(parts.joined(separator: "\0").utf8))
    }

    private static func digest(_ bytes: Data) -> String {
        Data(SHA256.hash(data: bytes)).base64EncodedString()
    }

    private static func id(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 256,
              value.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return value
    }

    private static func model(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 96 else { return nil }
        let components = value.lowercased().split(separator: "/", omittingEmptySubsequences: false)
        guard let leaf = components.last, !leaf.isEmpty,
              components.count == 1 || (components.count == 2 &&
                ["anthropic", "openai", "google", "deepseek", "qwen", "alibaba", "tencent", "meta", "minimax", "z-ai", "moonshotai", "stepfun"].contains(String(components[0]))),
              leaf.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) ||
                [32, 45, 46, 95].contains($0) }), !leaf.contains("..") else { return nil }
        let name = leaf.replacingOccurrences(of: " ", with: "-")
        let families = ["claude-", "gpt-", "chatgpt-", "codex-", "o1-", "o3-", "o4-", "gemini-",
                        "deepseek-", "qwen-", "qwen2", "qwen3", "llama-", "mistral-", "grok-", "hunyuan-",
                        "hy3-", "hy4-", "step-", "minimax-", "muse-", "glm-", "kimi-"]
        return families.contains(where: { name.hasPrefix($0) }) ||
            ["codex", "o1", "o3", "o4", "hy3", "hy4", "qwen", "auto"].contains(name) ? value : nil
    }

    private struct QuotaWindow: Codable, Sendable, Equatable {
        let windowMinutes: Int
        let usedPercent: Double
        let resetEpoch: Int64?

        enum CodingKeys: String, CodingKey {
            case windowMinutes = "window_minutes", usedPercent = "used_percent", resetEpoch = "resets_at"
        }

        var isValid: Bool {
            (windowMinutes == 300 || windowMinutes == 10_080) && (0...100).contains(usedPercent)
                && (resetEpoch.map { (1...253_402_300_799).contains($0) } ?? true) // Unix seconds through year 9999.
        }
    }

    private struct CodexQuotaSnapshot: Codable, Sendable, Equatable {
        let date: Date
        let windows: [QuotaWindow] // Empty persists a same-timestamp conflict across scans.

        var isValid: Bool {
            date.timeIntervalSinceReferenceDate.isFinite && windows.count <= 2 && windows.allSatisfy(\.isValid)
                && (windows.count != 2 || windows[0].windowMinutes < windows[1].windowMinutes)
        }
    }

    private struct Ledger: Codable, Sendable, Equatable {
        var records: [String: Record] = [:]
        var cursors: [String: Cursor] = [:]
        var codexQuota: CodexQuotaSnapshot? = nil

        mutating func observe(_ snapshot: CodexQuotaSnapshot) {
            if let old = codexQuota, old.date >= snapshot.date {
                // Never pick a winner by directory order, and never stitch windows between rows.
                if old.date == snapshot.date, old.windows != snapshot.windows, !old.windows.isEmpty {
                    codexQuota = CodexQuotaSnapshot(date: old.date, windows: [])
                }
                return
            }
            codexQuota = snapshot
        }

        var isValid: Bool {
            (codexQuota?.isValid ?? true) && records.count <= 150_000 && cursors.count <= 100_000 && records.values.allSatisfy {
                let e = $0.event
                return [e.input, e.output, e.cacheRead, e.cacheWrite, e.reasoning ?? 0].allSatisfy(validCounter)
                    && (e.reasoning ?? 0) <= e.output && model(e.model) == e.model
                    && (e.usd.map { $0.isFinite && $0 > 0 } ?? true)
                    && (e.credits.map { $0.isFinite && $0 > 0 } ?? true)
                    && toolIDs.contains(e.tool) && (e.tool == "codex") == ($0.link != nil)
            } && cursors.values.allSatisfy { cursor in
                guard (0...fileLimit).contains(cursor.offset), model(cursor.context.model) == cursor.context.model
                else { return false }
                guard let counts = cursor.context.total else { return true }
                return [counts.input, counts.output, counts.cache, counts.reasoning ?? 0].allSatisfy(validCounter)
                    && counts.cache <= counts.input && (counts.reasoning ?? 0) <= counts.output
            }
        }

        func visibleEvents() -> [String: Event] {
            var events = records.mapValues(\.event)
            // Prefer modern IDs. Match one-for-one, first by session and cumulative
            // counters, then by equal timestamp and delta when a total is unavailable.
            var exact: [String: Int] = [:]
            var fallback: [String: (withTotal: Int, withoutTotal: Int)] = [:]
            var modern: [Link] = []
            var legacy: [(key: String, link: Link)] = []
            for (key, record) in records {
                guard let link = record.link else { continue }
                if link.modern {
                    if let slot = link.exact { exact[slot, default: 0] += 1 }
                    modern.append(link)
                } else {
                    legacy.append((key, link))
                }
            }
            legacy.sort { $0.key < $1.key }
            var paired: [String: Int] = [:]
            legacy.removeAll { key, link in
                guard let slot = link.exact, let count = exact[slot], count > 0 else { return false }
                exact[slot] = count - 1
                paired[slot, default: 0] += 1
                events.removeValue(forKey: key)
                return true
            }
            for link in modern {
                if let slot = link.exact, let count = paired[slot], count > 0 {
                    paired[slot] = count - 1
                } else if link.exact != nil {
                    fallback[link.atTime, default: (0, 0)].withTotal += 1
                } else {
                    fallback[link.atTime, default: (0, 0)].withoutTotal += 1
                }
            }
            // Legacy rows with totals can only use modern rows without totals here.
            for needsMissingTotal in [true, false] {
                for (key, link) in legacy where (link.exact != nil) == needsMissingTotal {
                    guard var count = fallback[link.atTime] else { continue }
                    if !needsMissingTotal, count.withTotal > 0 { count.withTotal -= 1 }
                    else if count.withoutTotal > 0 { count.withoutTotal -= 1 }
                    else { continue }
                    fallback[link.atTime] = count
                    events.removeValue(forKey: key)
                }
            }
            return events
        }
    }

    private struct Record: Codable, Sendable, Equatable {
        let event: Event
        var link: Link? = nil
    }

    private struct Link: Codable, Sendable, Equatable {
        let modern: Bool
        let exact: String?
        let atTime: String

        init(modern: Bool, session: String, date: Date, delta: Counts, total: Counts?) {
            self.modern = modern
            exact = total.map { digest(session, $0.signature, delta.signature) }
            atTime = digest(session, String(date.timeIntervalSinceReferenceDate), delta.signature)
        }
    }

    private struct Stamp: Codable, Sendable, Equatable {
        let size: Int64
        let mtime: Int
        let mtimeNS: Int
        let ctime: Int
        let ctimeNS: Int

        init(_ info: stat) {
            size = info.st_size
            mtime = info.st_mtimespec.tv_sec
            mtimeNS = info.st_mtimespec.tv_nsec
            ctime = info.st_ctimespec.tv_sec
            ctimeNS = info.st_ctimespec.tv_nsec
        }
    }

    private struct Cursor: Codable, Sendable, Equatable {
        var offset: Int64 = 0
        var anchor: String? = nil
        var fallback: String? = nil
        var stamp: Stamp? = nil
        var since: Date? = nil
        var retryAfter: Date? = nil
        var codexQuotaScanned: Bool? = nil
        var hadOverlongLine: Bool? = nil
        var context = Context()
    }

    private struct Context: Codable, Sendable, Equatable {
        var session: String? = nil
        var model: String? = nil
        var nonMainQuotaScope: Bool? = nil
        var total: Counts? = nil
        var totalDate: Date? = nil
    }

    private struct Counts: Codable, Sendable, Equatable {
        let input: Int
        let output: Int
        let cache: Int
        let reasoning: Int?

        var signature: String { "\(input),\(output),\(cache),\(reasoning ?? 0)" }
        var hasUsage: Bool { input > 0 || output > 0 }

        func minus(_ other: Self) -> Self? {
            let i = input - other.input, o = output - other.output, c = cache - other.cache
            let r = (reasoning ?? 0) - (other.reasoning ?? 0)
            guard i >= 0, o >= 0, c >= 0, r >= 0 else { return nil }
            return Self(input: i, output: o, cache: c, reasoning: reasoning == nil ? nil : r)
        }

        func event(_ date: Date, _ model: String?) -> Event {
            let read = min(input, cache)
            return Event(tool: "codex", date: date, model: model, input: input - read, output: output,
                         cacheRead: read, cacheWrite: 0, reasoning: reasoning.map { min(output, $0) })
        }
    }

    // Narrow JSONL projections: unlisted keys (content, cwd, etc.) are not decoded.
    private struct Header: Decodable { let type: String }
    private struct ClaudeRow: Decodable {
        struct Message: Decodable {
            let id: String?
            let model: String?
            let usage: Usage
        }
        let timestamp: String
        let uuid: String?
        let requestId: String?
        let sessionId: String?
        let message: Message
    }
    private struct PiRow: Decodable {
        struct Message: Decodable {
            struct Usage: Decodable {
                struct Cost: Decodable { let total: Double? }
                let input, output, cacheRead, cacheWrite: Int
                let reasoning, reasoningTokens, reason: Int?
                let cost: Cost?

                private enum CodingKeys: String, CodingKey { case input, output, cacheRead, cacheWrite, reasoning, reasoningTokens, reason, cost }
                init(from decoder: Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    input = try fields.decode(Int.self, forKey: .input)
                    output = try fields.decode(Int.self, forKey: .output)
                    cacheRead = try fields.decode(Int.self, forKey: .cacheRead)
                    cacheWrite = try fields.decode(Int.self, forKey: .cacheWrite)
                    reasoning = try fields.decodeIfPresent(Int.self, forKey: .reasoning)
                    reasoningTokens = try fields.decodeIfPresent(Int.self, forKey: .reasoningTokens)
                    reason = try fields.decodeIfPresent(Int.self, forKey: .reason)
                    cost = try? fields.decodeIfPresent(Cost.self, forKey: .cost)
                }
            }
            let role: String
            let model, id, responseId: String?
            let timestamp: LogDate?
            let usage: Usage?
        }
        let id, modelId: String?
        let timestamp: LogDate?
        let message: Message?
    }

    private enum LogDate: Decodable {
        case iso(String), epoch(Double)
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let seconds = try? value.decode(Double.self) { self = .epoch(seconds) }
            else { self = .iso(try value.decode(String.self)) }
        }
    }

    private struct BuddyRow: Decodable {
        struct Usage: Decodable {
            let input, output, cacheRead, cacheWrite, total: Int?
            let credits: Double?

            private struct Field: CodingKey {
                let stringValue: String
                var intValue: Int? { nil }
                init(stringValue: String) { self.stringValue = stringValue }
                init?(intValue: Int) { return nil }
            }
            private struct CacheDetail: Decodable {
                let cached_tokens, cachedTokens: Int?
                var count: Int? {
                    (cached_tokens ?? cachedTokens).flatMap { validCounter($0) ? $0 : nil }
                }
            }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: Field.self)
                func count(_ keys: String...) -> Int? {
                    for key in keys.map(Field.init(stringValue:)) {
                        let amount = (try? fields.decode(Int.self, forKey: key))
                            ?? (try? fields.decode(String.self, forKey: key)).flatMap(Int.init)
                        if let amount, validCounter(amount) { return amount }
                    }
                    return nil
                }
                input = count("input_tokens", "inputTokens", "input", "prompt_tokens")
                output = count("output_tokens", "outputTokens", "output", "completion_tokens")
                total = count("total_tokens", "totalTokens", "total")
                let direct = count("cache_read_input_tokens", "cacheReadInputTokens", "cache_read", "cacheRead",
                                   "cached_tokens", "cachedTokens", "prompt_cache_hit_tokens")
                let details = ["inputTokensDetails", "input_tokens_details", "prompt_tokens_details"].compactMap { name -> Int? in
                    let key = Field(stringValue: name)
                    if let detail = try? fields.decode(CacheDetail.self, forKey: key) { return detail.count }
                    if let rows = try? fields.decode([CacheDetail].self, forKey: key), rows.count <= 1000 {
                        let value = rows.compactMap(\.count).reduce(0, +)
                        return validCounter(value) ? value : nil
                    }
                    return nil
                }
                cacheRead = (details + [direct].compactMap { $0 }).max()
                cacheWrite = count("cache_creation_input_tokens", "cacheCreationInputTokens", "cache_write_input_tokens",
                                   "cacheWriteInputTokens", "prompt_cache_write_tokens", "cache_write", "cacheWrite")
                credits = ["credits", "credit"].compactMap { name -> Double? in
                    let key = Field(stringValue: name)
                    let amount = (try? fields.decode(Double.self, forKey: key))
                        ?? (try? fields.decode(String.self, forKey: key)).flatMap(Double.init)
                    return amount.flatMap { $0.isFinite && $0 > 0 && $0 <= 1_000_000_000 ? $0 : nil }
                }.max()
            }
        }
        struct Provider: Decodable {
            let messageId, requestModelId, requestModelName, model: String?
            let usage, rawUsage: Usage?
        }
        struct Message: Decodable {
            let role, model: String?
            let timestamp: LogDate?
            let providerData: Provider?
            let usage: Usage?
        }
        let type, role, id, sessionId, model: String?
        let timestamp: LogDate?
        let providerData: Provider?
        let message: Message?
    }

    private struct QwenRequest: Decodable {
        let schemaVersion: Int
        let id, sessionId: String
        let model: String?
        let timestamp: LogDate
        let inputTokens, outputTokens, cachedTokens, thoughtsTokens: Int?
    }

    private struct CommandRow: Decodable {
        struct Usage: Decodable {
            let inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens: Int?
            let costUsd: Double?
            private enum CodingKeys: String, CodingKey { case inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens, costUsd }
            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                inputTokens = try fields.decodeIfPresent(Int.self, forKey: .inputTokens)
                outputTokens = try fields.decodeIfPresent(Int.self, forKey: .outputTokens)
                cacheReadTokens = try fields.decodeIfPresent(Int.self, forKey: .cacheReadTokens)
                cacheWriteTokens = try fields.decodeIfPresent(Int.self, forKey: .cacheWriteTokens)
                costUsd = try? fields.decodeIfPresent(Double.self, forKey: .costUsd)
            }
        }
        struct Message: Decodable {
            let role, id, model: String?
            let timestamp: LogDate?
            let usage: Usage?
        }
        let type, role, id, messageId, sessionId, session_id, model: String?
        let timestamp: LogDate?
        let message: Message?
        let usage: Usage?
    }
    private struct CodexRow: Decodable {
        struct Payload: Decodable {
            struct Info: Decodable {
                let total_token_usage: Usage?
                let last_token_usage: Usage?
            }
            let type: String?
            let id: String?
            let session_id: String?
            let thread_id: String?
            let response_id: String?
            let model: String?
            let info: Info?
            let usage: Usage?
            let thread_token_usage: Usage?
        }
        let timestamp: String?
        let payload: Payload
    }
    // Read independently of token counters so either projection can survive malformed fields in the other.
    private struct CodexQuotaRow: Decodable {
        private enum Key: String, CodingKey {
            case timestamp, payload, type, rate_limits, limit_id, limit_name, primary, secondary
            case model_provider, account_id
        }

        let timestamp: String?
        let allowsMainQuota: Bool
        let windows: [QuotaWindow]

        init(from decoder: any Decoder) throws {
            let row = try decoder.container(keyedBy: Key.self)
            let payload = try row.nestedContainer(keyedBy: Key.self, forKey: .payload)
            timestamp = try? row.decode(String.self, forKey: .timestamp)
            allowsMainQuota = try Self.mainScope(row) && Self.mainScope(payload)
            guard allowsMainQuota, try payload.decodeIfPresent(String.self, forKey: .type) == "token_count",
                  let limits = try? payload.nestedContainer(keyedBy: Key.self, forKey: .rate_limits),
                  try Self.mainScope(limits), try limits.decodeIfPresent(String.self, forKey: .limit_id) == "codex",
                  try limits.decodeIfPresent(String.self, forKey: .limit_name) == nil else {
                windows = []
                return
            }
            // IDs are required even for the legacy two-window layout: the shape alone cannot identify the bucket.
            windows = try [limits.decodeIfPresent(QuotaWindow.self, forKey: .primary),
                           limits.decodeIfPresent(QuotaWindow.self, forKey: .secondary)]
                .compactMap { $0 }.sorted { $0.windowMinutes < $1.windowMinutes }
        }

        private static func mainScope(_ fields: KeyedDecodingContainer<Key>) throws -> Bool {
            // An explicit account scope cannot be matched to the active account here. Don't decode or store the ID.
            if fields.contains(.account_id), try !fields.decodeNil(forKey: .account_id) { return false }
            return try fields.decodeIfPresent(String.self, forKey: .model_provider).map { $0 == "openai" } ?? true
        }
    }

    private static func validCounter(_ value: Int) -> Bool { (0...1_000_000_000_000).contains(value) }

    private struct Usage: Decodable {
        let input_tokens: Int?
        let output_tokens: Int?
        let cached_input_tokens: Int?
        let reasoning_output_tokens: Int?
        let cache_read_input_tokens: Int?
        let cache_creation_input_tokens: Int?

        private func counter(_ value: Int?) -> Int? {
            let count = value ?? 0
            return validCounter(count) ? count : nil
        }

        var codex: Counts? {
            guard let input = counter(input_tokens), let output = counter(output_tokens),
                  let cache = counter(cached_input_tokens), let reasoning = counter(reasoning_output_tokens),
                  input_tokens != nil || output_tokens != nil else { return nil }
            return Counts(input: input, output: output, cache: min(input, cache),
                          reasoning: reasoning_output_tokens == nil ? nil : min(output, reasoning))
        }

        func claude(_ date: Date, _ model: String?) -> Event? {
            guard let input = counter(input_tokens), let output = counter(output_tokens),
                  let read = counter(cache_read_input_tokens), let write = counter(cache_creation_input_tokens),
                  input + output + read + write > 0 else { return nil }
            return Event(tool: "claude", date: date, model: model, input: input, output: output,
                         cacheRead: read, cacheWrite: write, reasoning: nil)
        }
    }

    private enum Source: String, CaseIterable {
        case claude, codex, pi, workbuddy, workbuddyAI = "workbuddy_ai", codebuddy
        case qwen = "qwencode", command = "cmdcode", prime = "prime_agent"

        var roots: [[String]] {
            switch self {
            case .claude: [[".claude", "projects"]]
            case .codex: [[".codex", "sessions"], [".codex", "archived_sessions"]]
            case .pi: [[".pi", "agent", "sessions"]]
            case .workbuddy: [[".workbuddy", "projects"]]
            case .workbuddyAI: [[".workbuddy-ai", "projects"]]
            case .codebuddy: [[".codebuddy", "projects"]]
            case .qwen: [[".qwen", "usage"]]
            case .command: [[".commandcode", "projects"]]
            case .prime: [[".prime", "agent", "sessions"], [".prime", "agent", "session-artifacts"]]
            }
        }

        func accepts(_ name: String, at depth: Int) -> Bool {
            guard name.hasSuffix(".jsonl") else { return false }
            switch self {
            case .codex: return name.hasPrefix("rollout-") && name.utf8.count > 14
            case .qwen:
                return depth == 0 && name.wholeMatch(of: /token-usage-[0-9]{4}-[0-9]{2}\.jsonl/) != nil
            case .command:
                return depth == 1 && !name.hasPrefix("hooks-audit-") && !name.dropLast(6).contains(".")
            default: return true
            }
        }
    }

    private struct Scanner {
        var ledger: Ledger
        let since: Date?
        let coveredTools: Set<String>?
        let now: Date

        private func cutoff(for source: Source) -> Date? {
            coveredTools?.contains(source.rawValue) == false ? nil : since
        }
        private var seen: Set<String> = []
        private(set) var unavailableTools: Set<String> = []
        private(set) var backfillPending = false
        private var nodes = 0
        private var remaining: Int64
        private let decoder = JSONDecoder()
        private let iso = ISO8601DateFormatter()
        private let fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()

        init(ledger: Ledger, since: Date?, coveredTools: Set<String>?, now: Date, readBudget: Int64 = 2 * fileLimit) {
            self.ledger = ledger
            self.since = since
            self.coveredTools = coveredTools
            self.now = now
            self.remaining = readBudget
        }

        // Directory descriptors pin the source tree. Never follow a link during descent
        // (including the injected home's components) or when opening a log leaf.
        mutating func run(_ home: URL) throws {
            guard home.isFileURL, home.path.hasPrefix("/") else { throw Failure.source }
            let base = Darwin.open("/", directoryFlags)
            guard base >= 0 else { throw Failure.source }
            defer { Darwin.close(base) }
            var parts = home.path.split(separator: "/").map(String.init)
            guard !parts.contains(".."), parts.count <= 64 else { throw Failure.source }
            // Foundation uses these standard macOS aliases for temporary roots.
            // Use their fixed system locations without resolving arbitrary links.
            if parts.first == "var" || parts.first == "tmp" { parts.insert("private", at: 0) }
            // Large Claude archives are backfilled after the other sources have had a turn.
            var failedToScan = false
            for source in Source.allCases.filter({ $0 != .claude }) + [.claude] {
                let previous = ledger
                do {
                    try scanRoots(base: base, home: parts, source: source)
                } catch {
                    ledger = previous
                    unavailableTools.insert(source.rawValue)
                    failedToScan = true
                }
            }
            if !failedToScan { ledger.cursors = ledger.cursors.filter { seen.contains($0.key) } }
        }

        private mutating func scanRoots(base: Int32, home: [String], source: Source) throws {
            for root in source.roots {
                var path = home + root
                var fd = base
                defer { if fd != base { Darwin.close(fd) } }
                while !path.isEmpty {
                    let next = openat(fd, path.removeFirst(), directoryFlags)
                    if next < 0 {
                        guard Self.goneOrLink(errno) else { throw Failure.source }
                        break
                    }
                    if fd != base { Darwin.close(fd) }
                    fd = next
                    if path.isEmpty { try walk(fd, source, depth: 0) }
                }
            }
        }

        private static func goneOrLink(_ code: Int32) -> Bool {
            code == ENOENT || code == ENOTDIR || code == ELOOP
        }

        private mutating func walk(_ fd: Int32, _ source: Source, depth: Int) throws {
            guard depth <= 16 else { throw Failure.limit("日志目录深度 16 层") }
            let copy = dup(fd)
            guard copy >= 0 else { throw Failure.source }
            guard let stream = fdopendir(copy) else {
                Darwin.close(copy)
                throw Failure.source
            }
            defer { closedir(stream) }
            while true {
                errno = 0
                guard let entry = readdir(stream) else {
                    guard errno == 0 else { throw Failure.source }
                    break
                }
                let length = Int(entry.pointee.d_namlen)
                guard let name = withUnsafeBytes(of: &entry.pointee.d_name, {
                    String(bytes: $0.prefix(length), encoding: .utf8)
                }), !name.hasPrefix(".") else { continue }
                nodes += 1
                guard nodes <= 100_000 else { throw Failure.limit("目录条目 100,000 个") }
                var info = stat()
                if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
                    if Self.goneOrLink(errno) { continue }
                    throw Failure.source
                }
                if isType(info, S_IFDIR) {
                    let child = openat(fd, name, directoryFlags)
                    if child < 0 {
                        if Self.goneOrLink(errno) { continue }
                        throw Failure.source
                    }
                    defer { Darwin.close(child) }
                    try walk(child, source, depth: depth + 1)
                } else if isType(info, S_IFREG), source.accepts(name, at: depth) {
                    // 导入前已停止写入的日志无需打开，后续追加时会重新纳入扫描。
                    let modified = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000
                    if let since = cutoff(for: source), modified < since.timeIntervalSince1970,
                       coveredTools == nil || source != .codex || modified < now.addingTimeInterval(-30 * 60).timeIntervalSince1970 { continue }
                    try scanFile(fd, name, source, info)
                }
            }
        }

        private static func fileKey(_ source: Source, _ info: stat) -> String {
            digest(source.rawValue, String(info.st_dev), String(info.st_ino),
                   String(info.st_birthtimespec.tv_sec), String(info.st_birthtimespec.tv_nsec))
        }

        private static func anchor(_ fd: Int32, _ end: Int64) throws -> String {
            let count = Int(min(end, 512))
            var sample = try bytes(fd, at: 0, count: count)
            sample.append(try bytes(fd, at: end - Int64(count), count: count))
            return digest(sample)
        }

        private mutating func scanFile(_ directory: Int32, _ name: String, _ source: Source, _ listed: stat) throws {
            let key = Self.fileKey(source, listed)
            let old = ledger.cursors[key]
            let since = cutoff(for: source)
            let wider = old?.since.map { previous in since.map { $0 < previous } ?? true } ?? false
            // Backfill quota once for eligible files whose cursors predate quota collection.
            let replay = wider || (source == .codex && old?.codexQuotaScanned != true)
            if !replay, let old, old.stamp == Stamp(listed), old.retryAfter.map({ $0 > now }) ?? true {
                if old.hadOverlongLine == true { unavailableTools.insert(source.rawValue) }
                seen.insert(key)
                return
            }
            let fd = openat(directory, name, streamFlags)
            if fd < 0, Self.goneOrLink(errno) { return }
            guard fd >= 0 else { throw Failure.source }
            defer { Darwin.close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0 else { throw Failure.source }
            guard isType(info, S_IFREG), Self.fileKey(source, info) == key else { return }
            guard info.st_size <= fileLimit else {
                unavailableTools.insert(source.rawValue)
                seen.insert(key)
                return
            }
            let stamp = Stamp(info)
            var cursor = Cursor()
            if !replay, let old, old.offset > 0, old.offset <= stamp.size,
               (old.stamp == stamp || stamp.size > (old.stamp?.size ?? 0)),
               try Self.anchor(fd, old.offset) == old.anchor {
                cursor = old
            }
            guard stamp.size - cursor.offset <= remaining else {
                // Preserve previous state and commit the completed files from this pass.
                // An unchanged file will not consume the next pass's byte budget again.
                backfillPending = true
                seen.insert(key)
                return
            }
            cursor.retryAfter = nil
            let fallback = old?.fallback ?? digest(source.rawValue, name)
            cursor.fallback = fallback
            var position = cursor.offset
            var line = Data()
            var skippingLine = false
            var hadOverlongLine = cursor.hadOverlongLine == true
            var rewind: Cursor?
            while position < stamp.size {
                let size = Int(min(Int64(chunkSize), stamp.size - position))
                let block = try bytes(fd, at: position, count: size)
                guard !block.isEmpty else { throw Failure.source }
                remaining -= Int64(block.count)
                var start = block.startIndex
                while start != block.endIndex {
                    let end = block[start...].firstIndex(of: 0x0A) ?? block.endIndex
                    if !skippingLine && line.count + (end - start) > lineLimit {
                        hadOverlongLine = true
                        line.removeAll(keepingCapacity: true)
                        skippingLine = true
                    }
                    if !skippingLine { line.append(contentsOf: block[start..<end]) }
                    if end == block.endIndex { break }
                    if !skippingLine, let future = try parse(line, source, fallback, offset: cursor.offset, &cursor.context) {
                        if rewind == nil { rewind = cursor }
                        let retry = min(rewind?.retryAfter ?? future, future)
                        rewind?.retryAfter = retry
                    }
                    cursor.offset = position + Int64(end + 1)
                    skippingLine = false
                    line.removeAll(keepingCapacity: true)
                    start = end + 1
                }
                position += Int64(block.count)
            }
            // An unterminated final line may still be under construction. Revisit it on append.
            if let rewind { cursor = rewind }
            if hadOverlongLine {
                cursor.hadOverlongLine = true
                unavailableTools.insert(source.rawValue)
            }
            cursor.stamp = stamp
            cursor.since = since
            if source == .codex { cursor.codexQuotaScanned = true }
            cursor.anchor = try Self.anchor(fd, cursor.offset)
            ledger.cursors[key] = cursor
            seen.insert(key)
        }

        private func date(_ value: String?) -> Date? {
            guard let value, value.utf8.count <= 64 else { return nil }
            return fractional.date(from: value) ?? iso.date(from: value)
        }

        private func readDate(_ value: LogDate) -> Date? {
            switch value {
            case .iso(let text): return date(text)
            case .epoch(let value):
                let seconds = value > 10_000_000_000 ? value / 1000 : value
                guard seconds.isFinite, (0...253_402_300_799).contains(seconds) else { return nil }
                return Date(timeIntervalSince1970: seconds)
            }
        }

        private mutating func parseBuddy(_ line: Data, _ source: Source, _ fallback: String, offset: Int64) throws -> Date? {
            guard let row = try? decoder.decode(BuddyRow.self, from: line),
                  (row.message?.role ?? row.role) != "user", row.type != "function_call_result",
                  let when = (row.timestamp ?? row.message?.timestamp).flatMap(readDate),
                  cutoff(for: source).map({ when >= $0 }) ?? true else { return nil }
            let provider = row.providerData ?? row.message?.providerData
            let usage = [row.message?.usage, provider?.usage, provider?.rawUsage].compactMap { $0 }
            let counters = usage.first { ($0.input ?? 0) > 0 || ($0.output ?? 0) > 0 }
            let credits = usage.compactMap(\.credits).max()
            guard counters != nil || credits != nil else { return nil }
            let input = counters?.input ?? 0, output = counters?.output ?? 0
            var cacheRead = counters == nil ? 0 : usage.compactMap(\.cacheRead).max() ?? 0
            var cacheWrite = counters == nil ? 0 : usage.compactMap(\.cacheWrite).max() ?? 0
            // OpenAI-style inputs include the cache. Separate Anthropic cache counters do not.
            let inclusive = usage.contains { $0.total == input + output }
            if inclusive {
                cacheRead = min(input, cacheRead)
                cacheWrite = min(input - cacheRead, cacheWrite)
            }
            let labels = source == .codebuddy
                ? [provider?.requestModelId, provider?.requestModelName]
                : [provider?.requestModelName, provider?.requestModelId]
            let name = (labels + [provider?.model, row.message?.model, row.model]).compactMap(model).first
            guard when <= now else { return when }
            let event = Event(tool: source.rawValue, date: when, model: name,
                              input: inclusive ? input - cacheRead - cacheWrite : input, output: output,
                              cacheRead: cacheRead, cacheWrite: cacheWrite, reasoning: nil, credits: credits)
            let request = id(provider?.messageId)
            let session = id(row.sessionId) ?? fallback
            let stamp = String(when.timeIntervalSinceReferenceDate)
            let key: String
            if source == .codebuddy, let request {
                key = digest(source.rawValue, "request", request)
            } else if let entry = request ?? id(row.id) {
                key = digest(source.rawValue, "entry", session, entry, stamp)
            } else {
                key = digest(source.rawValue, "row", fallback, String(offset), stamp)
            }
            try put(key, Record(event: event), preferFuller: true)
            return nil
        }

        private mutating func parseQwen(_ line: Data) throws -> Date? {
            guard let row = try? decoder.decode(QwenRequest.self, from: line),
                  row.schemaVersion == 1, let entry = id(row.id), id(row.sessionId) != nil,
                  let when = readDate(row.timestamp), cutoff(for: .qwen).map({ when >= $0 }) ?? true else { return nil }
            let input = row.inputTokens ?? 0, output = row.outputTokens ?? 0
            let cached = row.cachedTokens ?? 0, reason = row.thoughtsTokens ?? 0
            guard [input, output, cached, reason].allSatisfy(validCounter), validCounter(output + reason),
                  input + output + cached + reason > 0 else { return nil }
            guard when <= now else { return when }
            let cache = input == 0 ? cached : min(cached, input)
            let event = Event(tool: Source.qwen.rawValue, date: when, model: model(row.model),
                              input: max(input - cache, 0), output: output + reason, cacheRead: cache,
                              cacheWrite: 0, reasoning: row.thoughtsTokens)
            try put(digest("qwen-request", entry), Record(event: event))
            return nil
        }

        private mutating func parseCommand(_ line: Data, _ fallback: String, _ context: inout Context) throws -> Date? {
            guard let row = try? decoder.decode(CommandRow.self, from: line) else { return nil }
            if row.type == "session" {
                context.session = id(row.id ?? row.sessionId).map { digest("command-session", $0) }
                context.model = model(row.model)
                return nil
            }
            if row.type == "model_change" {
                context.model = model(row.model)
                return nil
            }
            guard row.type == nil || row.type == "message", (row.message?.role ?? row.role) == "assistant",
                  let usage = row.usage ?? row.message?.usage,
                  let when = (row.timestamp ?? row.message?.timestamp).flatMap(readDate),
                  cutoff(for: .command).map({ when >= $0 }) ?? true else { return nil }
            let input = usage.inputTokens ?? 0, output = usage.outputTokens ?? 0
            let cacheRead = usage.cacheReadTokens ?? 0, cacheWrite = usage.cacheWriteTokens ?? 0
            let cost = usage.costUsd.flatMap { $0.isFinite && $0 > 0 && $0 <= 1_000_000 ? $0 : nil }
            guard [input, output, cacheRead, cacheWrite].allSatisfy(validCounter),
                  input + output + cacheRead + cacheWrite > 0 || cost != nil else { return nil }
            guard when <= now else { return when }
            let name = model(row.model) ?? model(row.message?.model) ?? context.model
            let session = context.session ?? id(row.sessionId ?? row.session_id).map { digest("command-session", $0) } ?? fallback
            let entry = id(row.id ?? row.messageId ?? row.message?.id) ??
                digest(name ?? "", "\(input),\(output),\(cacheRead),\(cacheWrite),\(cost ?? 0)")
            let event = Event(tool: Source.command.rawValue, date: when, model: name, input: input,
                              output: output, cacheRead: cacheRead, cacheWrite: cacheWrite, reasoning: nil, usd: cost)
            try put(digest("command-message", session, entry, String(when.timeIntervalSinceReferenceDate)), Record(event: event))
            return nil
        }

        private mutating func parse(_ line: Data, _ source: Source, _ fallback: String, offset: Int64,
                                    _ context: inout Context) throws -> Date? {
            switch source {
            case .workbuddy, .workbuddyAI, .codebuddy:
                return try parseBuddy(line, source, fallback, offset: offset)
            case .qwen: return try parseQwen(line)
            case .command: return try parseCommand(line, fallback, &context)
            case .claude, .codex, .pi, .prime: break
            }
            guard let type = (try? decoder.decode(Header.self, from: line))?.type else { return nil }
            let since = cutoff(for: source)
            if source == .claude {
                guard type == "assistant", let row = try? decoder.decode(ClaudeRow.self, from: line),
                      let when = date(row.timestamp), since.map({ when >= $0 }) ?? true,
                      let event = row.message.usage.claude(when, model(row.message.model)) else { return nil }
                guard when <= now else { return when }
                let key: String
                if let message = id(row.message.id) {
                    key = digest("claude-msg", message, id(row.requestId) ?? "")
                } else if let uuid = id(row.uuid) {
                    key = digest("claude-event", uuid)
                } else {
                    key = digest("claude-fallback", id(row.sessionId).map { digest("claude", $0) } ?? fallback,
                                 String(when.timeIntervalSinceReferenceDate), event.model ?? "",
                                 "\(event.input),\(event.output),\(event.cacheRead),\(event.cacheWrite)")
                }
                try put(key, Record(event: event))
                return nil
            }

            if source == .pi || source == .prime {
                guard ["session", "message", "model_change"].contains(type),
                      let row = try? decoder.decode(PiRow.self, from: line) else { return nil }
                if type == "session" {
                    context.session = id(row.id).map { digest(source == .pi ? "pi-session" : "prime-session", $0) }
                    return nil
                }
                if type == "model_change" {
                    context.model = model(row.modelId)
                    return nil
                }
                guard let message = row.message, message.role == "assistant", let usage = message.usage,
                      let session = context.session, let when = (row.timestamp ?? message.timestamp).flatMap(readDate),
                      since.map({ when >= $0 }) ?? true else { return nil }
                let entry = id(row.id) ?? id(message.id) ?? id(message.responseId)
                guard entry != nil || source == .prime else { return nil }
                let reason = usage.reasoning ?? usage.reasoningTokens ?? usage.reason ?? 0
                guard [usage.input, usage.output, usage.cacheRead, usage.cacheWrite, reason].allSatisfy(validCounter),
                      validCounter(usage.output + reason) else { return nil }
                let cost = usage.cost?.total.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
                guard usage.input + usage.output + usage.cacheRead + usage.cacheWrite + reason > 0 || cost != nil else { return nil }
                guard when <= now else { return when }
                let event = Event(tool: source.rawValue, date: when, model: model(message.model) ?? context.model, input: usage.input,
                                  output: usage.output + reason, cacheRead: usage.cacheRead, cacheWrite: usage.cacheWrite,
                                  reasoning: reason > 0 ? reason : nil, usd: cost)
                // Existing Pi keys are kept so upgrading cannot duplicate saved messages.
                let key = source == .pi
                    ? digest("pi-message", session, entry ?? "")
                    : digest("prime-message", session, entry ?? String(offset), entry == nil ? "offset" : "id")
                try put(key, Record(event: event))
                return nil
            }

            guard ["session_meta", "turn_context", "event_msg", "token_usage_record"].contains(type) else { return nil }
            let decoded = try? decoder.decode(CodexRow.self, from: line)
            var quotaRetry: Date?
            if type == "session_meta" {
                let scope = try? decoder.decode(CodexQuotaRow.self, from: line)
                context.nonMainQuotaScope = scope?.allowsMainQuota == true ? nil : true
            } else if type == "event_msg", context.nonMainQuotaScope != true,
                      decoded == nil || decoded?.payload.type == "token_count" {
                quotaRetry = observeQuota(line)
            }
            guard let row = decoded else { return quotaRetry }
            let payload = row.payload
            if type == "session_meta" {
                context.session = (id(payload.id) ?? id(payload.session_id)).map { digest("codex", $0) }
                context.model = model(payload.model) ?? context.model
                return nil
            }
            if type == "turn_context" {
                context.model = model(payload.model)
                return nil
            }
            let modern = type == "token_usage_record"
            guard modern || payload.type == "token_count", let when = date(row.timestamp) else { return nil }
            guard when <= now else { return when }
            let session = id(payload.thread_id).map { digest("codex", $0) } ?? context.session ?? fallback
            let total: Counts?, delta: Counts, key: String
            if modern {
                guard let response = id(payload.response_id), let usage = payload.usage?.codex else { return nil }
                key = digest("codex-response", response)
                total = payload.thread_token_usage?.codex
                delta = usage
                // A replayed response must not roll back the legacy high-water mark.
                if let total, context.total.map({ total.minus($0)?.hasUsage == true }) ?? true {
                    context.total = total
                    context.totalDate = when
                }
            } else {
                guard let info = payload.info else { return nil }
                total = info.total_token_usage?.codex
                let last = info.last_token_usage?.codex
                if let total {
                    if let previous = context.total, let difference = total.minus(previous) {
                        guard difference.hasUsage else { return nil } // Repeated snapshot, not another response.
                        delta = difference
                    } else {
                        // First snapshot (possibly a resumed file) or a reset. Prefer the
                        // last response rather than charging the entire running total again.
                        if context.totalDate.map({ when <= $0 }) ?? false { return nil }
                        delta = last.flatMap { total.minus($0) == nil ? nil : $0 } ?? total
                    }
                    context.total = total
                    context.totalDate = when
                } else if let last {
                    delta = last
                } else { return nil }
                key = digest("codex-snapshot", session, String(when.timeIntervalSinceReferenceDate),
                             total?.signature ?? delta.signature)
            }
            guard delta.hasUsage, since.map({ when >= $0 }) ?? true else { return nil }
            let event = delta.event(when, model(payload.model) ?? context.model)
            try put(key, Record(event: event, link: Link(modern: modern, session: session, date: when,
                                                        delta: delta, total: total)))
            return nil
        }

        private mutating func observeQuota(_ line: Data) -> Date? {
            guard let row = try? decoder.decode(CodexQuotaRow.self, from: line), !row.windows.isEmpty,
                  let when = date(row.timestamp),
                  (coveredTools == nil ? since.map { when >= $0 } ?? true : when >= now.addingTimeInterval(-30 * 60)) else { return nil }
            let snapshot = CodexQuotaSnapshot(date: when, windows: row.windows)
            guard snapshot.isValid else { return nil }
            guard when <= now else { return when }
            ledger.observe(snapshot)
            return nil
        }

        private mutating func put(_ key: String, _ record: Record, preferFuller: Bool = false) throws {
            if let old = ledger.records[key] {
                if preferFuller {
                    let previous = old.event, current = record.event
                    let oldTotal = previous.input + previous.output + previous.cacheRead + previous.cacheWrite
                    let newTotal = current.input + current.output + current.cacheRead + current.cacheWrite
                    let preferred = newTotal > oldTotal ? current : previous
                    let credit = [previous.credits, current.credits].compactMap { $0 }.max()
                    let merged = Event(tool: preferred.tool, date: min(previous.date, current.date),
                                       model: preferred.model ?? previous.model ?? current.model,
                                       input: preferred.input, output: preferred.output, cacheRead: preferred.cacheRead,
                                       cacheWrite: preferred.cacheWrite, reasoning: preferred.reasoning, credits: credit)
                    ledger.records[key] = Record(event: merged)
                    return
                } else if record.event.tool == "claude" {
                    // Different assistant content blocks can carry progressively fuller snapshots.
                    func size(_ e: Event) -> Int { e.input + e.output + e.cacheRead + e.cacheWrite }
                    if size(record.event) < size(old.event) { return }
                    if size(record.event) == size(old.event), record.event.output <= old.event.output,
                       old.event.model != nil || record.event.model == nil { return }
                } else {
                    let e = old.event, next = record.event
                    guard e.input == next.input, e.output == next.output, e.cacheRead == next.cacheRead,
                          e.cacheWrite == next.cacheWrite, e.reasoning == next.reasoning else { return }
                    let model = e.model ?? next.model
                    let usd = e.usd ?? next.usd
                    guard model != e.model || usd != e.usd else { return }
                    ledger.records[key] = Record(event: Event(tool: e.tool, date: e.date, model: model,
                                                              input: e.input, output: e.output, cacheRead: e.cacheRead,
                                                              cacheWrite: e.cacheWrite, reasoning: e.reasoning, usd: usd,
                                                              credits: e.credits), link: old.link)
                    return
                }
            } else if ledger.records.count >= 150_000 {
                throw Failure.limit("用量记录 150,000 条")
            }
            ledger.records[key] = record
        }
    }

    /// Runs against a fresh synthetic home and store; never uses the current user's logs.
    static func selfCheck() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("luma-native-check-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        try selfCheckBatchedBackfill(in: root)
        let home = root.appendingPathComponent("home")
        let store = root.appendingPathComponent("store")
        let projects = home.appendingPathComponent(".claude/projects/demo")
        let sessions = home.appendingPathComponent(".codex/sessions/2026/01/01")
        let archive = home.appendingPathComponent(".codex/archived_sessions")
        for directory in [store, projects, sessions, archive] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        func expect(_ condition: Bool, _ what: String) throws {
            if !condition { throw Failure.check(what) }
        }
        func timestamp(_ second: Int) -> String { "2026-01-01T00:00:\(second < 10 ? "0" : "")\(second)Z" }
        func write(_ rows: [String], _ url: URL) throws { try Data((rows.joined(separator: "\n") + "\n").utf8).write(to: url) }
        func append(_ text: String, _ url: URL) throws {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }
        func claude(_ message: String, _ second: Int, _ input: Int, _ output: Int) -> String {
            #"{"type":"assistant","timestamp":"\#(timestamp(second))","cwd":"/synthetic/private-workspace","message":{"id":"\#(message)","content":"fixture-transcript-marker","model":"claude-sonnet-fixture","usage":{"input_tokens":\#(input),"output_tokens":\#(output),"cache_read_input_tokens":40,"cache_creation_input_tokens":12}}}"#
        }
        func meta(_ session: String) -> String {
            #"{"type":"session_meta","payload":{"id":"\#(session)","model":"gpt-fixture"}}"#
        }
        func usage(_ input: Int, _ cache: Int, _ output: Int, _ reasoning: Int) -> String {
            #"{"input_tokens":\#(input),"cached_input_tokens":\#(cache),"output_tokens":\#(output),"reasoning_output_tokens":\#(reasoning)}"#
        }
        func snapshot(_ second: Int, _ total: String, _ last: String) -> String {
            #"{"type":"event_msg","timestamp":"\#(timestamp(second))","payload":{"type":"token_count","info":{"total_token_usage":\#(total),"last_token_usage":\#(last)}}}"#
        }
        func modern(_ second: Int, _ response: String, _ delta: String, _ total: String? = nil) -> String {
            let subtotal = total.map { #", "thread_token_usage":\#($0)"# } ?? ""
            return #"{"type":"token_usage_record","timestamp":"\#(timestamp(second))","payload":{"response_id":"\#(response)","usage":\#(delta)\#(subtotal)}}"#
        }
        let base = Date(timeIntervalSince1970: 1_767_225_600)
        let cutoff = base.addingTimeInterval(1), now = base.addingTimeInterval(10)
        let main = projects.appendingPathComponent("claude-fixture.jsonl")
        let c = claude("fixture-cl-msg", 1, 11, 7)
        try write([claude("excluded", 0, 99, 3), claude("fixture-cl-msg", 1, 10, 2), c, c], main)
        try write([c], projects.appendingPathComponent("copy.jsonl"))
        try write([claude("future", 20, 15, 1)], projects.appendingPathComponent("future.jsonl"))
        let outside = root.appendingPathComponent("outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        let outsideLog = outside.appendingPathComponent("escape.jsonl")
        try write([claude("escaped", 2, 500, 1)], outsideLog)
        try fm.createSymbolicLink(at: projects.appendingPathComponent("link.jsonl"), withDestinationURL: outsideLog)
        try fm.createSymbolicLink(at: projects.appendingPathComponent("link-directory"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked-home"), withDestinationURL: home)
        let fifo = projects.appendingPathComponent("pipe.jsonl")
        try expect(mkfifo(fifo.path, 0o600) == 0, "创建合成管道")

        let oldTotal = usage(100, 30, 50, 10), newTotal = usage(130, 40, 62, 14)
        let wrongLast = usage(1, 0, 1, 0)
        let snapshots = [snapshot(0, oldTotal, oldTotal), snapshot(2, newTotal, wrongLast),
                         snapshot(3, newTotal, wrongLast)]
        let legacyA = sessions.appendingPathComponent("rollout-old-a.jsonl")
        try write([meta("legacy-a")] + snapshots, legacyA)
        try write([meta("legacy-a")] + snapshots, archive.appendingPathComponent("rollout-old-a-copy.jsonl"))
        try write([meta("legacy-b")] + snapshots, sessions.appendingPathComponent("rollout-old-b.jsonl"))
        let mixed = sessions.appendingPathComponent("rollout-mixed.jsonl")
        let first = usage(120, 80, 30, 10), second = usage(10, 0, 6, 2), both = usage(130, 80, 36, 12)
        let response = modern(4, "fixture-response-a", first, first)
        try write([meta("mixed"), response, response], mixed)
        try write([meta("mixed"), response], archive.appendingPathComponent("rollout-modern-copy.jsonl"))
        try write([modern(4, "unrelated", first)], sessions.appendingPathComponent("unrecognized.jsonl"))

        try expect(try read(in: store).events.isEmpty, "新存储应为空")
        try expect(try collect(in: store, home: root.appendingPathComponent("linked-home"), since: cutoff, now: now).events.isEmpty,
                   "跳过符号链接 home")
        let initial = try collect(in: store, home: home, since: cutoff, now: now).events
        try expect(initial.count == 4, "截止时间、重复文件、符号链接和非普通文件")
        let claudeEvent = initial.values.first { $0.tool == "claude" }
        try expect(claudeEvent == Event(tool: "claude", date: cutoff, model: "claude-sonnet-fixture", input: 11, output: 7,
                                   cacheRead: 40, cacheWrite: 12, reasoning: nil), "Claude 缓存为独立计数桶")
        let old = initial.values.filter { $0.date == base.addingTimeInterval(2) }
        try expect(old.count == 2 && old.allSatisfy { $0.input == 20 && $0.output == 12 && $0.cacheRead == 10 && $0.reasoning == 4 },
                   "旧 Codex 使用累计增量，并区分内容相同的独立会话")
        let new = initial.values.first { $0.date == base.addingTimeInterval(4) }
        try expect(new?.input == 40 && new?.output == 30 && new?.cacheRead == 80 && new?.reasoning == 10 && new?.cacheWrite == 0,
                   "新版 Codex 输出包含推理，输入排除缓存")
        let storeFile = store.appendingPathComponent(storeName)
        let mode = try fm.attributesOfItem(atPath: storeFile.path)[.posixPermissions] as? NSNumber
        try expect(mode?.intValue == 0o600, "存储文件应只对当前用户可读写")
        let persisted = String(decoding: try JSONEncoder().encode(read(in: store)), as: UTF8.self)
        try expect(["fixture-transcript-marker", "private-workspace", "fixture-cl-msg", "fixture-response-a", "rollout-"].allSatisfy {
            !persisted.contains($0)
        }, "不保存正文、路径、文件名或原始 ID")
        try expect(try read(in: store).events == initial, "重启回读")
        try expect(try collect(in: store, home: home, since: cutoff, now: now).events == initial, "重复采集不加量")

        try append(snapshot(5, first, first) + "\n" + snapshot(6, both, second), mixed)
        try expect(try collect(in: store, home: home, since: cutoff, now: now).events == initial,
                   "新版先到的双写去重；未换行的尾部暂不采集")
        try append("\n", mixed)
        let withLegacy = try collect(in: store, home: home, since: cutoff, now: now).events
        try expect(withLegacy.count == 5 && withLegacy.values.contains { $0.date == base.addingTimeInterval(6) && $0.input == 10 },
                   "重启后只采集追加的完整行")
        try append(modern(7, "fixture-response-b", second, both) + "\n", mixed)
        let replaced = try collect(in: store, home: home, since: cutoff, now: now).events
        try expect(replaced.count == 5 && !replaced.values.contains { $0.date == base.addingTimeInterval(6) } &&
                   replaced.values.contains { $0.date == base.addingTimeInterval(7) && $0.input == 10 },
                   "旧版先到、隔轮出现新版时只保留新版")
        let noTotal = sessions.appendingPathComponent("rollout-no-total.jsonl")
        try write([meta("no-total"), snapshot(8, second, second), modern(8, "fixture-no-total", second)], noTotal)
        try fm.moveItem(at: legacyA, to: archive.appendingPathComponent("rollout-renamed.jsonl"))
        let moved = try collect(in: store, home: home, since: cutoff, now: now).events
        try expect(moved.count == 6, "无新版累计值时以时间和增量配对；归档重命名不加量")
        try write([claude("after-truncate", 9, 13, 1)], main)
        let afterTruncate = try collect(in: store, home: home, since: cutoff, now: now).events
        try expect(afterTruncate.count == 7 && afterTruncate.values.contains { $0.date == base.addingTimeInterval(9) },
                   "截断后重新读取，不丢历史")
        let later = try collect(in: store, home: home, since: cutoff, now: base.addingTimeInterval(30)).events
        try expect(later.count == 8, "未来记录到期后可从未变化的文件采集")
        let oversized = sessions.appendingPathComponent("rollout-oversized.jsonl")
        try write([], oversized)
        try expect(truncate(oversized.path, fileLimit + 1) == 0, "创建超限合成日志")
        try fm.setAttributes([.modificationDate: cutoff.addingTimeInterval(-1)], ofItemAtPath: oversized.path)
        try expect(try collect(in: store, home: home, since: cutoff, now: now).events == later,
                   "交接前停止写入的大日志不占采集预算")
        try fm.setAttributes([.modificationDate: cutoff.addingTimeInterval(1)], ofItemAtPath: oversized.path)
        let oversizedResult = try collect(in: store, home: home, since: cutoff, now: now)
        let savedAfterOversized = try read(in: store)
        try expect(oversizedResult.unavailableTools == ["codex"] && oversizedResult.events == later && savedAfterOversized.events == later,
                   "超限日志应报告并保留正常数据")
        try fm.removeItem(at: home)
        try expect(try collect(in: store, home: home, since: cutoff, now: now).events == later, "源日志清理后仍保留历史")
        try selfCheckCodexQuota(in: root)
    }

    private static func selfCheckBatchedBackfill(in root: URL) throws {
        let home = root.appendingPathComponent("batched-backfill")
        let logs = home.appendingPathComponent(".claude/projects/a")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let row = #"{"type":"assistant","timestamp":"2026-01-01T00:00:11Z","message":{"id":"fixture-a","model":"claude-fixture","usage":{"input_tokens":100,"output_tokens":50}}}"# + "\n"
        let a = Data(row.utf8), b = Data(row.replacingOccurrences(of: "fixture-a", with: "fixture-b").utf8)
        try a.write(to: logs.appendingPathComponent("a.jsonl"))
        try b.write(to: logs.appendingPathComponent("b.jsonl"))
        let now = Date(timeIntervalSince1970: 1_767_225_700)
        var first = Scanner(ledger: Ledger(), since: nil, coveredTools: nil, now: now, readBudget: Int64(a.count))
        try first.run(home)
        guard first.backfillPending, first.ledger.visibleEvents().count == 1 else {
            throw Failure.check("达到读取预算时保存已处理的数据")
        }
        var next = Scanner(ledger: first.ledger, since: nil, coveredTools: nil, now: now, readBudget: Int64(b.count))
        try next.run(home)
        guard !next.backfillPending, next.ledger.visibleEvents().count == 2 else {
            throw Failure.check("下一轮接着补采，且不重复统计")
        }
        var large = Data(repeating: 0x20, count: lineLimit + 1)
        large.append(0x0a)
        large.append(Data(row.replacingOccurrences(of: "fixture-a", with: "fixture-c").utf8))
        try large.write(to: logs.appendingPathComponent("c.jsonl"))
        var third = Scanner(ledger: next.ledger, since: nil, coveredTools: nil, now: now)
        try third.run(home)
        guard third.unavailableTools == ["claude"], third.ledger.visibleEvents().count == 3 else {
            throw Failure.check("跳过超长行后仍读取同一日志后续的正常行")
        }
    }

    private static func selfCheckCodexQuota(in root: URL) throws {
        let fm = FileManager.default
        let home = root.appendingPathComponent("quota-home")
        let sessions = home.appendingPathComponent(".codex/sessions")
        let archive = home.appendingPathComponent(".codex/archived_sessions")
        let store = root.appendingPathComponent("quota-store")
        for directory in [sessions, archive, store] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        func expect(_ condition: Bool, _ what: String) throws {
            if !condition { throw Failure.check("Codex 额度：\(what)") }
        }
        let base = Date(timeIntervalSince1970: 1_767_225_600)
        let iso = ISO8601DateFormatter()
        func row(_ second: Int, _ limits: String, extra: String = "", type: String = "event_msg") -> String {
            let timestamp = iso.string(from: base.addingTimeInterval(Double(second)))
            return #"{"type":"\#(type)","timestamp":"\#(timestamp)","payload":{"type":"token_count","rate_limits":{\#(limits)}\#(extra)}}"#
        }
        func append(_ text: String, to url: URL) throws {
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: Data(text.utf8))
        }
        func collectQuota(_ second: Int = 15) throws -> Self {
            try collect(in: store, home: home, since: base.addingTimeInterval(1), now: base.addingTimeInterval(Double(second)))
        }
        let file = sessions.appendingPathComponent("rollout-quota.jsonl")
        let storeFile = store.appendingPathComponent(storeName)
        let main = #""limit_id":"codex","limit_name":null"#
        let five = #"{"window_minutes":300,"used_percent":25.5,"resets_at":1767225601}"#
        let week = #"{"window_minutes":10080,"used_percent":40,"resets_at":1767830400}"#
        let weekOnly = #"\#(main),"primary":{"window_minutes":10080,"used_percent":42,"resets_at":null},"secondary":null"#
        let dual = row(2, #"\#(main),"primary":\#(five),"secondary":\#(week)"#, extra: #", "info":null"#)
        try Data((dual + "\n" + dual + "\n").utf8).write(to: file)
        let swapped = row(2, #"\#(main),"primary":\#(week),"secondary":\#(five)"#)
        try Data((swapped + "\n").utf8).write(to: archive.appendingPathComponent("rollout-quota-copy.jsonl"))
        let first = try collectQuota()
        let oldSamples = [QuotaSample(date: base.addingTimeInterval(2), windowMinutes: 300, usedPercent: 25.5,
                                      reset: base.addingTimeInterval(1)),
                          QuotaSample(date: base.addingTimeInterval(2), windowMinutes: 10_080, usedPercent: 40,
                                      reset: base.addingTimeInterval(604_800))]
        try expect(first.events.isEmpty && first.codexQuotaSamples == oldSamples, "仅额度、旧双窗口、去重及过去的重置时间")
        try expect(try read(in: store).codexQuotaSamples == oldSamples, "从新存储读取完整快照")
        try expect(try collectQuota(16).ledger == first.ledger, "重复扫描不修改采样时间或存储")

        // Simulate a v1 store with already-advanced cursors written before quota support.
        var legacy = try JSONSerialization.jsonObject(with: Data(contentsOf: storeFile)) as? [String: Any] ?? [:]
        guard let cursors = legacy["cursors"] as? [String: [String: Any]], !cursors.isEmpty else {
            throw Failure.check("Codex 额度：合成旧游标")
        }
        legacy.removeValue(forKey: "codexQuota")
        legacy["cursors"] = cursors.mapValues { $0.filter { $0.key != "codexQuotaScanned" } }
        try JSONSerialization.data(withJSONObject: legacy).write(to: storeFile)
        try expect(try read(in: store).codexQuotaSamples.isEmpty, "旧存储没有额度字段仍可读取")
        let migrated = try collectQuota()
        try expect(migrated.codexQuotaSamples == oldSamples && migrated.events.isEmpty, "已消费的旧游标一次回读额度，不派生 Token")

        let rejected = [
            row(3, #""primary":\#(five),"secondary":\#(week)"#),
            row(3, #""limit_id":"base_model_inference","limit_name":"gpt-reserve","primary":\#(week)"#),
            row(3, #""limit_id":"codex","limit_name":"other","primary":\#(week)"#),
            row(3, #"\#(weekOnly),"account_id":"fixture-other-account""#),
            row(3, #"\#(main),"primary":\#(week),"secondary":\#(week)"#),
            row(3, #"\#(main),"primary":{"window_minutes":60,"used_percent":45}"#),
            row(3, #"\#(main),"primary":{"window_minutes":300,"used_percent":101}"#),
            row(3, #"\#(main),"primary":{"window_minutes":300,"used_percent":-1}"#),
            row(3, #"\#(main),"primary":{"window_minutes":300,"used_percent":45,"resets_at":-1}"#),
            row(3, weekOnly, type: "token_usage_record"),
        ]
        try append(rejected.joined(separator: "\n") + "\n", to: file)
        let otherProvider = sessions.appendingPathComponent("rollout-quota-other.jsonl")
        try Data((#"{"type":"session_meta","payload":{"model_provider":"fixture-third-party"}}"# + "\n").utf8)
            .write(to: otherProvider)
        try expect(try collectQuota().codexQuotaSamples == oldSamples, "拒绝歧义来源、Reserve、非主账号及非法窗口")
        try append(row(5, weekOnly) + "\n", to: otherProvider)
        try append(row(4, weekOnly, extra: #", "info":"malformed""#), to: file)
        try expect(try collectQuota().codexQuotaSamples == oldSamples, "跨轮保留来源边界，未完行暂不采集")
        try append("\n", to: file)
        let newSamples = [QuotaSample(date: base.addingTimeInterval(4), windowMinutes: 10_080, usedPercent: 42, reset: nil)]
        let updated = try collectQuota()
        try expect(updated.codexQuotaSamples == newSamples && updated.events.isEmpty, "新版仅周窗口、未知重置，不拼接历史，独立于 Token 解析")

        try append(row(4, #"\#(main),"primary":\#(five)"#) + "\n" + row(20, weekOnly) + "\n", to: file)
        try expect(try collectQuota().codexQuotaSamples.isEmpty, "同时间不同快照不任意选取，未来行不提前采集")
        try expect(try read(in: store).codexQuotaSamples.isEmpty, "重启后保留歧义状态")
        try append(row(4, weekOnly) + "\n", to: file)
        try expect(try collectQuota().codexQuotaSamples.isEmpty, "歧义状态不会被重复行还原")
        let last = try collectQuota(20)
        try expect(last.events.isEmpty && last.codexQuotaSamples == [QuotaSample(date: base.addingTimeInterval(20),
                   windowMinutes: 10_080, usedPercent: 42, reset: nil)], "跨轮重试未来快照，仅严格更新的观测可消除歧义")
        try append(row(21, #"\#(main),"primary":"malformed""#,
                       extra: #", "info":{"last_token_usage":{"input_tokens":12,"output_tokens":3}}"#) + "\n", to: file)
        let tokenOnly = try collectQuota(21)
        try expect(tokenOnly.events.count == 1 && tokenOnly.events.values.first?.input == 12 &&
                   tokenOnly.codexQuotaSamples == last.codexQuotaSamples, "坏额度不影响正常 Token 采集，也不刷新额度时间")
    }
}
