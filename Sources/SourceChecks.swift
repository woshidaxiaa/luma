import Foundation
import Darwin
import CryptoKit

// 各来源独立离线契约测试。仅使用合成统计字段，不读取用户数据。
enum SourceChecks {
    static func checkCollectorProjection() throws {
        let ids = Set(Tool.registry.map(\.id))
        precondition(NativeUsage.toolIDs.isDisjoint(with: ExtendedCollector.toolIDs))
        precondition(ids == NativeUsage.toolIDs.union(ExtendedCollector.toolIDs) && ids.count == 35)
        let range = ReportRange(.today)
        let fixture = """
        {"version":1,"captured":\(range.now.timeIntervalSince1970),"usage":{
           "gemini":{"ranges":{"today":{"in":90,"out":10,"cached":10,"thoughts":2}}},
           "antigravity":{"ranges":{"today":{"in":40,"out":10,"cached":5,"thoughts":2}}},
           "codex_reserve":{"ranges":{"today":{"in":10,"out":10,"cached":20}},"reserve_quota":{"used_percent":30,"window_minutes":10080,"updated":\(range.now.timeIntervalSince1970)}},
           "cursor":{"available":true,"updated":\(range.now.timeIntervalSince1970),"windows":[{"id":"month","title":"订阅周期","used_pct":25}]},
           "unknown":{"ranges":{"today":{"in":5000}}}
        },"ledger":{"tools":{"gemini":{"\(range.key(range.now))":{"in":100,"out":10,"thoughts":2}}}},"errors":{}}
        """
        let data = Data(fixture.utf8)
        let old = LocalSnapshot.decode(Data(#"{"gemini":{"ranges":{"today":{"in":999,"out":0,"cached":0,"thoughts":0}}}}"#.utf8))
        let merged = old.mergingCollector(data, enabled: [])
        let gemini = Tool.registry.first { $0.id == "gemini" }!
        let anti = Tool.registry.first { $0.id == "antigravity" }!
        let cursor = Tool.registry.first { $0.id == "cursor" }!
        precondition(merged.activeTools() == [gemini, anti, .reserve])
        precondition(merged.summary(gemini, .today, visible: [gemini]).tokens == 0.000112)
        precondition(merged.ledger.days(gemini, range: range, visible: [gemini]).first?.tokens == 0.000112)
        precondition(merged.summary(anti, .today, visible: [anti]).tokens == 0.000057)
        precondition(merged.summary(.reserve, .today, visible: [.reserve]).tokens == 0.00004)
        precondition(merged.quota(.reserve)?.week?.remaining == 0.7 && merged.quota(.codex) == nil)
        precondition(old.mergingCollector(data, enabled: ["cursor"]).quota(cursor)?.primary?.window.remaining == 0.75)
        precondition(merged.quota(cursor) == nil)
        let day = range.key(range.now)
        var archived = LocalSnapshot.decode(Data(#"{"codex":{"ranges":{"today":{"in":0,"out":0,"cached":0,"cost":0}}}}"#.utf8))
        archived.ledger.addArchivedDay(day, summaries: [.codex: archived.summary(.codex, .today, visible: [.codex])],
                                       summaryDate: range.now)
        let withCosts = """
        {"version":1,"captured":\(range.now.timeIntervalSince1970),"usage":{
           "codex":{"ranges":{"today":{"in":90,"out":10,"cached":10,"cost":2}}},
           "gemini":{"ranges":{"today":{"in":90,"out":10,"cached":10,"cost":0.5,
             "models":[{"name":"known","in":20,"out":10,"cost":0.5},{"name":"unknown","in":70,"cached":10,"cost":0}]}}}
        },"ledger":{"tools":{
           "codex":{"\(day)":{"in":100,"out":10,"cached":10,"cost":2}},
           "gemini":{"\(day)":{"in":100,"out":10,"cost":0.5,"cost_partial":true}}
        }},"errors":{}}
        """
        let costs = archived.mergingCollector(Data(withCosts.utf8), enabled: [])
        let tools: [Tool] = [.codex, gemini]
        let codexDaily = costs.ledger.days(.codex, range: range, visible: tools).first
        precondition(codexDaily?.price.text == "$2.00" && codexDaily?.tokens == 0.00011)
        precondition(costs.summary(gemini, .today, visible: tools, now: range.now).price.text == "$0.50（部分）")
        precondition(costs.summary(.all, .today, visible: tools, now: range.now).price.text == "$2.50（部分）")
        precondition(costs.ledger.days(.all, range: range, visible: tools).first?.price.text == "$2.50（部分）")
        print("PASS: 新版 Codex 每日费用优先、混合模型费用覆盖与趋势")
        print("PASS: 35 个来源覆盖、统计替换去重、账户授权边界、Antigravity 和 Reserve 独立归属")
    }

    static func checkBundledCollector() throws {
        let fm = FileManager.default
        let event = NativeUsage.Event(tool: "claude", date: .now, model: "gpt-6.2-sol",
                                      input: 1_000_000, output: 0, cacheRead: 0, cacheWrite: 0, reasoning: nil)
        precondition(NativeAPIPricing.bundled?.usd(for: event) == 2)
        guard let path = realpath(fm.temporaryDirectory.path, nil) else { preconditionFailure("无法打开测试临时目录") }
        let temp = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        free(path)
        let home = temp.appendingPathComponent("luma-collector-home-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let base = home.appendingPathComponent(".luma")
        try HistoryImport.prepareBase(base)
        let fresh = try ExtendedCollector.collect(in: base, home: home, options: [:])
        let empty = LocalSnapshot().mergingCollector(fresh, enabled: [])
        precondition(empty.activeTools().isEmpty && empty.collectionErrors.isEmpty)
        let stamp = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-1))
        let folders = [(".gemini/tmp/project/chats", "gemini-fixture", 100), (".gemini/antigravity-cli/conversations", "antigravity-fixture", 200)]
        for (path, id, amount) in folders {
            let folder = home.appendingPathComponent(path)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("session-\(id).json")
            let fixture = """
            {"sessionId":"\(id)","messages":[{"id":"\(id)","type":"gemini","timestamp":"\(stamp)",
            "model":"gemini-3.5-flash","tokens":{"input":\(amount),"output":10,"cached":5,"thoughts":2}}]}
            """
            try Data(fixture.utf8).write(to: file)
        }
        let sampled = try ExtendedCollector.collect(in: base, home: home, options: [:])
        let snapshot = LocalSnapshot().mergingCollector(sampled, enabled: [])
        let tools = Tool.registry.filter { ["gemini", "antigravity"].contains($0.id) }
        precondition(snapshot.collectionErrors.isEmpty && snapshot.activeTools() == Set(tools))
        precondition(snapshot.summary(.all, .today, visible: tools).tokens == 0.000324)
        precondition(snapshot.ledger.days(.all, range: ReportRange(.today), visible: tools).first?.tokens == 0.000324)
        print("PASS: packaged runtime on isolated home, separate Gemini/Antigravity logs, summary and daily trend")
    }

    static func checkNativeSources() throws {
        let fm = FileManager.default
        guard let path = realpath(fm.temporaryDirectory.path, nil) else { preconditionFailure("无法打开测试临时目录") }
        let temp = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        free(path)
        let root = temp.appendingPathComponent("luma-sources-\(UUID().uuidString)")
        let home = root.appendingPathComponent("home")
        let store = home.appendingPathComponent(".luma")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try HistoryImport.prepareBase(store)

        let range = ReportRange(.today)
        let when = range.start.addingTimeInterval(30)
        let now = when.addingTimeInterval(120)
        let stamp = ISO8601DateFormatter().string(from: when)
        let millis = Int(when.timeIntervalSince1970 * 1000)
        func write(_ path: String, _ lines: [String]) throws {
            let url = home.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        }

        let buddy = #"{"type":"message","id":"row","sessionId":"session","timestamp":\#(millis),"message":{"usage":{"input_tokens":100,"output_tokens":20,"total_tokens":120},"content":"private fixture transcript"},"providerData":{"messageId":"request","requestModelName":"Hy3","usage":{"inputTokensDetails":[{"cached_tokens":40}]}}}"#
        let otherBuddy = #"{"id":"row","sessionId":"session","timestamp":"\#(stamp)","message":{"usage":{"input_tokens":10,"output_tokens":2,"cache_read_input_tokens":30,"cache_creation_input_tokens":5}},"providerData":{"requestModelName":"Claude Sonnet"}}"#
        try write(".workbuddy/projects/a/file.jsonl", [buddy, "{broken"])
        try write(".workbuddy/projects/a/copy.jsonl", [buddy])
        try write(".workbuddy-ai/projects/b/file.jsonl", [otherBuddy])
        let credit = #"{"type":"function_call","id":"row","sessionId":"session","timestamp":"\#(stamp)","providerData":{"messageId":"ci","requestModelId":"hy3","rawUsage":{"credit":1.75}}}"#
        try write(".codebuddy/projects/c/credits.jsonl", [credit, credit])

        let primeMeta = #"{"type":"session","id":"parent"}"#
        let primeMessage = #"{"type":"message","timestamp":"\#(stamp)","message":{"role":"assistant","model":"gpt-5","usage":{"input":11,"output":7,"cacheRead":2,"cacheWrite":0,"cost":{"total":0.12}}}}"#
        try write(".prime/agent/sessions/main.jsonl", [primeMeta, primeMessage])
        try write(".prime/agent/session-artifacts/child/copy.jsonl", [primeMeta, primeMessage])
        try write(".prime/agent/session-artifacts/child/child.jsonl",
                  [#"{"type":"session","id":"child"}"#, primeMessage, #"{"type":"child_usage_attributed","timestamp":"\#(stamp)"}"#])

        let qwen = #"{"schemaVersion":1,"id":"request","sessionId":"session","timestamp":"\#(stamp)","model":"qwen3-coder","inputTokens":100,"cachedTokens":60,"outputTokens":10,"thoughtsTokens":5}"#
        try write(".qwen/usage/token-usage-2026-12.jsonl", [qwen, qwen])
        try write(".qwen/usage/other.jsonl", [qwen.replacingOccurrences(of: "\"request\"", with: "\"ignored\"")])
        let command = #"{"role":"assistant","id":"request","sessionId":"session","timestamp":"\#(stamp)","usage":{"inputTokens":12,"outputTokens":5,"cacheReadTokens":3,"cacheWriteTokens":0,"costUsd":0.15}}"#
        let model = #"{"type":"model_change","model":"deepseek/deepseek-chat"}"#
        try write(".commandcode/projects/a/session.jsonl", [model, command, command])
        try write(".commandcode/projects/a/hooks-audit-session.jsonl", [model, command.replacingOccurrences(of: "\"request\"", with: "\"ignored\"")])

        let usage = try NativeUsage.collect(in: store, home: home, since: nil, now: now)
        let saved = try NativeUsage.read(in: store)
        let refreshed = try NativeUsage.collect(in: store, home: home, since: nil, now: now)
        precondition(usage.events.count == 7 && usage.events == saved.events && usage.events == refreshed.events,
                     "本地采集、重启、日志复制和下次刷新必须一致")
        let serialized = try Data(contentsOf: store.appendingPathComponent("native-usage-v1.json"))
        precondition(serialized.range(of: Data("private fixture transcript".utf8)) == nil)
        let snapshot = LocalSnapshot.readIndependent(in: store, native: saved, cutoff: nil, now: now)
        let buddyEstimate: Double? = NativeAPIPricing.bundled == nil ? nil : 0.000012375
        let qwenEstimate: Double? = NativeAPIPricing.bundled == nil ? nil : 0.000033
        let expected: [(String, Double?, Double?, String)] = [
            ("workbuddy", 120, buddyEstimate, "Hy3"), ("workbuddy_ai", 47, nil, "Claude Sonnet"),
            ("codebuddy", nil, nil, "hy3"), ("prime_agent", 40, 0.24, "gpt-5"),
            ("qwencode", 115, qwenEstimate, "qwen3-coder"), ("cmdcode", 20, 0.15, "deepseek/deepseek-chat")
        ]
        precondition(snapshot.activeTools(now: now).map(\.id).sorted() == expected.map(\.0).sorted())
        for (id, tokens, usd, modelName) in expected {
            let tool = Tool.registry.first { $0.id == id }!
            let stat = snapshot.summary(tool, .today, visible: [tool], now: now)
            let daily = snapshot.ledger.days(tool, range: ReportRange(.today, now: now), visible: [tool])[0]
            precondition(stat.tokens == tokens.map { $0 / 1_000_000 } && daily.tokens == stat.tokens,
                         "概览与趋势统计不一致：\(id)")
            precondition((stat.price.usd == nil) == (usd == nil) &&
                         abs((stat.price.usd ?? 0) - (usd ?? 0)) < 1e-12 &&
                         daily.price.usd == stat.price.usd && stat.models.first?.price.usd == stat.price.usd &&
                         stat.models.first?.name == modelName, "费用或模型数据不一致：\(id)")
            if id == "codebuddy" { precondition(stat.credits == 1.75 && daily.creditActivity && stat.tokens == nil) }
        }
        let archiveSource = root.appendingPathComponent("history")
        let importedStore = root.appendingPathComponent("imported")
        try fm.createDirectory(at: archiveSource, withIntermediateDirectories: true)
        let sourceData = #"{"workbuddy":{"ranges":{"today":{"in":40,"out":10,"cr":0,"cw":0,"reason":0}}}}"#
        let sourceFile = archiveSource.appendingPathComponent("last_usage.json")
        try Data(sourceData.utf8).write(to: sourceFile)
        try fm.setAttributes([.modificationDate: when], ofItemAtPath: sourceFile.path)
        let cutoff = when.addingTimeInterval(1)
        try HistoryImport.capture(from: archiveSource, into: importedStore, now: cutoff)
        let imported = try NativeUsage.collect(in: importedStore, home: home, since: cutoff, coveredTools: ["workbuddy"], now: now)
        let merged = LocalSnapshot.readIndependent(in: importedStore, native: imported, cutoff: cutoff, now: now)
        precondition(merged.summary(.buddy, .today, visible: [.buddy], now: now).tokens == 0.00005)
        precondition(imported.events.count == expected.count, "导入 WorkBuddy 不应限制其他来源补录")
        try write(".commandcode/projects/a/oversized.jsonl", [])
        let oversized = home.appendingPathComponent(".commandcode/projects/a/oversized.jsonl")
        precondition(truncate(oversized.path, 1_073_741_825) == 0)
        let nextBuddy = buddy.replacingOccurrences(of: "\"request\"", with: "\"second\"")
        try write(".workbuddy/projects/a/file.jsonl", [buddy, nextBuddy])
        let partial = try NativeUsage.collect(in: store, home: home, since: nil, now: now)
        precondition(partial.unavailableTools == ["cmdcode"] && partial.events.count == 8,
                     "一个来源读取失败时，其他来源仍应更新")
        print("PASS: 六个新增本地采集来源、模型、趋势、积分、费用、去重与历史交接")
    }

    static func run() {
        func data(_ value: Any) -> Data { try! JSONSerialization.data(withJSONObject: value) }
        let calendarRange = ReportRange(.today)
        let day = calendarRange.key(calendarRange.now)
        let buckets: [String: Any] = ["in": 100, "out": 200, "cr": 300, "cw": 400, "reason": 50, "cost": 2]
        let ordinaryIDs = ["workbuddy", "devin", "minimax", "hermes", "zcode", "mimocode", "pi", "prime_agent", "workbuddy_ai", "codebuddy", "deepseek_harness", "opencode", "qwencode", "kimicode", "cmdcode"]
        let providers = ["antigravity", "cursor", "zed", "sub2api", "zai"]
        var seen = Set<String>()
        for tool in Tool.registry {
            var ranges = buckets, ledger = buckets
            var expected: Double? = 1050, expectedHistory: Double? = 1050
            var expectedUSD: Double? = 2
            var quota: [String: Any] = [:], expectedQuota: Double?
            var model: [String: Any]? = buckets
            if ordinaryIDs.contains(tool.id) {
                if ["devin", "minimax", "opencode"].contains(tool.id) {
                    quota["quota"] = ["available": true, "updated": calendarRange.now.timeIntervalSince1970, "windows": [["id": "cycle", "title": "订阅周期", "used_pct": 30]]]
                    expectedQuota = 0.7
                } else if tool.id == "kimicode" {
                    quota = ["p5": 30, "pw": 40]; expectedQuota = 0.7
                }
            } else {
                switch tool.id {
                case "claude": expected = 1000; expectedHistory = 1000; quota = ["q5": 30, "qf": 40]; expectedQuota = 0.7
                case "codex", "codex_reserve":
                    ranges = ["in": 100, "out": 200, "cached": 300, "reason": 50, "cost": 2]
                    ledger = ["in": 400, "out": 200, "cached": 300, "reason": 50, "cost": 2]
                    model = ["in": 100, "out": 200, "cr": 300, "cw": 0, "reason": 50, "cost": 2]
                    expected = 600; expectedHistory = 600; quota = ["pw": 30]; expectedQuota = 0.7
                case "grok":
                    ranges["usage_available"] = true; quota = ["pct": 30, "window": "week"]; expectedQuota = 0.7
                case "gemini":
                    ranges = ["in": 100, "out": 200, "cached": 300, "thoughts": 50, "cost": 2]
                    ledger = ["in": 400, "out": 200, "cached": 300, "thoughts": 50, "cost": 2]
                    model = ranges; expected = 650; expectedHistory = 650
                case "openclaw", "musecode": expected = 1000; expectedHistory = 1000
                case "qoderwork":
                    ranges = ["in": 100, "out": 200, "calls": 2]; ledger = ranges; model = nil
                    expected = 300; expectedHistory = 300; expectedUSD = nil
                case "qoder":
                    ranges = ["in": 100, "out": 200, "cached": 300, "calls": 2]; ledger = ["in": 400, "out": 200, "cached": 300]; model = nil
                    expected = 600; expectedHistory = 600; expectedUSD = nil
                case "qodercli", "qodercli_cn":
                    ranges = ["in": 100, "out": 200, "cr": 300, "cw": 400, "usage_available": true, "credits": 2]
                    ledger = ranges; model = ranges; expected = 1000; expectedHistory = 1000; expectedUSD = nil
                case "copilot":
                    ranges = ["coverage": "output_only", "in": 0, "out": 200, "cr": 0, "cw": 0, "reason": 50, "cost": 0, "credits": 2]
                    ledger = ranges; model = ranges; expected = nil; expectedHistory = nil; expectedUSD = nil
                case "grok_bot", "doubaowork":
                    ranges = ["in": 0, "out": 0, "sessions": 3]; ledger = ranges; model = nil
                    expected = nil; expectedHistory = nil; expectedUSD = nil
                    if tool.id == "grok_bot" { quota["quota"] = ["available": true, "windows": [["id": "cycle", "title": "订阅额度", "used_pct": 30]]] }
                    else { quota["quota"] = ["status": "connected", "updated": calendarRange.now.timeIntervalSince1970, "windows": [["window_type": 2, "used_percent": 30]]] }
                    expectedQuota = 0.7
                case "qwenwork":
                    ranges = [:]; ledger = [:]; model = nil; expected = nil; expectedHistory = nil; expectedUSD = nil
                    quota = ["available": true, "remaining_pct": 70]; expectedQuota = 0.7
                default:
                    precondition(providers.contains(tool.id), "未定义来源：\(tool.id)")
                    ranges = [:]; ledger = [:]; model = nil; expected = nil; expectedHistory = nil; expectedUSD = nil
                    quota = ["available": true, "windows": [["id": "cycle", "title": "订阅额度", "used_pct": 30], ["id": "unknown", "used_pct": 0, "usage_known": false]]]; expectedQuota = 0.7
                }
            }
            if var model { model["name"] = "fixture-model"; ranges["models"] = [model] }
            if !ranges.isEmpty { quota["ranges"] = ["today": ranges, "week": ranges, "month": ranges] }
            let root: [String: Any]
            if tool == .reserve {
                root = ["codex": ["reserve_ranges": quota["ranges"]!, "reserve_quota": ["used_percent": 30, "window_minutes": 10080]]]
            } else { root = [tool.id: quota] }
            let snapshot = LocalSnapshot.decode(data(root))
            precondition(snapshot.activeTools() == [tool], "自动识别：\(tool.id)")
            for period in Period.allCases {
                let s = snapshot.summary(tool, period, visible: [tool])
                precondition(s.tokens == expected.map { $0 / 1_000_000 }, "区间 Token：\(tool.id)")
                precondition(s.price.usd == expectedUSD, "美元：\(tool.id)")
                if model != nil { precondition(s.models.first?.tokens == s.tokens, "模型 Token：\(tool.id)") }
                if tool.id == "copilot" { precondition(s.partialOutput == 0.00025 && s.models.first?.input == nil) }
                if tool.schema == .activityOnly { precondition(s.sessions == 3) }
            }
            let daily = DailyLedger.decode(data(["tools": [tool.ledgerIDs[0]: [day: ledger]]])).days(tool, range: calendarRange, visible: [tool])[0]
            precondition(daily.tokens == expectedHistory.map { $0 / 1_000_000 }, "账本 Token：\(tool.id)")
            precondition(snapshot.quota(tool)?.primary?.window.remaining == expectedQuota, "额度：\(tool.id)")
            if providers.contains(tool.id) { precondition(snapshot.quota(tool)?.windows.count == 1) }
            precondition(seen.insert(tool.id).inserted)
            print("PASS: source \(tool.id) / range, model, ledger, quota, visibility")
        }
        precondition(seen.count == 35)
        let sparse = DailyLedger.decode(data(["tools": ["workbuddy": [day: ["in": 100, "out": 200, "cr": 300, "cw": 400]]]]))
        precondition(sparse.days(.buddy, range: calendarRange, visible: [.buddy])[0].tokens == 0.001)
        let bot = Tool.registry.first { $0.id == "grok_bot" }!
        let nested = LocalSnapshot.decode(data([bot.id: ["ranges": ["today": ["sessions": 1]], "quota": ["usage": ["ranges": ["today": buckets]]]]]))
        precondition(nested.summary(bot, .today, visible: [bot]).tokens == 0.00105 && nested.summary(bot, .today, visible: [bot]).price.usd == 2)
        let qoder = Tool.registry.first { $0.id == "qoder" }!
        let qoderSnapshot = LocalSnapshot.decode(data([qoder.id: ["ranges": ["today": ["in": 100, "cached": 300, "out": 200]]]]))
        precondition(qoderSnapshot.summary(qoder, .today, visible: [qoder]).cache == 0.75)
        let cursor = Tool.registry.first { $0.id == "cursor" }!
        let cursorSnapshot = LocalSnapshot.decode(data([cursor.id: ["available": true, "windows": [["id": "week", "used_pct": 30]]]]))
        precondition(cursorSnapshot.quota(cursor)?.windows.first?.id == "week")
        let qwen = Tool.registry.first { $0.id == "qwenwork" }!
        let balance = LocalSnapshot.decode(data([qwen.id: ["available": true, "remaining": 2100, "updated": calendarRange.now.timeIntervalSince1970, "segments": [["unit": "credits"]]]]))
        precondition(balance.activeTools() == [qwen] && balance.quota(qwen)?.windows.isEmpty == true && balance.quota(qwen)?.balance?.contains("积分") == true)
        let zed = Tool.registry.first { $0.id == "zed" }!
        let timeOnly = LocalSnapshot.decode(data([zed.id: ["available": true, "windows": [["id": "zed-cycle", "used_pct": 45]]]]))
        precondition(timeOnly.quota(zed) == nil)
        print("PASS: sparse ledger, Grok Bot nested usage, Qoder cache, provider period identity, Qwen absolute balance, Zed time exclusion")
        let aliases = LocalSnapshot.decode(data(["copilot": ["ranges": ["today": ["out": 100, "reason": 10]]], "github_copilot": ["ranges": ["today": ["out": 999, "reason": 0]]], "copilot_cli": ["ranges": ["today": ["out": 999, "reason": 0]]]]))
        let copilot = Tool.registry.first { $0.id == "copilot" }!
        precondition(aliases.activeTools() == [copilot] && aliases.summary(copilot, .today, visible: [copilot]).partialOutput == 0.00011)
        print("PASS: Copilot aliases, no duplicate tool or partial token total")
        checkStatisticsDirectory()
        checkSoftwareUpdates()
    }

    private static func checkStatisticsDirectory() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("luma-source-test-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("statistics", isDirectory: true)
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        let cache = source.appendingPathComponent("cache/scan_cache.d", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        do {
            try fm.createDirectory(at: cache, withIntermediateDirectories: true)
            try fm.createDirectory(at: empty, withIntermediateDirectories: false)
            let range = ReportRange(.today)
            let day = range.key(range.now)
            func write(_ directory: URL, _ name: String, _ value: Any) throws {
                try JSONSerialization.data(withJSONObject: value).write(to: directory.appendingPathComponent(name), options: .atomic)
            }
            try write(source, "last_usage.json", ["claude": ["ranges": ["today": ["in": 100, "out": 200, "cr": 0, "cw": 0]]]])
            try write(source, "ledger.json", ["tools": ["claude": [day: ["in": 300, "out": 400, "cr": 0, "cw": 0]]]])
            try write(source, "quota_history.json", ["points": [["timestamp": range.now.timeIntervalSince1970, "claudeWeekRemaining": 75]]])
            try write(cache, "manifest.json", ["format": 1, "meta": [:], "shards": ["claude": "claude.fixture.json", "codex": "codex.fixture.json"]])
            try write(cache, "claude.fixture.json", ["entry": ["proj": "/fixture/project", "days": [day: ["in": 500, "out": 0]]]])
            try write(cache, "codex.fixture.json", [:] as [String: Any])
            let snapshot = LocalSnapshot.read(directory: source)
            precondition(snapshot.status == "已读取" && snapshot.summary(.claude, .today, visible: [.claude]).tokens == 0.0003)
            precondition(snapshot.ledger.days(.claude, range: range, visible: [.claude]).first?.tokens == 0.0007)
            precondition(snapshot.history.samples(.claudeWeek).first?.remaining == 0.75)
            precondition(snapshot.projects.recordCount == 1)
            let missing = LocalSnapshot.read(directory: empty)
            precondition(missing.activeTools().isEmpty && missing.ledger.status != "已读取" && missing.history.status != "已读取" && missing.projects.recordCount == 0)
            // 兼容文件夹不经显式导入时，不作为日常统计源。
            precondition(LocalSnapshot.readConfigured(base: source).activeTools().isEmpty)
        } catch { preconditionFailure("Synthetic statistics directory fixture failed") }
        print("PASS: four compatible history files, empty directory isolation, explicit import only")
    }

    private static func checkSoftwareUpdates() {
        let current = ReleaseVersion("0.1.0")!
        precondition(ReleaseVersion("v0.1") == current && ReleaseVersion("0.10.0")! > ReleaseVersion("0.2.9")!)
        precondition(ReleaseVersion("v0.2-beta") == nil && ReleaseVersion("1..2") == nil)
        let payload = Data("synthetic package".utf8)
        let digest = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let name = "Luma-0.2.0-macos-universal.dmg"
        let address = "https://github.com/woshidaxiaa/luma/releases/download/v0.2/\(name)"
        let asset: [String: Any] = ["name": name, "size": payload.count, "state": "uploaded", "digest": "sha256:\(digest)", "browser_download_url": address]
        func fixture(tag: String = "v0.2", prerelease: Bool = false, draft: Bool = false, assets: [[String: Any]]? = nil) -> Data {
            try! JSONSerialization.data(withJSONObject: ["tag_name": tag, "prerelease": prerelease, "draft": draft, "body": "合成更新日志", "assets": assets ?? [asset]])
        }
        let release = try! UpdateService.parse(fixture(), current: current)!
        precondition(release.version == ReleaseVersion("0.2.0") && release.notes == "合成更新日志")
        precondition(try! UpdateService.parse(fixture(tag: "v0.1"), current: current) == nil)
        precondition(try! UpdateService.parse(fixture(tag: "v0.0.9"), current: current) == nil)
        for invalid in [fixture(prerelease: true), fixture(draft: true), fixture(assets: []), fixture(assets: [asset, asset]), fixture(tag: "v0.2-beta")] {
            do { _ = try UpdateService.parse(invalid, current: current); preconditionFailure("Invalid release accepted") } catch { }
        }
        for (key, value) in [("browser_download_url", "https://example.invalid/file" as Any), ("digest", "sha256:invalid" as Any), ("size", UpdateService.maxPackage + 1 as Any), ("state", "new" as Any)] {
            var bad = asset
            bad[key] = value
            do { _ = try UpdateService.parse(fixture(assets: [bad]), current: current); preconditionFailure("Invalid asset accepted") } catch { }
        }
        try! UpdateService.verify(payload, release: release)
        do { try UpdateService.verify(Data(repeating: 0, count: payload.count), release: release); preconditionFailure("Wrong hash accepted") } catch { }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("luma-update-test-\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: directory) }
        let target = directory.appendingPathComponent(name)
        do { try UpdateService.saveVerified(Data(), release: release, to: target); preconditionFailure("Invalid file saved") } catch { }
        precondition(!fm.fileExists(atPath: target.path))
        do { try UpdateService.saveVerified(payload, release: release, to: target) } catch { preconditionFailure("Verified save failed: \(error)") }
        precondition(try! Data(contentsOf: target) == payload)
        precondition(try! target.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
        do { try UpdateService.saveVerified(payload, release: release, to: target); preconditionFailure("Existing file replaced") } catch { }
        print("PASS: stable release comparison, expected GitHub asset, SHA-256, download safety marker, no overwrite")
    }
}
