import Foundation
import CryptoKit

// 各来源独立离线契约测试。仅使用合成统计字段，不读取用户数据。
enum SourceChecks {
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
        let suite = "luma.directory.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: root) }
        precondition(LocalSnapshot.preferredDirectory(defaults: defaults) == LocalSnapshot.defaultDirectory)
        defaults.set("relative/path", forKey: LocalSnapshot.directoryPreferenceKey)
        precondition(LocalSnapshot.preferredDirectory(defaults: defaults) == LocalSnapshot.defaultDirectory)
        defaults.set(source.path, forKey: LocalSnapshot.directoryPreferenceKey)
        let preferred = LocalSnapshot.preferredDirectory(defaults: defaults)
        precondition(preferred == source.standardizedFileURL)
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
            let snapshot = LocalSnapshot.read(directory: preferred)
            precondition(snapshot.status == "已读取" && snapshot.summary(.claude, .today, visible: [.claude]).tokens == 0.0003)
            precondition(snapshot.ledger.days(.claude, range: range, visible: [.claude]).first?.tokens == 0.0007)
            precondition(snapshot.history.samples(.claudeWeek).first?.remaining == 0.75)
            precondition(snapshot.projects.recordCount == 1)
            let missing = LocalSnapshot.read(directory: empty)
            precondition(missing.activeTools().isEmpty && missing.ledger.status != "已读取" && missing.history.status != "已读取" && missing.projects.recordCount == 0)
            defaults.removeObject(forKey: LocalSnapshot.directoryPreferenceKey)
            precondition(LocalSnapshot.preferredDirectory(defaults: defaults) == LocalSnapshot.defaultDirectory)
        } catch { preconditionFailure("Synthetic statistics directory fixture failed") }
        print("PASS: configurable statistics directory, four data sources, empty directory isolation, default preference")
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
