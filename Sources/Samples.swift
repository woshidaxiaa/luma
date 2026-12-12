import Foundation
import SwiftUI
import Darwin

// Only register sources whose local range/model/ledger token conventions and
// independence are known. An arbitrary JSON provider key is not a tool.
enum UsageSchema: Hashable {
    case claude, codex, grok, workbuddy, reasonIncluded, gemini, qoderWork, qoderIDE, qoderCLI, outputOnly, activityOnly, provider
}
struct Tool: Identifiable, Hashable {
    let id: String, rawValue: String, icon: String
    let schema: UsageSchema?
    static let all = Tool(id: "all", rawValue: "所有工具", icon: "square.grid.2x2", schema: nil)
    static let claude = Tool(id: "claude", rawValue: "Claude Code", icon: "chevron.left.forwardslash.chevron.right", schema: .claude)
    static let codex = Tool(id: "codex", rawValue: "Codex", icon: "cube", schema: .codex)
    static let grok = Tool(id: "grok", rawValue: "Grok", icon: "sparkle", schema: .grok)
    static let buddy = Tool(id: "workbuddy", rawValue: "WorkBuddy", icon: "person.2", schema: .workbuddy)
    static let reserve = Tool(id: "codex_reserve", rawValue: "Codex Reserve", icon: "cube", schema: .codex)
    static let registry: [Tool] = [.claude, .codex, .grok, .buddy] + [
        ("gemini", "Gemini CLI", "sparkles", UsageSchema.gemini),
        ("antigravity", "Antigravity", "circle.hexagongrid", .gemini),
        ("cursor", "Cursor", "cursorarrow", .provider),
        ("copilot", "GitHub Copilot", "chevron.left.forwardslash.chevron.right", .outputOnly),
        ("devin", "Devin", "person.crop.circle", .workbuddy),
        ("minimax", "MiniMax Code", "waveform", .workbuddy),
        ("zed", "Zed", "bolt", .provider),
        ("sub2api", "Sub2API", "server.rack", .provider),
        ("zai", "Z.ai", "sparkle", .provider),
        ("grok_bot", "Grok Bot", "bubble.left", .activityOnly),
        ("doubaowork", "豆包 Work", "bubble.left.and.bubble.right", .activityOnly),
        ("qwenwork", "Qwen Work", "person.2", .provider),
        ("qoderwork", "Qoder Work", "briefcase", .qoderWork),
        ("qoder", "Qoder IDE", "square.split.2x1", .qoderIDE),
        ("qodercli", "Qoder CLI", "terminal", .qoderCLI),
        ("qodercli_cn", "Qoder CLI CN", "terminal", .qoderCLI),
        ("hermes", "Hermes", "sparkles", .workbuddy),
        ("zcode", "ZCode", "chevron.left.forwardslash.chevron.right", .workbuddy),
        ("mimocode", "MiMoCode", "waveform", .workbuddy),
        ("openclaw", "OpenClaw", "bolt.horizontal", .reasonIncluded),
        ("pi", "Pi", "circle", .workbuddy),
        ("prime_agent", "Prime Agent", "person.crop.circle", .workbuddy),
        ("workbuddy_ai", "WorkBuddy Intl.", "person.2", .workbuddy),
        ("codebuddy", "CodeBuddy", "chevron.left.forwardslash.chevron.right", .workbuddy),
        ("deepseek_harness", "DeepSeek Harness", "sparkle", .workbuddy),
        ("opencode", "OpenCode", "terminal", .workbuddy),
        ("qwencode", "Qwen Code", "chevron.left.forwardslash.chevron.right", .workbuddy),
        ("kimicode", "Kimi Code", "moon", .workbuddy),
        ("musecode", "Muse Code", "music.note", .reasonIncluded),
        ("cmdcode", "Command Code", "terminal", .workbuddy)
    ].map { Tool(id: $0.0, rawValue: $0.1, icon: $0.2, schema: $0.3) } + [.reserve]

    var aliases: [String] {
        switch id {
        case "copilot": return ["copilot_cli", "github_copilot"]
        case "qoder": return ["qoder_ide"]
        default: return []
        }
    }
    var ledgerIDs: [String] { id == "qoder" ? ["qoder_ide"] : [id] + aliases }

    static func selected(_ selection: Tool, in visible: [Tool]) -> [Tool] {
        selection == .all ? visible : visible.filter { $0 == selection }
    }
}

// Only explicit tool IDs and display/order overrides are persisted, never usage.
enum ToolVisibility: String, CaseIterable, Identifiable {
    case automatic, shown, hidden
    var id: String { rawValue }
    var title: String { switch self { case .automatic: "自动"; case .shown: "显示"; case .hidden: "隐藏" } }
}
struct ToolPreferences {
    static let orderKey = "luma.tools.order.v1"
    static let visibilityKey = "luma.tools.visibility.v1"
    private(set) var order: [Tool]
    private var overrides: [String: ToolVisibility]

    init(ids: [String] = [], visibility: [String: String] = [:]) {
        let byID = Dictionary(uniqueKeysWithValues: Tool.registry.map { ($0.id, $0) })
        var seen = Set<String>()
        order = (ids + Tool.registry.map(\.id)).compactMap { id in
            guard let tool = byID[id], seen.insert(id).inserted else { return nil }
            return tool
        }
        overrides = visibility.reduce(into: [:]) { result, entry in
            if byID[entry.key] != nil, let mode = ToolVisibility(rawValue: entry.value), mode != .automatic { result[entry.key] = mode }
        }
    }
    init(defaults: UserDefaults) {
        self.init(ids: defaults.stringArray(forKey: Self.orderKey) ?? [], visibility: defaults.dictionary(forKey: Self.visibilityKey) as? [String: String] ?? [:])
    }
    func save(to defaults: UserDefaults) {
        defaults.set(order.map(\.id), forKey: Self.orderKey)
        defaults.set(overrides.mapValues(\.rawValue), forKey: Self.visibilityKey)
    }
    func mode(_ tool: Tool) -> ToolVisibility { overrides[tool.id] ?? .automatic }
    func visible(active: Set<Tool>) -> [Tool] {
        order.filter { mode($0) == .shown || (mode($0) == .automatic && active.contains($0)) }
    }
    mutating func set(_ mode: ToolVisibility, for tool: Tool) {
        guard order.contains(tool) else { return }
        overrides[tool.id] = mode == .automatic ? nil : mode
    }
    mutating func move(_ tool: Tool, by offset: Int) {
        guard let index = order.firstIndex(of: tool), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
    }
}
enum Period: String, CaseIterable, Identifiable {
    case today = "今日", week = "本周", month = "本月"
    var id: String { rawValue }
    var key: String { switch self { case .today: "today"; case .week: "week"; case .month: "month" } }
}
enum Page: String, CaseIterable, Identifiable {
    case overview = "概览", models = "模型", history = "额度历史", trends = "趋势", projects = "项目"
    var id: String { rawValue }
}

// Decode only the statistical fields used by Luma. Unknown fields are ignored.
private struct Performance: Decodable, Equatable {
    let tps, ttft, n, o, g: Double?
    let models: [String: ModelPerformance]?
    var speed: Double? { (n ?? 0) > 0 ? valid(tps) : nil }
    func model(_ name: String) -> ModelPerformance? {
        if let exact = models?[name] { return exact }
        func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let matches = models?.filter { key($0.key) == key(name) } ?? [:]
        return matches.count == 1 ? matches.first?.value : nil
    }
}
private struct ModelPerformance: Decodable, Equatable {
    let tps, ttft, n: Double?
    var speed: Double? { (n ?? 0) > 0 ? valid(tps) : nil }
}
private struct ModelStat: Decodable, Equatable {
    let name: String?
    let cost_partial: Bool?
    let `in`, out, cr, cw, cached, thoughts, reason, tokens, cost, cost_cny, credits: Double?
}
private struct RangeStat: Decodable, Equatable {
    let `in`, out, cr, cw, cached, thoughts, reason, tokens, hit, cost, cost_cny, credits: Double?
    let sessions, calls, requests, usage_calls: Double?
    let coverage: String?
    let usage_available, cost_partial: Bool?
    let models: [ModelStat]?
    let perf: Performance?
    func hasPositiveCounters(_ tool: Tool) -> Bool {
        if positive(sessions, calls, requests, usage_calls, credits) { return true }
        switch tool.schema {
        case .claude, .reasonIncluded: return positive(self.in, out, cr, cw)
        case .codex, .qoderIDE: return positive(self.in, cached, out)
        case .gemini: return positive(self.in, cached, out, thoughts)
        case .grok: return usage_available == true ? positive(self.in, out, cr, cw, reason) : positive(tokens)
        case .workbuddy, .provider: return positive(self.in, out, cr, cw, reason, tokens)
        case .qoderWork: return positive(self.in, out)
        case .qoderCLI: return usage_available == true && positive(self.in, out, cr, cw)
        case .outputOnly: return positive(out, reason)
        case .activityOnly, nil: return false
        }
    }
}
private struct PeriodRanges: Decodable, Equatable {
    let today, week, month: RangeStat?
    subscript(_ period: Period) -> RangeStat? {
        switch period { case .today: today; case .week: week; case .month: month }
    }
}
private struct UsageEnvelope: Decodable { let ranges: PeriodRanges? }
private struct QuotaReading: Decodable {
    let id, title: String?
    let used_pct, reset, window_minutes, window_type, used_percent, end_time_ms: Double?
    let usage_known: Bool?
}
private struct QuotaPayload: Decodable {
    let available, stale: Bool?
    let status: String?
    let updated, remaining_pct, remaining, expires_at: Double?
    let windows: [QuotaReading]?
    let usage: UsageEnvelope?
}
private struct ReserveQuotaReading: Decodable {
    let used_percent, resets_at, window_minutes, updated: Double?
    let stale: Bool?
}
private struct BalanceSegment: Decodable {
    let unit: String?
}
private struct Provider: Decodable {
    let segments: [BalanceSegment]?
    let ranges, reserve_ranges: PeriodRanges?
    let reserve_quota: ReserveQuotaReading?
    let q5, q7, qf, q5_reset, q7_reset, qf_reset, p5, pw, r5, rw, q_updated, pct, reset: Double?
    let q5_stale, q7_stale, qf_stale, p5_stale, pw_stale: Bool?
    let window: String?
    let available, stale: Bool?
    let updated, remaining_pct, remaining, expires_at, balance_usd: Double?
    let windows: [QuotaReading]?
    var quota: QuotaPayload?
    let usage: UsageEnvelope?
    var effectiveRanges: PeriodRanges? { ranges ?? usage?.ranges ?? quota?.usage?.ranges }
}
private struct ToolKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}
private struct RegisteredStats<Value: Decodable & Sendable>: Decodable, Sendable {
    let entries: [Tool: Value]
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: ToolKey.self)
        var result: [Tool: Value] = [:]
        for tool in Tool.registry {
            // Isolate incompatible providers; never enumerate arbitrary root keys.
            let ids = Value.self == [String: LedgerDay].self ? tool.ledgerIDs : [tool.id] + tool.aliases
            for id in ids {
                if let value = try? container.decode(Value.self, forKey: ToolKey(stringValue: id)) {
                    result[tool] = value
                    break
                }
            }
        }
        entries = result
    }
}
private typealias Payload = RegisteredStats<Provider>
private struct ScanErrors: Decodable { let _errors: RegisteredStats<String>? }
private func valid(_ value: Double?) -> Double? {
    guard let value, value.isFinite, value >= 0 else { return nil }; return value
}
private func positive(_ values: Double?...) -> Bool { values.contains { (valid($0) ?? 0) > 0 } }
private func sumFields(_ values: Double?...) -> Double? {
    let known = values.compactMap(valid)
    guard known.count == values.count else { return nil }; return valid(known.reduce(0,+))
}
private func ratio(_ numerator: Double?, _ denominator: Double?) -> Double? {
    guard let n = valid(numerator), let d = valid(denominator), d > 0, n <= d else { return nil }; return n/d
}
private func timestamp(_ value: Double?) -> Date? {
    guard let value = valid(value), value > 0, value < 253402300800 else { return nil }
    return Date(timeIntervalSince1970: value)
}
struct Price {
    var usd: Double? = nil
    var cny: Double? = nil
    var usdPartial = false
    var text: String { usd.map { String(format: "$%.2f", $0) + (usdPartial ? "（部分）" : "") } ?? "—" }
    // 仅按界面展示的美元金额排序，不换算其他币种。
    var sortableUSD: Double? { usd }
    // 摘要和账本覆盖重叠，只补缺失币种，不叠加两份历史费用。
    func fillingMissing(from older: Price) -> Price {
        Price(usd: usd ?? older.usd, cny: cny ?? older.cny,
              usdPartial: usdPartial || (usd == nil && older.usd != nil))
    }
    static func subtotal(_ prices: [Price]) -> Price {
        func total(_ values: [Double?]) -> Double? { let v = values.compactMap { $0 }; return v.isEmpty ? nil : valid(v.reduce(0,+)) }
        return Price(usd: total(prices.map(\.usd)), cny: total(prices.map(\.cny)), usdPartial: prices.contains(where: \.usdPartial))
    }
}
struct NativeAPIPricing: Decodable, Sendable {
    private struct Rate: Decodable, Sendable {
        let `in`, out, cache_read: Double?
        let canonical_slug: String?
    }
    private let models: [String: Rate]
    private let modelIDs: [String: String]

    private enum CodingKeys: String, CodingKey { case models }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(models: try fields.decode([String: Rate].self, forKey: .models))
    }

    private init(models: [String: Rate]) {
        self.models = models
        var candidates: [String: Set<String>] = [:]
        for (id, rate) in models where !id.hasPrefix("~") {
            if let leaf = id.split(separator: "/").last {
                candidates[String(leaf), default: []].insert(id)
            }
            // Batch and other special variants may share the standard model's slug.
            if let slug = rate.canonical_slug, !id.contains(":") {
                candidates[slug, default: []].insert(id)
                if let leaf = slug.split(separator: "/").last {
                    candidates[String(leaf), default: []].insert(id)
                }
            }
        }
        modelIDs = candidates.compactMapValues { $0.count == 1 ? $0.first : nil }
    }

    static let bundled: Self? = {
        func read(_ name: String) -> Self? {
            guard let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Collector"),
                  let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(Self.self, from: data)
        }
        let catalog = read("pricing")
        let overrides = read("pricing_overrides")
        guard catalog != nil || overrides != nil else { return nil }
        let models = (catalog?.models ?? [:]).merging(overrides?.models ?? [:]) { base, override in
            Rate(in: override.in ?? base.in, out: override.out ?? base.out,
                 cache_read: override.cache_read ?? base.cache_read,
                 canonical_slug: base.canonical_slug)
        }
        return Self(models: models)
    }()

    func usd(for event: NativeUsage.Event) -> Double? {
        // 缓存写入或长上下文可能适用专用费率，只有合计计数时保留缺失。
        guard event.cacheWrite == 0,
              let name = event.model?.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-"),
              let id = models[name] != nil ? name : modelIDs[name],
              let rate = models[id] else { return nil }
        // Codex 的主采集路径会逐请求处理专用价和去重。离线回退仅支持已核实的标准费率。
        let standardOpenAI = ["openai/gpt-6.2-sol", "openai/gpt-6-luna"].contains(id)
        if event.tool == "codex" && (!standardOpenAI || event.input + event.cacheRead > 272_000) {
            return nil
        }
        func amount(_ count: Int, _ rate: Double?) -> Double? {
            if count == 0 { return 0 }
            return valid(rate).flatMap { $0 > 0 ? Double(count) * $0 / 1_000_000 : nil }
        }
        guard let input = amount(event.input, rate.in), let output = amount(event.output, rate.out),
              let cache = amount(event.cacheRead, rate.cache_read) else { return nil }
        return valid(input + output + cache).flatMap { $0 > 0 ? $0 : nil }
    }
}

private func isDisplayModel(_ name: String) -> Bool {
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return normalized != "<synthetic>" && normalized != "合成"
}
struct Model: Identifiable {
    let id: String, name: String, tool: Tool
    let tokens: Double?, input: Double?, output: Double?, price: Price, speed: Double?, ttft: Double?, cache: Double?
    var cacheInput: Double? = nil

    static func mergingAliases(_ rows: [Model]) -> [Model] {
        // 摘要可能记录展示名，本机日志则记录模型 ID。统一空格和大小写，保留版本号等标识。
        let grouped = Dictionary(grouping: rows.filter { isDisplayModel($0.name) }) { row in
            row.name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-")
        }
        return grouped.keys.sorted().compactMap { key in
            grouped[key].flatMap { combined($0, preferredName: key) }
        }
    }

    private static func combined(_ rows: [Model], preferredName: String) -> Model? {
        guard let first = rows.first(where: { $0.name == preferredName }) ?? rows.first else { return nil }
        guard rows.count > 1 else { return first }
        func sum(_ field: KeyPath<Model, Double?>) -> Double? {
            let values = rows.compactMap { $0[keyPath: field] }
            return values.isEmpty ? nil : valid(values.reduce(0, +))
        }
        var price = Price.subtotal(rows.map(\.price))
        if price.usd != nil && rows.contains(where: {
            $0.price.usd == nil && positive($0.tokens, $0.input, $0.output, $0.price.cny)
        }) {
            price.usdPartial = true
        }
        let measuredCache = rows.compactMap { row -> (hits: Double, input: Double)? in
            guard let cache = row.cache, let input = row.cacheInput else { return nil }
            return (cache * input, input)
        }
        let cacheInput = measuredCache.reduce(0) { $0 + $1.input }
        let hits = measuredCache.reduce(0) { $0 + $1.hits }
        return Model(id: first.id, name: first.name, tool: first.tool,
                     tokens: sum(\.tokens), input: sum(\.input), output: sum(\.output), price: price,
                     speed: rows.lazy.compactMap(\.speed).first, ttft: rows.lazy.compactMap(\.ttft).first,
                     cache: ratio(hits, cacheInput), cacheInput: cacheInput)
    }
}
struct Summary {
    var models: [Model] = []
    var tokens: Double? = nil // millions, for display
    var price = Price()
    var speed: Double? = nil
    var cache: Double? = nil
    var knownTools = 0
    var pricedTools = 0
    var sessions: Double? = nil
    var credits: Double? = nil
    var partialOutput: Double? = nil
}
struct QuotaWindow {
    let remaining: Double, reset: Date?, updated: Date?, stale: Bool
    var maximumAge: TimeInterval? = nil
    func isStale(at now: Date) -> Bool {
        guard let updated, updated <= now, !stale, reset.map({ $0 > now }) ?? true else { return true }
        return maximumAge.map { now.timeIntervalSince(updated) > $0 } ?? false
    }
    var isStale: Bool { isStale(at: Date()) }
    var resetText: String { reset.map { "重置 " + dateTime($0) } ?? "重置时间未知" }
    var status: String { isStale ? "可能过期" : (maximumAge == nil ? "历史记录" : "最近读数") }
}
struct NamedQuota: Identifiable {
    let id, label: String
    let window: QuotaWindow
}
struct Quota {
    let short, week: QuotaWindow?
    var extra: [NamedQuota] = []
    var balance: String? = nil
    var historical = false
    var windows: [NamedQuota] {
        [short.map { NamedQuota(id: "5h", label: "5 小时", window: $0) }, week.map { NamedQuota(id: "week", label: "每周", window: $0) }].compactMap { $0 } + extra
    }
    var primary: NamedQuota? { windows.first }
}
// Calendar periods follow the producer's local date convention (Monday week start).
struct ReportRange {
    let start: Date, end: Date, now: Date, calendar: Calendar
    init(_ period: Period, now: Date = Date(), calendar: Calendar = .current) {
        var cal = calendar
        cal.firstWeekday = 2
        self.calendar = cal
        self.now = now
        let today = cal.startOfDay(for: now)
        end = cal.date(byAdding: .day, value: 1, to: today)!
        switch period {
        case .today: start = today
        case .week: start = cal.date(byAdding: .day, value: -((cal.component(.weekday, from: today) + 5) % 7), to: today)!
        case .month: start = cal.dateInterval(of: .month, for: today)!.start
        }
    }
    var days: [Date] {
        var result: [Date] = [], day = start
        while day < end { result.append(day); day = calendar.date(byAdding: .day, value: 1, to: day)! }
        return result
    }
    func key(_ day: Date) -> String {
        let c = calendar.dateComponents([.year,.month,.day], from: day)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    var label: String { "\(key(start)) – \(key(now)) · 本地日历" }
    func contains(_ date: Date) -> Bool { date >= start && date <= now }
}

// History contains remaining percentages, unlike the used percentages in last_usage.
private struct HistoryPoint: Decodable, Equatable {
    let timestamp: Double?
    let claudeFiveHourRemaining, claudeWeekRemaining, claudeFableWeekRemaining, codexWeekRemaining: Double?
}
private struct HistoryPayload: Decodable { let points: [HistoryPoint] }
enum HistorySeries: String, CaseIterable, Identifiable {
    case claudeShort = "Claude 5 小时", claudeWeek = "Claude 周", claudeFable = "Claude Fable 周", codexWeek = "Codex 周"
    var id: String { rawValue }
    var tool: Tool { self == .codexWeek ? .codex : .claude }
}
struct HistorySample: Identifiable {
    let id: Int, date: Date, remaining: Double
}
struct QuotaHistory {
    private var points: [HistoryPoint] = []
    var status = "历史文件不可用"
    fileprivate func hasDifferentSamples(from previous: Self) -> Bool { points != previous.points }
    static func decode(_ data: Data) -> Self {
        guard let payload = try? JSONDecoder().decode(HistoryPayload.self, from: data) else { return Self(status: "历史格式不兼容") }
        return Self(points: payload.points, status: "已读取")
    }
    func series(_ tool: Tool, visible: [Tool]) -> [HistorySeries] {
        Tool.selected(tool, in: visible).flatMap { t in HistorySeries.allCases.filter { $0.tool == t } }
    }
    func hasHistory(_ tool: Tool, now: Date = Date()) -> Bool {
        HistorySeries.allCases.contains { $0.tool == tool && samples($0).contains { $0.date <= now } }
    }
    func samples(_ series: HistorySeries, range: ReportRange? = nil) -> [HistorySample] {
        points.enumerated().compactMap { index, p -> HistorySample? in
            let value: Double?
            switch series {
            case .claudeShort: value = p.claudeFiveHourRemaining
            case .claudeWeek: value = p.claudeWeekRemaining
            case .claudeFable: value = p.claudeFableWeekRemaining
            case .codexWeek: value = p.codexWeekRemaining
            }
            guard let date = timestamp(p.timestamp), range?.contains(date) ?? true,
                  let v = valid(value), v <= 100 else { return nil }
            return HistorySample(id: index, date: date, remaining: v/100)
        }.sorted { $0.date < $1.date }
    }
}

// Ledger fields are raw token counts. Codex in includes cached, out includes reason.
// Costs are estimated USD (cost) and native CNY (cost_cny), never converted here.
private struct LedgerProjectNames: Decodable, Equatable {
    let names: [String]
    init(from decoder: Decoder) throws {
        names = (try? decoder.singleValueContainer().decode([String].self)) ?? []
    }
}
private struct LedgerDay: Decodable, Equatable {
    let `in`, out, cr, cw, reason, thoughts, total_tokens, cost, cost_cny, credits, sessions, calls, requests: Double?
    let projects: LedgerProjectNames?
    let cost_partial: Bool?
    func tokens(_ tool: Tool) -> Double? {
        let total: Double?
        switch tool.schema {
        case .claude, .reasonIncluded: total = sumFields(self.in, out, cr, cw)
        case .codex, .qoderIDE, .qoderWork: total = sumFields(self.in, out)
        case .gemini: total = sumFields(self.in, out, thoughts)
        case .workbuddy: total = sumFields(self.in, out, cr, cw, reason ?? 0)
        case .grok, .provider: total = sumFields(self.in, out, cr, cw, reason) ?? valid(total_tokens)
        case .qoderCLI: total = sumFields(self.in, out, cr, cw)
        case .outputOnly, .activityOnly, nil: return nil
        }
        return total == 0 && positive(credits) ? nil : total
    }
    func hasPositiveCounters(_ tool: Tool) -> Bool {
        if positive(credits, sessions, calls, requests) { return true }
        switch tool.schema {
        case .claude, .reasonIncluded: return positive(self.in, out, cr, cw)
        case .codex, .qoderIDE, .qoderWork: return positive(self.in, out)
        case .gemini: return positive(self.in, out, thoughts)
        case .grok, .workbuddy, .provider: return positive(self.in, out, cr, cw, reason)
        case .qoderCLI: return positive(self.in, out, cr, cw)
        case .outputOnly: return positive(out, reason)
        case .activityOnly, nil: return false
        }
    }
    func hasUsage(_ tool: Tool) -> Bool { hasPositiveCounters(tool) || positive(cost, cost_cny) }
    func hasCreditActivity(_ tool: Tool) -> Bool { hasPositiveCounters(tool) && tokens(tool) == nil }
    func price(_ tool: Tool) -> Price {
        let total = tokens(tool)
        func known(_ v: Double?) -> Double? { valid(v).flatMap { $0 > 0 || total == 0 ? $0 : nil } }
        return Price(usd: known(cost), cny: known(cost_cny), usdPartial: cost_partial == true && known(cost) != nil)
    }
}
private struct LedgerPayload: Decodable { let tools: RegisteredStats<[String: LedgerDay]> }
private struct CollectorProjection: Decodable {
    let version: Int, captured: Double
    let usage: Payload
    let ledger: LedgerPayload
    let errors: [String: String]
}
struct DailyStat: Identifiable {
    let date: Date, tokens: Double?, price: Price, knownTools: Int, pricedTools: Int, expectedTools: Int
    let creditActivity: Bool
    var id: Date { date }
    var isActive: Bool { (tokens ?? 0) > 0 || creditActivity }
    var activity: String {
        if isActive { return knownTools == expectedTools ? "活跃" : tokens == nil ? "活跃（Token 未知）" : "活跃（部分缺失）" }
        guard tokens != nil else { return "缺失" }
        return knownTools == expectedTools ? "无活动" : "部分缺失"
    }
}
struct ProjectActivity: Identifiable {
    let tool: Tool
    let name: String
    let dates: Set<Date>
    var id: String { tool.id + ":" + name }
    var lastActive: Date? { dates.max() }
}
// Project statistics are independent of the name-only activity ledger.
struct ProjectSummary: Identifiable {
    let path: String
    let dates: Set<Date>
    let sessions: Int, tokens: Double?, cost: Double?, models: [String], tools: [Tool]
    var lastActive: Date? { dates.max() }
    var id: String { path }
    var displayName: String { (path as NSString).lastPathComponent }
    var tokenText: String { token(tokens.map { $0 / 1_000_000 }) }
    var priceText: String { Price(usd: cost).text }
    var sourceText: String { tools.map(\.rawValue).joined(separator: "、") }
    var sessionText: String { sessions.formatted() }
}

// The producer's token_total uses the same five counters for Claude and Codex
// cache days and models. Omitted counters are zero, but an entirely missing or
// malformed counter set is not evidence of zero usage.
private struct ProjectCounters: Decodable, Hashable {
    let tokens: Double?
    private enum CodingKeys: String, CodingKey { case `in`, out, cr, cw, reason }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let keys: [CodingKeys] = [.in, .out, .cr, .cw, .reason]
        var counts: [Double] = []
        for key in keys where c.contains(key) {
            guard let n = try? c.decode(Int.self, forKey: key), n >= 0 else { tokens = nil; return }
            counts.append(Double(n))
        }
        tokens = counts.isEmpty ? nil : valid(counts.reduce(0, +))
    }
}
private struct CachedProjectDay: Decodable, Hashable {
    let tokens: Double?, cost: Double?, models: [String: ProjectCounters]
    private enum CodingKeys: String, CodingKey { case cost, models }
    init(from decoder: Decoder) throws {
        let count = try ProjectCounters(from: decoder).tokens
        tokens = count
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let usd = valid(try? c.decode(Double.self, forKey: .cost))
        cost = usd.flatMap { $0 > 0 || count == 0 ? $0 : nil }
        models = (try? c.decode([String: ProjectCounters].self, forKey: .models)) ?? [:]
    }
}
private struct CachedProjectEntry: Decodable, Hashable {
    let proj: String?, days: [String: CachedProjectDay]?
    // Each cache entry is one session, per _PROJECT_SOURCES. Its key is not retained.
}
private struct ProjectContribution {
    let tool: Tool, path: String, date: Date, session: Int
    let day: CachedProjectDay
}

enum ProjectSort: String, CaseIterable, Identifiable {
    case date = "最近活动", tokens = "Token", cost = "估算成本", sessions = "会话数"
    var id: String { rawValue }
    func compare(_ a: ProjectSummary, _ b: ProjectSummary, descending: Bool) -> Bool {
        func ordered<T: Comparable>(_ x: T?, _ y: T?) -> Bool {
            guard let x else { return y == nil && a.path < b.path }
            guard let y else { return true }
            return x == y ? a.path < b.path : (descending ? x > y : x < y)
        }
        switch self {
        case .date: return ordered(a.lastActive, b.lastActive)
        case .tokens: return ordered(a.tokens, b.tokens)
        case .cost: return ordered(a.cost, b.cost)
        case .sessions: return ordered(a.sessions, b.sessions)
        }
    }
}

struct ProjectStatistics {
    // Grok needs reconciliation of two separate cache structures. WorkBuddy
    // requires record deduplication beyond the verified statistical fields.
    static let supported: [Tool] = [.claude, .codex]
    private var contributions: [ProjectContribution] = []
    private var entryHashes: [Tool: [Int]] = [:]
    var status = "项目统计缓存不可用"
    private(set) var availableTools: Set<Tool> = []

    private struct Cache: Decodable {
        let entries: [Tool: [CachedProjectEntry]]
        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: ToolKey.self)
            var result: [Tool: [CachedProjectEntry]] = [:]
            for tool in ProjectStatistics.supported {
                guard let source = try? root.nestedContainer(keyedBy: ToolKey.self, forKey: ToolKey(stringValue: tool.id)) else { continue }
                // Use entry identity only to assign an anonymous session number.
                // Never retain or publish the original cache entry keys.
                result[tool] = source.allKeys.compactMap { try? source.decode(CachedProjectEntry.self, forKey: $0) }
            }
            entries = result
        }
    }
    static func decode(_ data: Data, calendar: Calendar = .current) -> Self {
        guard let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return Self(status: "项目统计缓存格式不兼容") }
        return summarize(cache.entries, calendar: calendar)
    }
    private static func summarize(_ entries: [Tool: [CachedProjectEntry]], calendar: Calendar) -> Self {
        var result = Self(status: "项目统计缓存已读取")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        for tool in supported {
            var hashes: [Int] = []
            for (session, entry) in (entries[tool] ?? []).enumerated() {
                guard let path = entry.proj, path.hasPrefix("/"), !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                var validDays: [String: CachedProjectDay] = [:]
                for (key, day) in entry.days ?? [:] {
                    guard let date = formatter.date(from: key), formatter.string(from: date) == key else { continue }
                    result.contributions.append(ProjectContribution(tool: tool, path: path, date: date, session: session, day: day))
                    result.availableTools.insert(tool)
                    validDays[key] = day
                }
                if !validDays.isEmpty {
                    hashes.append(CachedProjectEntry(proj: path, days: validDays).hashValue)
                }
            }
            if !hashes.isEmpty { result.entryHashes[tool] = hashes.sorted() }
        }
        if result.contributions.isEmpty { result.status = "缓存无可归属的项目统计" }
        return result
    }
    private struct Manifest: Decodable {
        let shards: [Tool: ShardFiles]
        private enum CodingKeys: String, CodingKey { case format, shards }
        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: CodingKeys.self)
            if root.contains(.format), try root.decode(Int.self, forKey: .format) != 1 { throw CacheError.invalid }
            let sources = try root.nestedContainer(keyedBy: ToolKey.self, forKey: .shards)
            var result: [Tool: ShardFiles] = [:]
            for tool in ProjectStatistics.supported {
                if let files = try? sources.decode(ShardFiles.self, forKey: ToolKey(stringValue: tool.id)) {
                    result[tool] = files
                }
            }
            shards = result
        }
    }
    private enum ShardFiles: Decodable {
        case direct(String), buckets([String])
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let name = try? c.decode(String.self) { self = .direct(name) }
            else { self = .buckets(try c.decode([String].self)) }
        }
    }
    private struct Bucket: Decodable {
        let items: [Item]
        struct Item: Decodable {
            let position: Int, key: String, entry: CachedProjectEntry
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                position = try c.decode(Int.self)
                key = try c.decode(String.self)
                entry = try c.decode(CachedProjectEntry.self)
                guard position >= 0, !key.isEmpty, c.isAtEnd else { throw CacheError.invalid }
            }
        }
    }
    private enum CacheError: Error { case invalid }
    private static func safeName(_ name: String, tool: Tool) -> Bool {
        name.hasPrefix(tool.id + ".") && name.hasSuffix(".json") && !name.contains("..") &&
        name.utf8.count <= 255 && name.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }
    }
    // Anchor reads to one directory descriptor; do not resolve manifest input as a URL.
    // O_NONBLOCK prevents a substituted FIFO from blocking before fstat rejects it.
    private static func readFile(_ name: String, directory: Int32, limit: Int) throws -> Data {
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CacheError.invalid }
        defer { close(fd) }
        var before = stat(), after = stat(), named = stat()
        func same(_ a: stat, _ b: stat) -> Bool {
            a.st_dev == b.st_dev && a.st_ino == b.st_ino && a.st_size == b.st_size &&
            a.st_mtimespec.tv_sec == b.st_mtimespec.tv_sec && a.st_mtimespec.tv_nsec == b.st_mtimespec.tv_nsec &&
            a.st_ctimespec.tv_sec == b.st_ctimespec.tv_sec && a.st_ctimespec.tv_nsec == b.st_ctimespec.tv_nsec
        }
        guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1,
              before.st_size >= 0, before.st_size <= limit else { throw CacheError.invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let data = try handle.read(upToCount: Int(before.st_size) + 1) ?? Data()
        guard data.count == before.st_size, fstat(fd, &after) == 0, same(before, after),
              fstatat(directory, name, &named, AT_SYMLINK_NOFOLLOW) == 0, same(before, named) else { throw CacheError.invalid }
        return data
    }
    static func read(source: URL = LocalSnapshot.defaultDirectory) -> Self {
        // 不跟随统计目录、缓存目录及缓存文件的符号链接。
        let root = open(source.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { return Self() }
        defer { close(root) }
        let cache = openat(root, "cache", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard cache >= 0 else { return Self() }
        defer { close(cache) }
        let directory = openat(cache, "scan_cache.d", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return Self() }
        defer { close(directory) }
        return readManifest(directory: directory, calendar: .current)
    }
    static func read(directory url: URL, calendar: Calendar = .current) -> Self {
        let directory = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return Self() }
        defer { close(directory) }
        return readManifest(directory: directory, calendar: calendar)
    }
    private static func readManifest(directory: Int32, calendar: Calendar) -> Self {
        let manifestLimit = 1024 * 1024
        guard let data = try? readFile("manifest.json", directory: directory, limit: manifestLimit),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { return Self() }
        var remaining = 256 * 1024 * 1024
        var entries: [Tool: [CachedProjectEntry]] = [:]
        var incomplete = false
        let decoder = JSONDecoder()
        for tool in supported {
            do {
                guard let files = manifest.shards[tool] else { throw CacheError.invalid }
                func shard(_ name: String) throws -> Data {
                    guard safeName(name, tool: tool) else { throw CacheError.invalid }
                    let bytes = try readFile(name, directory: directory, limit: remaining)
                    remaining -= bytes.count
                    return bytes
                }
                switch files {
                case .direct(let name):
                    entries[tool] = Array(try decoder.decode([String: CachedProjectEntry].self, from: shard(name)).values)
                case .buckets(let names):
                    guard !names.isEmpty, names.allSatisfy({ safeName($0, tool: tool) }) else { throw CacheError.invalid }
                    var byKey: [String: Bucket.Item] = [:]
                    var seen = Set<String>()
                    for name in names where seen.insert(name).inserted {
                        let bucket = try decoder.decode(Bucket.self, from: shard(name))
                        for item in bucket.items {
                            // Match producer's position ordering; ambiguous same-position duplicates
                            // invalidate the source instead of counting or choosing arbitrarily.
                            if let old = byKey[item.key] {
                                if item.position == old.position {
                                    guard item.entry == old.entry else { throw CacheError.invalid }
                                    continue
                                }
                                if item.position < old.position { continue }
                            }
                            byKey[item.key] = item
                        }
                    }
                    entries[tool] = byKey.values.map(\.entry)
                }
            } catch {
                // A missing or damaged bucket invalidates that source, not the other source.
                incomplete = true
            }
        }
        var result = summarize(entries, calendar: calendar)
        guard let latest = try? readFile("manifest.json", directory: directory, limit: manifestLimit), latest == data else {
            return Self(status: "项目统计缓存正在更新，请重读")
        }
        if incomplete { result.status = entries.isEmpty ? "项目统计缓存不可用" : "项目统计缓存部分可用（分片缺失或无效）" }
        return result
    }
    var recordCount: Int { contributions.count }
    fileprivate func hasDifferentData(from previous: Self) -> Bool { entryHashes != previous.entryHashes }
    func hasActivity(_ tool: Tool, now: Date = Date()) -> Bool {
        contributions.contains { $0.tool == tool && $0.date <= now }
    }
    func rows(_ tool: Tool, range: ReportRange?, visible: [Tool], now: Date = Date()) -> [ProjectSummary] {
        let selected = Tool.selected(tool, in: visible)
        let records = contributions.filter { selected.contains($0.tool) && (range?.contains($0.date) ?? ($0.date <= now)) }
        return Dictionary(grouping: records, by: \.path).map { path, parts in
            // Do not silently treat unknown fields as zero or convert CNY.
            func total(_ values: [Double?]) -> Double? {
                let known = values.compactMap { $0 }
                return known.count == values.count ? valid(known.reduce(0, +)) : nil
            }
            let tools = selected.filter { tool in parts.contains { $0.tool == tool } }
            let sessions = tools.reduce(0) { count, tool in count + Set(parts.filter { $0.tool == tool }.map(\.session)).count }
            var modelTotals: [String: Double] = [:]
            for part in parts {
                for (name, usage) in part.day.models where !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isDisplayModel(name) {
                    modelTotals[name, default: 0] += usage.tokens ?? 0
                }
            }
            let models = modelTotals.keys.sorted { a, b in
                modelTotals[a] == modelTotals[b] ? a < b : modelTotals[a]! > modelTotals[b]!
            }
            return ProjectSummary(path: path, dates: Set(parts.map(\.date)), sessions: sessions,
                                  tokens: total(parts.map { $0.day.tokens }), cost: total(parts.map { $0.day.cost }), models: models, tools: tools)
        }
    }
    static func filtered(_ rows: [ProjectSummary], query: String, sort: ProjectSort, descending: Bool) -> [ProjectSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter { row in
            q.isEmpty || ([row.path, row.displayName] + row.models + row.tools.map(\.rawValue)).contains { $0.localizedCaseInsensitiveContains(q) }
        }.sorted { sort.compare($0, $1, descending: descending) }
    }
}

private struct NativeCounts: Equatable {
    var input = 0.0, output = 0.0, cacheRead = 0.0, cacheWrite = 0.0
    var credits = 0.0
    private var recordedUSD = 0.0
    private var unpriced = false
    static func == (lhs: Self, rhs: Self) -> Bool {
        // 同一组费用以不同顺序求和时，允许浮点尾差。
        func sameTotal(_ a: Double, _ b: Double) -> Bool {
            abs(a - b) <= max(abs(a), abs(b)) * 1e-12
        }
        return lhs.input == rhs.input && lhs.output == rhs.output && lhs.cacheRead == rhs.cacheRead &&
            lhs.cacheWrite == rhs.cacheWrite && lhs.unpriced == rhs.unpriced &&
            sameTotal(lhs.credits, rhs.credits) && sameTotal(lhs.recordedUSD, rhs.recordedUSD)
    }
    var price: Price { Price(usd: recordedUSD > 0 ? valid(recordedUSD) : nil, usdPartial: unpriced && recordedUSD > 0) }
    var total: Double { input + output + cacheRead + cacheWrite }
    var tokens: Double? { total > 0 ? total : nil }
    var hasActivity: Bool { total > 0 || credits > 0 || recordedUSD > 0 }
    var cacheInput: Double { input + cacheRead + cacheWrite }
    var cacheRatio: Double? { ratio(cacheRead, cacheInput) }
    mutating func add(_ event: NativeUsage.Event) {
        input += Double(event.input); output += Double(event.output)
        cacheRead += Double(event.cacheRead); cacheWrite += Double(event.cacheWrite)
        credits += event.credits ?? 0
        if let usd = event.usd { recordedUSD += usd }
        else if event.input > 0 || event.output > 0 || event.cacheRead > 0 || event.cacheWrite > 0 || positive(event.credits) { unpriced = true }
    }
    mutating func add(_ other: Self) {
        input += other.input; output += other.output
        cacheRead += other.cacheRead; cacheWrite += other.cacheWrite
        credits += other.credits
        recordedUSD += other.recordedUSD
        unpriced = unpriced || other.unpriced
    }
}

struct DailyLedger {
    private var payload: LedgerPayload?
    private var collected: [Tool: [String: LedgerDay]] = [:]
    private var native: [Tool: [String: NativeCounts]] = [:]
    private var nativeModels: [Tool: [String: [String: NativeCounts]]] = [:]
    private var archiveDay: String?
    private var archiveDaily: [Tool: Summary] = [:]
    private var preferArchivedSummary = false
    var modified: Date?
    var status = "账本文件不可用"
    fileprivate func hasDifferentData(from previous: Self) -> Bool {
        native != previous.native || nativeModels != previous.nativeModels || collected != previous.collected ||
            payload?.tools.entries != previous.payload?.tools.entries || archiveDay != previous.archiveDay ||
            preferArchivedSummary != previous.preferArchivedSummary
    }
    mutating func addArchivedDay(_ day: String, summaries: [Tool: Summary], summaryDate: Date) {
        archiveDay = day
        archiveDaily = summaries
        preferArchivedSummary = modified.map { $0 < summaryDate } ?? true
    }
    func hasArchivedUsage(_ tool: Tool) -> Bool {
        payload?.tools.entries[tool]?.values.contains {
            positive($0.tokens(tool), $0.credits, $0.price(tool).usd, $0.price(tool).cny)
        } == true
    }
    fileprivate mutating func addCollected(_ data: LedgerPayload, tools: Set<Tool>) {
        collected = data.tools.entries.filter { tools.contains($0.key) }
        if !collected.isEmpty { status = "已读取" }
    }
    fileprivate mutating func preferCollectedCodex() {
        native.removeValue(forKey: .codex)
        nativeModels.removeValue(forKey: .codex)
    }
    fileprivate func hasUnpricedCollectedDays(_ tool: Tool, range: ReportRange) -> Bool {
        range.days.contains { day in
            guard let row = collected[tool]?[range.key(day)] else { return false }
            let price = row.price(tool)
            return price.usdPartial || (price.usd == nil && positive(row.tokens(tool), row.credits, price.cny))
        }
    }
    private func entries(_ tool: Tool) -> [String: LedgerDay] {
        (payload?.tools.entries[tool] ?? [:]).merging(collected[tool] ?? [:]) { old, new in
            new.hasUsage(tool) ? new : old
        }
    }
    mutating func addNative(_ events: [NativeUsage.Event], now: Date, pricing: NativeAPIPricing? = .bundled) {
        let range = ReportRange(.today, now: now)
        let sources = Dictionary(uniqueKeysWithValues: Tool.registry.map { ($0.id, $0) })
        for var event in events {
            guard let tool = sources[event.tool] else { continue }
            if event.usd == nil { event.usd = pricing?.usd(for: event) }
            let day = range.key(event.date)
            native[tool, default: [:]][day, default: NativeCounts()].add(event)
            if let model = event.model, isDisplayModel(model) {
                nativeModels[tool, default: [:]][day, default: [:]][model, default: NativeCounts()].add(event)
            }
        }
        if !native.isEmpty { status = "已读取" }
    }
    func independentSummary(_ tool: Tool, range: ReportRange, archived: Summary) -> Summary? {
        guard NativeUsage.toolIDs.contains(tool.id) else { return nil }
        var measured: [Double] = [], prices: [Price] = [], models: [String: NativeCounts] = [:]
        var local = NativeCounts(), hasNative = false
        for date in range.days {
            let day = range.key(date)
            let old = payload?.tools.entries[tool]?[day]
            if let tokens = old?.tokens(tool) { measured.append(tokens) }
            if let old { prices.append(old.price(tool)) }
            if let counts = native[tool]?[day] {
                hasNative = true
                local.add(counts)
                for (name, model) in nativeModels[tool]?[day] ?? [:] {
                    models[name, default: NativeCounts()].add(model)
                }
            }
        }
        var ledgerPrice = Price.subtotal(prices)
        if ledgerPrice.usd != nil && range.days.contains(where: {
            guard let row = payload?.tools.entries[tool]?[range.key($0)] else { return false }
            let price = row.price(tool)
            return price.usd == nil && positive(row.tokens(tool), row.credits, price.cny)
        }) { ledgerPrice.usdPartial = true }
        guard hasNative || archived.tokens != nil || !measured.isEmpty else { return nil }
        let useSummary = archived.tokens != nil && (preferArchivedSummary || measured.isEmpty)
        let history = useSummary ? archived.tokens.map { $0 * 1_000_000 } : (measured.isEmpty ? nil : measured.reduce(0, +))
        let historicalPrice = useSummary ? archived.price.fillingMissing(from: ledgerPrice) : ledgerPrice.fillingMissing(from: archived.price)
        if !hasNative {
            var result = archived
            result.tokens = useSummary ? archived.tokens : history.map { $0 / 1_000_000 }
            result.knownTools = result.tokens == nil ? 0 : 1
            result.price = historicalPrice
            result.pricedTools = historicalPrice.usd == nil ? 0 : 1
            return result
        }
        let total = local.tokens.map { ($0 + (history ?? 0)) / 1_000_000 } ?? history.map { $0 / 1_000_000 }
        let nativePrice = local.price
        var price = Price.subtotal([historicalPrice, nativePrice])
        if price.usd != nil && ((local.hasActivity && nativePrice.usd == nil) || (positive(history, archived.credits, historicalPrice.cny) && historicalPrice.usd == nil)) {
            price.usdPartial = true
        }
        let rows = models.keys.sorted().compactMap { name -> Model? in
            guard let m = models[name] else { return nil }
            return Model(id: "native-\(tool.id)-\(name)", name: name, tool: tool, tokens: m.tokens.map { $0 / 1_000_000 },
                         input: m.tokens.map { _ in m.input / 1_000_000 }, output: m.tokens.map { _ in m.output / 1_000_000 },
                         price: m.price, speed: nil, ttft: nil, cache: m.cacheRatio, cacheInput: m.cacheInput)
        }
        return Summary(models: rows + archived.models, tokens: total, price: price,
                       cache: history == nil ? local.cacheRatio : nil,
                       knownTools: total == nil ? 0 : 1, pricedTools: price.usd == nil ? 0 : 1,
                       credits: valid(local.credits + (archived.credits ?? 0)).flatMap { $0 > 0 ? $0 : nil })
    }
    static func decode(_ data: Data) -> Self {
        guard let p = try? JSONDecoder().decode(LedgerPayload.self, from: data) else { return Self(status: "账本格式不兼容") }
        return Self(payload: p, status: "已读取")
    }
    func hasActivity(_ tool: Tool, now: Date = Date()) -> Bool {
        let range = ReportRange(.today, now: now)
        let formatter = DateFormatter()
        formatter.calendar = range.calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = range.calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        if native[tool]?.values.contains(where: \.hasActivity) == true { return true }
        return entries(tool).contains { key, day in
            guard let date = formatter.date(from: key), range.key(date) == key, date < range.end else { return false }
            let price = day.price(tool)
            return day.hasPositiveCounters(tool) || positive(price.usd, price.cny)
        }
    }
    func projectActivity(_ tool: Tool, range: ReportRange?, visible: [Tool], now: Date = Date()) -> [ProjectActivity] {
        let calendarRange = range ?? ReportRange(.today, now: now)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendarRange.calendar
        formatter.timeZone = calendarRange.calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return Tool.selected(tool, in: visible).flatMap { source -> [ProjectActivity] in
            var datesByName: [String: Set<Date>] = [:]
            for (key, day) in entries(source) {
                guard let date = formatter.date(from: key), formatter.string(from: date) == key,
                      range?.contains(date) ?? (date <= now) else { continue }
                let names = day.projects?.names ?? []
                for name in names where !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    datesByName[name, default: []].insert(date)
                }
            }
            return datesByName.map { ProjectActivity(tool: source, name: $0.key, dates: $0.value) }
        }.sorted { a, b in
            if a.lastActive != b.lastActive { return (a.lastActive ?? .distantPast) > (b.lastActive ?? .distantPast) }
            return a.id < b.id
        }
    }
    func days(_ tool: Tool, range: ReportRange, visible: [Tool]) -> [DailyStat] {
        let tools = Tool.selected(tool, in: visible)
        let recorded = Dictionary(uniqueKeysWithValues: tools.map { ($0, entries($0)) })
        return range.days.map { day in
            let key = range.key(day)
            let entries = tools.map { t in (t, recorded[t]?[key], native[t]?[key]) }
            let totals = entries.map { tool, old, local -> (Double?, Price, Bool) in
                let current = collected[tool]?[key]
                let hasCurrent = current?.hasUsage(tool) ?? false
                let summary = key == archiveDay && !hasCurrent ? archiveDaily[tool] : nil
                let ledgerTokens = old?.tokens(tool)
                let useSummary = summary?.tokens != nil && (preferArchivedSummary || ledgerTokens == nil)
                let historical = useSummary ? summary?.tokens.map { $0 * 1_000_000 } : ledgerTokens
                let summaryPrice = summary?.price ?? Price()
                let ledgerPrice = old?.price(tool) ?? Price()
                let historicalPrice = useSummary ? summaryPrice.fillingMissing(from: ledgerPrice) : ledgerPrice.fillingMissing(from: summaryPrice)
                let historicalMissing = historicalPrice.usd == nil && positive(historical, old?.credits, summary?.credits, historicalPrice.cny)
                guard let local else { return (historical, historicalPrice, historicalMissing) }
                let nativePrice = local.price
                let nativeMissing = nativePrice.usd == nil && local.hasActivity
                var price = Price.subtotal([historicalPrice, nativePrice])
                if price.usd != nil && (nativeMissing || historicalMissing) { price.usdPartial = true }
                return (local.tokens.map { $0 + (historical ?? 0) } ?? historical, price, nativeMissing || historicalMissing)
            }
            let known = totals.compactMap(\.0)
            let prices = totals.map(\.1)
            var price = Price.subtotal(prices)
            if price.usd != nil && totals.contains(where: { $0.2 }) {
                price.usdPartial = true
            }
            let credits = entries.contains { $0.1?.hasCreditActivity($0.0) == true || ($0.2?.credits ?? 0) > 0 }
            return DailyStat(date: day, tokens: known.isEmpty ? nil : valid(known.reduce(0,+)).map { $0/1_000_000 }, price: price, knownTools: known.count, pricedTools: prices.filter { $0.usd != nil }.count, expectedTools: tools.count, creditActivity: credits)
        }
    }
}

struct LocalSnapshot: Sendable {
    private var payload: Payload? = nil
    private var failedTools: Set<Tool> = []
    private var collected: [Tool: Provider] = [:]
    private var collectedAt: Date?
    private(set) var collectionErrors: Set<String> = []
    var modified: Date? = nil
    var history = QuotaHistory()
    var ledger = DailyLedger()
    var projects = ProjectStatistics()
    var status = "尚未读取"
    private(set) var independent = false
    private var codexLogQuota: Quota?
    private(set) var nativeUsageUpdated: Date?
    var sourceLine: String {
        if let updated = [nativeUsageUpdated, collectedAt].compactMap({ $0 }).max() { return "本机统计更新于 \(dateTime(updated))" }
        if independent { return "统计保存在 ~/.luma" }
        guard let modified else { return "本地统计记录 · \(status)" }
        return "本地统计记录 · 更新于 \(dateTime(modified)) · 非实时"
    }
    static var defaultDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".luma", isDirectory: true)
    }
    static let retiredDirectoryPreferenceKey = "luma.statistics.directory.v1"
    static func read(directory: URL = defaultDirectory) -> LocalSnapshot {
        var s = readUsage(directory: directory)
        func stableData(_ name: String) -> (data: Data, modified: Date)? {
            let url = directory.appendingPathComponent(name)
            guard let before = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]), before.isRegularFile == true,
                  let modified = before.contentModificationDate, let data = try? Data(contentsOf: url),
                  let after = try? FileManager.default.attributesOfItem(atPath: url.path),
                  modified == after[.modificationDate] as? Date else { return nil }
            return (data, modified)
        }
        if let file = stableData("quota_history.json") { s.history = .decode(file.data) }
        if let file = stableData("ledger.json") {
            s.ledger = .decode(file.data)
            s.ledger.modified = file.modified
        }
        s.projects = .read(source: directory)
        return s
    }
    // 命令行诊断只读已保存的统计，不启动采集。
    static func readConfigured(base: URL = defaultDirectory) -> LocalSnapshot {
        readIndependent(in: base, native: try? NativeUsage.read(in: base), cutoff: HistoryImport.cutoff(in: base))
            .mergingCollector(ExtendedCollector.read(in: base), enabled: ExtendedCollector.Accounts.enabled(.standard))
    }
    // 迁移后只读取 Luma 的存档和本地采集结果，不回访导入来源。
    static func readIndependent(in directory: URL, native: NativeUsage?, cutoff: Date?, now: Date = Date()) -> LocalSnapshot {
        let archived = cutoff == nil ? LocalSnapshot() : read(directory: HistoryImport.archive(in: directory))
        return archived.mergingNative(native, cutoff: cutoff, now: now)
    }
    fileprivate var archivedUsageTools: Set<String> {
        Set(Tool.registry.filter { tool in
            ledger.hasArchivedUsage(tool) || Period.allCases.contains {
                let summary = rangeSummary(tool, $0)
                return positive(summary.tokens, summary.credits, summary.price.usd, summary.price.cny)
            }
        }.map(\.id))
    }
    fileprivate func mergingNative(_ native: NativeUsage?, cutoff: Date?, now: Date = Date()) -> LocalSnapshot {
        let coveredTools = cutoff == nil ? [] : archivedUsageTools
        var snapshot = self
        snapshot.independent = true
        if let modified = snapshot.modified, modified <= now {
            let day = ReportRange(.today, now: modified).key(modified)
            let summaries = Tool.registry.filter { NativeUsage.toolIDs.contains($0.id) }.map { tool in
                (tool, snapshot.rangeSummary(tool, .today))
            }
            snapshot.ledger.addArchivedDay(day, summaries: Dictionary(uniqueKeysWithValues: summaries), summaryDate: modified)
        }
        if let native {
            let events = native.events.values.filter { event in
                event.date <= now && (!coveredTools.contains(event.tool) || cutoff.map { event.date > $0 } != false)
            }
            snapshot.ledger.addNative(events, now: now)
            snapshot.nativeUsageUpdated = events.map(\.date).max()
            var quota = Quota(short: nil, week: nil)
            for sample in native.codexQuotaSamples where sample.date <= now {
                let window = QuotaWindow(remaining: 1 - sample.usedPercent / 100, reset: sample.reset,
                                         updated: sample.date, stale: false, maximumAge: 30 * 60)
                switch sample.windowMinutes {
                case 300: quota = Quota(short: window, week: quota.week, extra: quota.extra)
                case 10_080: quota = Quota(short: quota.short, week: window, extra: quota.extra)
                default:
                    quota.extra.append(NamedQuota(id: "codex-\(sample.windowMinutes)", label: "\(sample.windowMinutes) 分钟", window: window))
                }
            }
            if !quota.windows.isEmpty { snapshot.codexLogQuota = quota }
        }
        snapshot.status = snapshot.activeTools(now: now).isEmpty ? "尚无本地用量" : "已读取"
        return snapshot
    }
    func mergingCollector(_ data: Data?, enabled: Set<String>, now: Date = Date()) -> LocalSnapshot {
        guard let data, let incoming = try? JSONDecoder().decode(CollectorProjection.self, from: data),
              incoming.version == 1, let captured = timestamp(incoming.captured),
              captured <= now.addingTimeInterval(300) else { return self }
        let available = ExtendedCollector.localIDs.union(["codex"]).union(enabled.intersection(ExtendedCollector.connectedIDs))
        var current = LocalSnapshot()
        for (tool, record) in incoming.usage.entries where available.contains(tool.id) {
            var record = record
            if tool.id == "minimax", !enabled.contains(tool.id) { record.quota = nil }
            current.collected[tool] = record
        }
        let supported = Set(Tool.registry.filter { available.contains($0.id) })
        current.ledger.addCollected(incoming.ledger, tools: supported)
        let observed = current.activeTools(now: now)
        let useCanonicalCodex = current.collected[.codex] != nil &&
            (observed.contains(.codex) || observed.contains(.reserve))
        var updated = self
        updated.collected = current.collected.filter { observed.contains($0.key) }
        if useCanonicalCodex {
            updated.collected[.codex] = current.collected[.codex]
            updated.ledger.preferCollectedCodex()
        }
        updated.collectedAt = observed.isEmpty ? nil : captured
        updated.ledger.addCollected(incoming.ledger, tools: supported)
        updated.collectionErrors = Set(incoming.errors.keys.filter { available.contains($0) })
        updated.status = updated.activeTools(now: now).isEmpty ? "尚无本地用量" : "已读取"
        return updated
    }
    private static func readUsage(directory: URL) -> LocalSnapshot {
        let url = directory.appendingPathComponent("last_usage.json")
        do {
            let before = try url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard before.isRegularFile == true else { return LocalSnapshot(status: "记录不可用") }
            let data = try Data(contentsOf: url)
            let after = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
            guard before.contentModificationDate == after else { return LocalSnapshot(status: "文件正在更新，请重读") }
            return decode(data, modified: after)
        } catch { return LocalSnapshot(status: "记录无法读取") }
    }
    static func decode(_ data: Data, modified: Date? = nil) -> LocalSnapshot {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return LocalSnapshot(status: "记录格式不兼容") }
        let failed = Set((try? JSONDecoder().decode(ScanErrors.self, from: data))?._errors?.entries.keys.map { $0 } ?? [])
        let status = failed.isEmpty ? "已读取" : "统计读取失败：\(Tool.registry.filter { failed.contains($0) }.map(\.rawValue).joined(separator: "、"))"
        let snapshot = LocalSnapshot(payload: payload, failedTools: failed, modified: modified, status: status)
        let available = Tool.registry.contains { snapshot.ranges($0) != nil || snapshot.quota($0) != nil }
        guard available || !failed.isEmpty else { return LocalSnapshot(status: "无可用统计范围") }
        return snapshot
    }
    private func provider(_ tool: Tool, collectedFirst: Bool = true) -> Provider? {
        if collectedFirst, let local = collected[tool] { return local }
        return payload?.entries[tool == .reserve ? .codex : tool]
    }
    private func ranges(_ tool: Tool) -> PeriodRanges? {
        guard let p = provider(tool) else { return nil }
        if tool == .reserve { return collected[tool] != nil ? p.ranges : p.reserve_ranges }
        if tool.id == "grok_bot", let usage = p.quota?.usage?.ranges { return usage }
        return p.effectiveRanges
    }
    private func failed(_ tool: Tool) -> Bool { collected[tool] == nil && failedTools.contains(tool == .reserve ? .codex : tool) }
    func hasNewData(comparedTo previous: Self) -> Bool {
        if ledger.hasDifferentData(from: previous.ledger) || history.hasDifferentSamples(from: previous.history) ||
            projects.hasDifferentData(from: previous.projects) {
            return true
        }
        return Tool.registry.contains { tool in
            if ranges(tool) != previous.ranges(tool) { return true }
            let currentQuota = quota(tool), previousQuota = previous.quota(tool)
            let staleSuffix = " · 可能过期"
            func balance(_ quota: Quota?) -> String? {
                guard let text = quota?.balance else { return nil }
                return text.hasSuffix(staleSuffix) ? String(text.dropLast(staleSuffix.count)) : text
            }
            return balance(currentQuota) != balance(previousQuota) ||
                !(currentQuota?.windows ?? []).elementsEqual(previousQuota?.windows ?? []) { current, old in
                    current.id == old.id && current.label == old.label &&
                        current.window.remaining == old.window.remaining && current.window.reset == old.window.reset
                }
        }
    }
    func quota(_ tool: Tool) -> Quota? {
        if tool == .codex, let codexLogQuota { return codexLogQuota }
        guard let p = provider(tool) else { return nil }
        let historical = independent && collected[tool] == nil
        func window(_ used: Double?, _ reset: Double?, _ stale: Bool?, updated: Double? = nil) -> QuotaWindow? {
            guard let used = valid(used), used <= 100 else { return nil }
            return QuotaWindow(remaining: 1-used/100, reset: timestamp(reset), updated: timestamp(updated ?? p.q_updated),
                               stale: historical || stale == true, maximumAge: collected[tool] == nil ? nil : 30 * 60)
        }
        var q = Quota(short: nil, week: nil)
        switch tool.id {
        case "claude":
            q = Quota(short: window(p.q5,p.q5_reset,p.q5_stale), week: window(p.q7,p.q7_reset,p.q7_stale))
            if let fable = window(p.qf,p.qf_reset,p.qf_stale) { q.extra.append(NamedQuota(id: "fable", label: "Fable 周", window: fable)) }
        case "codex": q = Quota(short: window(p.p5,p.r5,p.p5_stale), week: window(p.pw,p.rw,p.pw_stale))
        case "codex_reserve":
            if let reserve = p.reserve_quota, let w = window(reserve.used_percent, reserve.resets_at, reserve.stale, updated: reserve.updated) {
                if reserve.window_minutes == 300 { q = Quota(short: w, week: nil) }
                else if reserve.window_minutes == 10080 { q = Quota(short: nil, week: w) }
                else { q.extra.append(NamedQuota(id: "reserve-cycle", label: "备用额度", window: w)) }
            }
        case "kimicode":
            q = Quota(short: window(p.p5,p.r5,p.p5_stale), week: nil)
            if let subscription = window(p.pw,p.rw,p.pw_stale) { q.extra.append(NamedQuota(id: "subscription", label: "订阅周期", window: subscription)) }
        case "grok":
            if let reading = window(p.pct,p.reset,p.stale) {
                if p.window == "week" { q = Quota(short: nil, week: reading) }
                else { q.extra.append(NamedQuota(id: "grok-cycle", label: p.window == "month" ? "每月" : "订阅额度", window: reading)) }
            }
        case "doubaowork":
            if let quota = p.quota, quota.status == "connected" {
                for reading in quota.windows ?? [] where reading.window_type == 1 || reading.window_type == 2 {
                    if let w = window(reading.used_percent, reading.end_time_ms.map { $0 / 1000 }, quota.updated.map { Date().timeIntervalSince1970 - $0 > 1800 }, updated: quota.updated) {
                        q.extra.append(NamedQuota(id: "doubao-\(reading.window_type!)", label: reading.window_type == 2 ? "7 天额度" : "当前时段", window: w))
                    }
                }
            }
        case "qwenwork":
            if p.available == true {
                if let remaining = valid(p.remaining_pct), remaining <= 100, let w = window(100-remaining,p.expires_at,p.stale,updated: p.updated) {
                    q.extra.append(NamedQuota(id: "personal", label: "个人额度", window: w))
                }
                if let amount = valid(p.remaining) {
                    let units = Set((p.segments ?? []).compactMap(\.unit))
                    let unit = units == ["credits"] ? " 积分" : units == ["requests"] ? " 次" : ""
                    let stale = historical || p.stale == true || (timestamp(p.updated).map { Date().timeIntervalSince($0) > 1800 } ?? true) || (timestamp(p.expires_at).map { $0 <= Date() } ?? false)
                    q.balance = "剩余 \(amount.formatted())\(unit)\(stale ? " · 可能过期" : "")"
                }
            }
        default:
            let nested = p.quota
            if p.available == true, let balance = valid(p.balance_usd) {
                let stale = historical || p.stale == true || (timestamp(p.updated).map { Date().timeIntervalSince($0) > 1800 } ?? true)
                q.balance = "余额 \(balance.formatted(.currency(code: "USD")))\(stale ? " · 可能过期" : "")"
            }
            if nested?.available == true || (nested == nil && p.available == true) {
                for (index, reading) in (nested?.windows ?? p.windows ?? []).enumerated() where reading.usage_known != false {
                    // Zed 的 cycle 是时间进度，不是使用额度。
                    guard !(tool.id == "zed" && reading.id == "zed-cycle"), let w = window(reading.used_pct,reading.reset,nested?.stale ?? p.stale,updated: nested?.updated ?? p.updated) else { continue }
                    let label = reading.title.flatMap { $0.isEmpty ? nil : $0 } ?? "额度"
                    let periodID = reading.window_minutes == 300 || reading.id == "5h" ? "5h" : reading.window_minutes == 10080 || reading.id == "week" ? "week" : nil
                    let id = periodID.flatMap { period in q.extra.contains { $0.id == period } ? nil : period } ?? "\(reading.id ?? "window")-\(index)"
                    q.extra.append(NamedQuota(id: id, label: label, window: w))
                }
            }
        }
        q.historical = historical
        return q.windows.isEmpty && q.balance == nil ? nil : q
    }
    func activeTools(now: Date = Date()) -> Set<Tool> {
        Set(Tool.registry.filter { tool in
            if quota(tool) != nil || history.hasHistory(tool, now: now) || ledger.hasActivity(tool, now: now) || projects.hasActivity(tool, now: now) { return true }
            // A previous snapshot can establish activity without being a valid
            // current-period total. Zero-only rows and name-only placeholders cannot.
            guard !failed(tool) else { return false }
            return Period.allCases.contains { period in
                let s = rangeSummary(tool, period)
                return ranges(tool)?[period]?.hasPositiveCounters(tool) == true || positive(s.tokens, s.price.usd, s.price.cny, s.speed) || s.models.contains {
                    positive($0.tokens, $0.input, $0.output, $0.price.usd, $0.price.cny, $0.speed, $0.ttft, $0.cache)
                }
            }
        })
    }
    func summary(_ tool: Tool, _ period: Period, visible: [Tool], now: Date = Date()) -> Summary {
        let range = ReportRange(period, now: now)
        let matchesPeriod = modified.map { ReportRange(period, now: $0).start == range.start } ?? true
        func part(_ source: Tool) -> Summary {
            var result: Summary
            if collected[source] != nil {
                result = collectedAt.map { ReportRange(period, now: $0).start == range.start } == true
                    ? rangeSummary(source, period) : Summary()
            } else {
                let archived = matchesPeriod ? rangeSummary(source, period) : Summary()
                result = independent ? ledger.independentSummary(source, range: range, archived: archived) ?? archived : archived
            }
            result.models = Model.mergingAliases(result.models)
            if result.price.usd != nil && collected[source] != nil && ledger.hasUnpricedCollectedDays(source, range: range) {
                result.price.usdPartial = true
            }
            return result
        }
        let tools = Tool.selected(tool, in: visible)
        if tool == .all {
            let parts = tools.map(part)
            let known = parts.compactMap(\.tokens)
            var price = Price.subtotal(parts.map(\.price))
            if price.usd != nil && parts.contains(where: { $0.price.usd == nil && positive($0.tokens, $0.credits, $0.partialOutput, $0.price.cny) }) {
                price.usdPartial = true
            }
            return Summary(models: parts.flatMap(\.models), tokens: known.isEmpty ? nil : valid(known.reduce(0,+)), price: price, knownTools: parts.reduce(0) { $0 + $1.knownTools }, pricedTools: parts.reduce(0) { $0 + $1.pricedTools })
        }
        return tools.isEmpty ? Summary() : part(tool)
    }
    private func rangeSummary(_ tool: Tool, _ period: Period) -> Summary {
        guard !failed(tool), let r = ranges(tool)?[period] else { return Summary() }
        let schema = tool.id == "grok_bot" && provider(tool)?.quota?.usage?.ranges != nil ? UsageSchema.provider : tool.schema
        let total: Double?
        let input: Double?
        switch schema {
        case .claude, .reasonIncluded:
            total = sumFields(r.in,r.out,r.cr,r.cw); input = sumFields(r.in,r.cr,r.cw)
        case .codex, .qoderIDE:
            total = sumFields(r.in,r.cached,r.out); input = sumFields(r.in,r.cached)
        case .gemini:
            total = sumFields(r.in,r.cached,r.out,r.thoughts); input = sumFields(r.in,r.cached)
        case .qoderWork:
            total = sumFields(r.in,r.out); input = valid(r.in)
        case .qoderCLI:
            total = r.usage_available == true ? sumFields(r.in,r.out,r.cr,r.cw) : nil
            input = r.usage_available == true ? sumFields(r.in,r.cr,r.cw) : nil
        case .outputOnly, .activityOnly:
            total = nil; input = nil
        case .grok:
            // 无用量记录时，上游 tokens 是上下文占用，不是消耗量。
            total = r.usage_available == true ? sumFields(r.in,r.out,r.cr,r.cw,r.reason) : nil
            input = r.usage_available == true ? sumFields(r.in,r.cr,r.cw) : nil
        case .workbuddy, .provider:
            let measured = sumFields(r.in,r.out,r.cr,r.cw,r.reason) ?? valid(r.tokens)
            total = r.coverage == "output_only" || (measured == 0 && positive(r.credits)) ? nil : measured
            input = total == nil ? nil : sumFields(r.in,r.cr,r.cw)
        case nil: return Summary()
        }
        // Grok's unavailable usage is not a measured zero. Positive usage with zero
        // cost can also be an unpriced model; do not interpret it as a free bill.
        func price(_ usd: Double?, _ cny: Double?, _ tokens: Double?) -> Price {
            let u = valid(usd), c = valid(cny)
            return Price(usd: u.flatMap { $0 > 0 || tokens == 0 ? $0 : nil }, cny: c.flatMap { $0 > 0 || tokens == 0 ? $0 : nil })
        }
        let partialOnly = schema == .outputOnly || r.coverage == "output_only"
        var p = partialOnly || schema == .activityOnly || schema == .qoderCLI ? Price() : price(r.cost,r.cost_cny,total)
        let rows: [Model] = (r.models ?? []).enumerated().compactMap { index, m in
            guard let name = m.name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            if (tool == .grok || tool.schema == .qoderCLI) && r.usage_available != true {
                return Model(id: "\(tool.id)-\(index)", name: name, tool: tool, tokens: nil, input: nil, output: nil, price: Price(), speed: nil, ttft: nil, cache: nil)
            }
            let modelTotal: Double?
            switch schema {
            case .claude, .codex, .reasonIncluded, .qoderCLI: modelTotal = sumFields(m.in,m.out,m.cr,m.cw)
            case .gemini: modelTotal = sumFields(m.in,m.cached,m.out,m.thoughts)
            case .qoderWork: modelTotal = sumFields(m.in,m.out)
            case .qoderIDE: modelTotal = sumFields(m.in,m.cached,m.out)
            case .grok: modelTotal = sumFields(m.in,m.out,m.cr,m.cw,m.reason) ?? valid(m.tokens)
            case .workbuddy, .provider:
                let measured = sumFields(m.in,m.out,m.cr,m.cw,m.reason) ?? valid(m.tokens)
                modelTotal = r.coverage == "output_only" || (measured == 0 && positive(m.credits)) ? nil : measured
            case .outputOnly, .activityOnly, nil: modelTotal = nil
            }
            let creditOnly = positive(m.credits) && modelTotal == nil
            let perf = r.perf?.model(name)
            var modelPrice = partialOnly || schema == .activityOnly || schema == .qoderCLI ? Price() : price(m.cost,m.cost_cny,modelTotal)
            modelPrice.usdPartial = modelPrice.usd != nil && m.cost_partial == true
            let usesCached = tool.schema == .gemini || tool.schema == .qoderIDE
            let cacheInput = partialOnly ? nil : (usesCached ? sumFields(m.in,m.cached) : sumFields(m.in,m.cr,m.cw))
            let modelCache = ratio(usesCached ? m.cached : m.cr, cacheInput)
            return Model(id: "\(tool.id)-\(index)", name: name, tool: tool, tokens: modelTotal.map { $0/1_000_000 }, input: creditOnly || partialOnly ? nil : valid(m.in).map { $0/1_000_000 }, output: creditOnly ? nil : valid(m.out).map { $0/1_000_000 }, price: modelPrice, speed: perf?.speed, ttft: valid(perf?.ttft), cache: modelCache, cacheInput: cacheInput)
        }
        if p.usd != nil {
            let pricedModels = rows.contains { positive($0.price.usd) }
            let hasUnpricedModel = rows.contains {
                isDisplayModel($0.name) && $0.price.usd == nil && positive($0.tokens, $0.price.cny)
            }
            p.usdPartial = r.cost_partial == true || rows.contains { $0.price.usdPartial } || (pricedModels && hasUnpricedModel)
        }
        let hit = schema == .qoderIDE ? ratio(r.cached, input) : input.flatMap { $0 > 0 ? valid(r.hit).flatMap { $0 <= 100 ? $0/100 : nil } : nil }
        return Summary(models: rows, tokens: total.map { $0/1_000_000 }, price: p, speed: r.perf?.speed, cache: hit, knownTools: total == nil ? 0 : 1, pricedTools: p.usd == nil ? 0 : 1, sessions: valid(r.sessions), credits: valid(r.credits).flatMap { $0 > 0 ? $0 : nil }, partialOutput: partialOnly ? sumFields(r.out,r.reason).map { $0 / 1_000_000 } : nil)
    }
}
func token(_ millions: Double?) -> String {
    guard let m = millions else { return "—" }
    if m == 0 { return "0" }; if m < 0.001 { return String(format: "%.0f",m*1_000_000) }; if m < 1 { return String(format: "%.1f K",m*1000) }
    return m >= 100 ? String(format: "%.2f 亿",m/100) : String(format: "%.1f M",m)
}
func speed(_ value: Double?) -> String { value.map { String(format: "%.1f tok/s", $0) } ?? "—" }
func seconds(_ value: Double?) -> String { value.map { String(format: "%.2f s", $0) } ?? "—" }
func percent(_ value: Double?) -> String { value.map { String(format: "%.0f%%", $0*100) } ?? "—" }
func dateTime(_ date: Date) -> String { date.formatted(.dateTime.year().month().day().hour().minute()) }

enum MenuQuotaStyle: String, CaseIterable, Identifiable {
    case minimal = "极简", compact = "紧凑", standard = "标准", full = "完整"
    var id: String { rawValue }
    var showsToolIcon: Bool { self == .compact || self == .standard }
}

struct MenuQuotaReading {
    let tool: Tool
    let period: String?
    let value: String
    let warning: String?

    var fullLabel: String {
        [tool.rawValue, period, value].compactMap { $0 }.joined(separator: " ") + (warning.map { " · " + $0 } ?? "")
    }
    private var shortPeriod: String {
        guard let period else { return "余额" }
        if period.contains("5h") || period.contains("5 小时") { return "5h" }
        if period.contains("周") { return "周" }
        if period.contains("7 天") { return "7天" }
        if period.contains("月") { return "月" }
        if period.contains("日") { return "日" }
        if period.contains("时段") { return "时段" }
        if period.contains("次数") { return "次数" }
        if period.contains("订阅") { return "订阅" }
        if period.contains("MCP") { return "MCP" }
        if period.contains("Token") { return "Token" }
        return "额度"
    }
    var compactValue: String { value.hasPrefix("剩余 ") ? String(value.dropFirst(3)) : value }
    func text(for style: MenuQuotaStyle) -> String {
        let text: String
        switch style {
        case .minimal, .compact: text = compactValue
        case .standard: text = shortPeriod + " " + compactValue
        case .full: text = [tool.rawValue, period, value].compactMap { $0 }.joined(separator: " ")
        }
        return text + (warning == nil ? "" : " !")
    }
}

enum RefreshResult: String, Sendable {
    case updated = "已更新"
    case unchanged = "暂无新数据"
    case partial = "部分完成"
    case failed = "刷新失败"
}

@MainActor @Observable final class PreviewState {
    var tool: Tool = .all
    var period: Period = .week
    var page: Page = .overview
    private static let statusQuotaKey = "luma.menu.showQuota.v1"
    var showStatusQuota = true {
        didSet { defaults.set(showStatusQuota, forKey: Self.statusQuotaKey) }
    }
    private static let quotaToolKey = "luma.menu.quotaTool.v1"
    private static let quotaPeriodKey = "luma.menu.quotaPeriod.v1"
    private static let quotaStyleKey = "luma.menu.quotaStyle.v1"
    var statusQuotaStyle: MenuQuotaStyle = .compact {
        didSet { defaults.set(statusQuotaStyle.rawValue, forKey: Self.quotaStyleKey) }
    }
    var statusQuotaToolID = "auto" {
        didSet { defaults.set(statusQuotaToolID, forKey: Self.quotaToolKey) }
    }
    var statusQuotaPeriod = "auto" {
        didSet { defaults.set(statusQuotaPeriod, forKey: Self.quotaPeriodKey) }
    }
    var showSettings = false
    let updates: SoftwareUpdates
    private(set) var snapshot: LocalSnapshot
    private(set) var active: Set<Tool>
    private(set) var preferences: ToolPreferences
    private let defaults: UserDefaults
    nonisolated static let nativeCollectionKey = "luma.statistics.nativeCollection.v1"
    private(set) var nativeCollection: Bool
    private(set) var collectorConnections: Set<String> = []
    private(set) var collectionStatus = ""
    private(set) var isRefreshing = false
    private(set) var manualRefreshResult: RefreshResult?
    private static let manualRefreshDateKey = "luma.statistics.lastManualRefresh.v1"
    private(set) var lastManualRefreshAt: Date?
    @ObservationIgnored private var clearRefreshResult: Task<Void, Never>?
    private(set) var hasImportedHistory = false
    private(set) var importingHistory = false
    private(set) var importStatus: String?
    var visibleTools: [Tool] { preferences.visible(active: active) }
    var selectedTools: [Tool] { Tool.selected(tool, in: visibleTools) }
    init(snapshot: LocalSnapshot? = nil, defaults: UserDefaults = .standard) {
        let initial = snapshot ?? LocalSnapshot()
        self.snapshot = initial
        self.defaults = defaults
        self.updates = SoftwareUpdates(defaults: defaults)
        self.lastManualRefreshAt = snapshot == nil ? defaults.object(forKey: Self.manualRefreshDateKey) as? Date : nil
        self.nativeCollection = defaults.object(forKey: Self.nativeCollectionKey) as? Bool ?? true
        self.collectorConnections = ExtendedCollector.Accounts.enabled(defaults)
        if snapshot == nil {
            defaults.removeObject(forKey: LocalSnapshot.retiredDirectoryPreferenceKey)
            self.hasImportedHistory = HistoryImport.cutoff(in: LocalSnapshot.defaultDirectory) != nil
        }
        self.active = initial.activeTools()
        self.preferences = ToolPreferences(defaults: defaults)
        self.showStatusQuota = defaults.object(forKey: Self.statusQuotaKey) as? Bool ?? true
        let savedTool = defaults.string(forKey: Self.quotaToolKey) ?? "auto"
        self.statusQuotaToolID = Tool.registry.contains { $0.id == savedTool } ? savedTool : "auto"
        let savedPeriod = defaults.string(forKey: Self.quotaPeriodKey) ?? "auto"
        self.statusQuotaPeriod = savedPeriod
        self.statusQuotaStyle = defaults.string(forKey: Self.quotaStyleKey).flatMap(MenuQuotaStyle.init(rawValue:)) ?? .compact
        if snapshot == nil { refresh() }
    }
    var statusQuotaReading: MenuQuotaReading? {
        guard showStatusQuota else { return nil }
        let candidates = visibleTools.filter { statusQuotaToolID == "auto" || $0.id == statusQuotaToolID }
        for tool in candidates {
            guard let quota = snapshot.quota(tool), !quota.historical else { continue }
            if let balance = quota.balance, statusQuotaPeriod == "balance" || (statusQuotaPeriod == "auto" && quota.primary == nil) {
                let stale = balance.hasSuffix(" · 可能过期")
                let value = stale ? String(balance.dropLast(" · 可能过期".count)) : balance
                return MenuQuotaReading(tool: tool, period: nil, value: value, warning: stale ? "可能过期" : nil)
            }
            let windows = snapshot.independent ? quota.windows.filter { !$0.window.isStale } : quota.windows
            let chosen = statusQuotaPeriod == "auto" ? windows.first : windows.first { $0.id == statusQuotaPeriod }
            if let chosen {
                let warning = chosen.window.isStale ? "过期" : chosen.window.remaining <= 0.1 ? "剩余较少" : nil
                return MenuQuotaReading(tool: tool, period: chosen.label, value: percent(chosen.window.remaining), warning: warning)
            }
        }
        return nil
    }
    var statusQuotaLabel: String? { statusQuotaReading?.fullLabel }
    var statusQuotaExplanation: String {
        if !showStatusQuota { return "已关闭，仅显示图标" }
        if statusQuotaToolID != "auto", !visibleTools.contains(where: { $0.id == statusQuotaToolID }) {
            return "所选工具当前隐藏，仅显示图标"
        }
        return statusQuotaLabel == nil ? "所选额度暂无数据，仅显示图标" : "显示所选额度；过期时标记提醒"
    }
    func setNativeCollection(_ enabled: Bool) {
        guard enabled != nativeCollection else { return }
        nativeCollection = enabled
        defaults.set(enabled, forKey: Self.nativeCollectionKey)
        sourceRevision += 1
        collectionStatus = enabled ? "准备读取本机用量…" : "自动采集已暂停"
        refresh()
    }
    func importHistory(from source: URL) {
        guard !importingHistory, !hasImportedHistory else { return }
        importingHistory = true
        importStatus = nil
        let base = LocalSnapshot.defaultDirectory
        Task {
            let error = await Task.detached(priority: .utility) {
                do { try HistoryImport.capture(from: source, into: base); return nil as String? }
                catch { return error.localizedDescription }
            }.value
            importingHistory = false
            if let error { importStatus = error; return }
            hasImportedHistory = true
            importStatus = "历史已导入，原目录未改动。"
            sourceRevision += 1
            refresh()
        }
    }
    @ObservationIgnored private var lastRefresh = ContinuousClock().now
    @ObservationIgnored private var sourceRevision = 0
    func connectCollector(_ connection: ExtendedCollector.Connection, fields: [String: String]) throws {
        try ExtendedCollector.Accounts.save(connection, fields: fields, defaults: defaults)
        collectorConnections = ExtendedCollector.Accounts.enabled(defaults)
        sourceRevision += 1
        refresh()
    }

    func disconnectCollector(_ connection: ExtendedCollector.Connection) throws {
        try ExtendedCollector.Accounts.remove(connection, defaults: defaults)
        collectorConnections = ExtendedCollector.Accounts.enabled(defaults)
        sourceRevision += 1
        refresh()
    }

    func refresh(manually: Bool = false) {
        guard !isRefreshing, !importingHistory else { return }
        if manually {
            clearRefreshResult?.cancel()
            manualRefreshResult = nil
        }
        isRefreshing = true
        lastRefresh = ContinuousClock().now
        let collect = nativeCollection, revision = sourceRevision
        let connections = collectorConnections
        let previous = manually ? snapshot : nil
        let base = LocalSnapshot.defaultDirectory
        if collect { collectionStatus = "正在读取本机用量…" }
        Task {
            let (snapshot, active, imported, message, result) = await Task.detached(priority: .utility) {
                let cutoff = HistoryImport.cutoff(in: base)
                let imported = cutoff != nil
                let archive = imported ? LocalSnapshot.read(directory: HistoryImport.archive(in: base)) : LocalSnapshot()
                let coveredTools = imported ? archive.archivedUsageTools : []
                var native: NativeUsage?
                var message = ""
                var completedRead = false
                var hadReadError = false
                do {
                    if collect {
                        try HistoryImport.prepareBase(base)
                        native = try NativeUsage.collect(in: base, home: FileManager.default.homeDirectoryForCurrentUser,
                                                         since: cutoff, coveredTools: coveredTools)
                        let unavailable = Tool.registry.filter { native?.unavailableTools.contains($0.id) == true }
                        completedRead = true
                        hadReadError = !unavailable.isEmpty
                        message = unavailable.isEmpty ? "已检查本机统计" :
                            "部分日志未读取：\(unavailable.map(\.rawValue).joined(separator: "、"))"
                        if native?.backfillPending == true {
                            message = unavailable.isEmpty ? "正在分批补采本机历史" : message + " · 正在补采其他记录"
                        }
                    } else if FileManager.default.fileExists(atPath: base.path) {
                        try HistoryImport.prepareBase(base)
                        native = try NativeUsage.read(in: base)
                        completedRead = true
                        message = native?.events.isEmpty == false ? "自动采集已暂停，已保存的用量仍可查看" : ""
                    }
                } catch {
                    hadReadError = true
                    message = error.localizedDescription
                    native = try? NativeUsage.read(in: base)
                }
                var extended = ExtendedCollector.read(in: base)
                if collect {
                    do {
                        try HistoryImport.prepareBase(base)
                        extended = try ExtendedCollector.collect(in: base, home: FileManager.default.homeDirectoryForCurrentUser,
                                                                 options: ExtendedCollector.Accounts.read(connections))
                        completedRead = true
                    } catch {
                        hadReadError = true
                        message = [message, error.localizedDescription].filter { !$0.isEmpty }.joined(separator: " · ")
                    }
                }
                let snapshot = archive.mergingNative(native, cutoff: cutoff).mergingCollector(extended, enabled: connections)
                let unavailable = Tool.registry.filter { snapshot.collectionErrors.contains($0.id) }
                if !unavailable.isEmpty {
                    hadReadError = true
                    message += " · 部分来源不可用（\(unavailable.map(\.rawValue).joined(separator: "、"))）"
                }
                let active = snapshot.activeTools()
                let result: RefreshResult
                if hadReadError {
                    result = completedRead ? .partial : .failed
                } else {
                    result = previous.map { snapshot.hasNewData(comparedTo: $0) } == true ? .updated : .unchanged
                    if result == .updated && message == "已检查本机统计" { message = "统计已更新" }
                }
                return (snapshot, active, imported, message, result)
            }.value
            isRefreshing = false
            guard revision == sourceRevision else { refresh(manually: manually); return }
            hasImportedHistory = imported
            collectionStatus = message
            self.snapshot = snapshot
            self.active = active
            reconcileSelection()
            if manually {
                manualRefreshResult = result
                let finishedAt = Date()
                lastManualRefreshAt = finishedAt
                defaults.set(finishedAt, forKey: Self.manualRefreshDateKey)
                clearRefreshResult = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    self?.manualRefreshResult = nil
                }
            }
        }
    }
    // 按读取开始时间安排下一次刷新，避免读取耗时造成整轮跳过。
    private var refreshDelay: Duration {
        max(isRefreshing ? .seconds(1) : .milliseconds(100), .seconds(60) - lastRefresh.duration(to: ContinuousClock().now))
    }
    func startStatusRefresh() {
        Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = self.map({ $0.showStatusQuota || $0.nativeCollection ? $0.refreshDelay : .seconds(60) }) else { return }
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self else { return }
                if (self.showStatusQuota || self.nativeCollection) && self.lastRefresh.duration(to: ContinuousClock().now) >= .seconds(60) { self.refresh() }
            }
        }
    }
    // 两个界面共用刷新时间与读取中标志，避免重复读取。
    func refreshWhileVisible() async {
        while !Task.isCancelled {
            if lastRefresh.duration(to: ContinuousClock().now) >= .seconds(60) { refresh() }
            do { try await Task.sleep(for: refreshDelay) } catch { return }
        }
    }
    func replaceSnapshot(_ snapshot: LocalSnapshot) {
        self.snapshot = snapshot
        active = snapshot.activeTools()
        reconcileSelection()
    }
    private func reconcileSelection() {
        if tool != .all && !visibleTools.contains(tool) { tool = .all }
    }
    private func preferencesChanged() {
        preferences.save(to: defaults)
        reconcileSelection()
    }
    func setVisibility(_ mode: ToolVisibility, for tool: Tool) {
        preferences.set(mode, for: tool)
        preferencesChanged()
    }
    func move(_ tool: Tool, by offset: Int) {
        preferences.move(tool, by: offset)
        preferencesChanged()
    }
    func restoreAutomatic() {
        preferences = ToolPreferences()
        preferencesChanged()
    }
    func reset() { tool = .all; period = .week; page = .overview; showStatusQuota = true; restoreAutomatic() }
}
