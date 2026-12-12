import Darwin
import Foundation
import Security

enum ExtendedCollector {
    static let localIDs: Set<String> = [
        "gemini", "antigravity", "grok", "qoderwork", "qoder", "qodercli", "qodercli_cn", "hermes",
        "zcode", "devin", "minimax", "mimocode", "openclaw", "grok_bot", "doubaowork", "deepseek_harness",
        "opencode", "kimicode", "musecode", "copilot", "codex_reserve"
    ]
    static let connectedIDs = Set(Connection.allCases.filter { $0 != .minimax }.map(\.rawValue))
    static let toolIDs = localIDs.union(connectedIDs)

    enum CollectionError: LocalizedError {
        case missingRuntime, failed, timedOut, directory
        var errorDescription: String? {
            switch self {
            case .missingRuntime: "此构建缺少扩展采集运行时。"
            case .failed: "扩展采集未完成，已保存的结果仍可查看。"
            case .timedOut: "扩展采集超时，下次刷新会重试。"
            case .directory: "扩展采集目录不可用。"
            }
        }
    }

    static func directory(in base: URL) -> URL {
        base.appendingPathComponent("collector", isDirectory: true)
    }

    static func read(in base: URL) -> Data? {
        let file = directory(in: base).appendingPathComponent("projection-v1.json")
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, (1...32 * 1024 * 1024).contains(size) else { return nil }
        return try? Data(contentsOf: file)
    }

    static func collect(in base: URL, home: URL, options: [String: String], resources: URL? = Bundle.main.resourceURL) throws -> Data {
        guard let resources else { throw CollectionError.missingRuntime }
        let files = FileManager.default
        let runtime = resources.appendingPathComponent("CollectorRuntime")
        let program = runtime.appendingPathComponent("bin/python3.14")
        let script = resources.appendingPathComponent("Collector/collector.py")
        guard files.isExecutableFile(atPath: program.path), files.fileExists(atPath: script.path) else {
            throw CollectionError.missingRuntime
        }
        let state = directory(in: base)
        try HistoryImport.prepareBase(state)
        var info = stat()
        guard lstat(state.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else { throw CollectionError.directory }
        let input = Pipe()
        let process = Process()
        process.executableURL = program
        process.arguments = ["-sSPB", script.path, state.path]
        process.currentDirectoryURL = state
        process.environment = [
            "HOME": home.path, "PYTHONHOME": runtime.path, "SSL_CERT_FILE": runtime.appendingPathComponent("roots.pem").path,
            "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"
        ]
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        var settings: [String: Any] = options
        if options["qwenwork_quota_enabled"] != nil { settings["qwenwork_quota_enabled"] = true }
        let encoded = try JSONSerialization.data(withJSONObject: settings)
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: encoded)
        try input.fileHandleForWriting.close()
        guard finished.wait(timeout: .now() + 120) == .success else {
            if process.isRunning { process.terminate() }
            if finished.wait(timeout: .now() + 3) != .success, process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
            throw CollectionError.timedOut
        }
        guard process.terminationStatus == 0, let result = read(in: base) else { throw CollectionError.failed }
        return result
    }

    enum Connection: String, CaseIterable, Identifiable {
        case cursor, zed, sub2api, zai, qwenwork, minimax
        var id: String { rawValue }
        var title: String { Tool.registry.first { $0.id == rawValue }?.rawValue ?? rawValue }
        var fields: [Field] {
            switch self {
            case .cursor: [Field("cursor_admin_api_key", "团队 Admin API Key", secret: true), Field("cursor_member_email", "要统计的团队成员邮箱")]
            case .zed: [Field("zed_user_id", "用户 ID"), Field("zed_access_token", "访问令牌", secret: true)]
            case .sub2api: [Field("sub2api_base_url", "HTTPS 服务地址"), Field("sub2api_api_key", "API Key", secret: true)]
            case .zai: [Field("zai_api_key", "Coding Plan / 套餐 API Key", secret: true),
                        Field("zai_region", "平台", choices: ["global", "bigmodel-cn"])]
            case .qwenwork: []
            case .minimax: [Field("minimax_api_key", "M Plan API Key", secret: true),
                            Field("minimax_region", "平台", choices: ["global", "cn"])]
            }
        }
        var instruction: String {
            switch self {
            case .cursor: "团队管理员在官方控制台的 API Keys 页面创建有用量读取权限的 Admin API Key，再填成员登录邮箱。个人账号可打开官方用量页。"
            case .zed: "在 Zed 登录后，从账户页查看用量和账单。已有组织提供的 Zed Cloud 凭据时，可填写用户 ID 和访问令牌。"
            case .sub2api: "填服务商提供的 HTTPS 接入地址和该面板「API 密钥」里生成的 Key。地址示例 https://api.example.com。"
            case .zai: "在对应平台的 API Keys 页面创建套餐专用 Key。国际站选 Z.ai，open.bigmodel.cn 选智谱开放平台。"
            case .qwenwork: "千问办公运行且已登录时，Luma 自动读取本机额度。"
            case .minimax: "在对应地区的订阅控制台进入 M Plan 或 Coding Plan，复制订阅专用 API Key。"
            }
        }
        func keyPage(region: String) -> URL? {
            let address: String
            switch self {
            case .cursor: address = "https://grok.com/dashboard/api-keys"
            case .zai: address = region == "bigmodel-cn" ? "https://bigmodel.cn/usercenter/proj-mgmt/apikeys" : "https://z.ai/manage-apikey/apikey-list"
            case .minimax: address = region == "cn" ? "https://platform.minimaxi.com/user-center/payment/coding-plan" : "https://platform.minimax.io/console/plan"
            default: return nil
            }
            return URL(string: address)
        }
        var accountPage: URL? {
            switch self {
            case .cursor: URL(string: "https://cursor.com/dashboard")
            case .zed: URL(string: "https://zed.dev/account")
            default: nil
            }
        }
    }

    struct Field: Identifiable {
        let id: String
        let title: String
        let secret: Bool
        let required: Bool
        let choices: [String]
        init(_ id: String, _ title: String, secret: Bool = false, choices: [String] = []) {
            self.id = id
            self.title = title
            self.secret = secret
            self.required = choices.isEmpty
            self.choices = choices
        }
        func choiceTitle(_ choice: String) -> String {
            switch choice {
            case "bigmodel-cn": "智谱开放平台（中国站）"
            case "cn": "中国站"
            case "global": id == "zai_region" ? "Z.ai（国际站）" : "国际站"
            default: choice
            }
        }
    }

    enum Accounts {
        private static let enabledKey = "luma.collector.connections.v1"
        private static let qwenAutomaticKey = "luma.collector.qwenwork.auto.v1"
        private static let service = "io.github.woshidaxiaa.luma.collector"
        struct KeychainError: LocalizedError {
            let status: OSStatus
            var errorDescription: String? { SecCopyErrorMessageString(status, nil) as String? ?? "无法更新钥匙串。" }
        }

        static func enabled(_ defaults: UserDefaults) -> Set<String> {
            var tools = Set(defaults.stringArray(forKey: enabledKey) ?? [])
            if defaults.object(forKey: qwenAutomaticKey) as? Bool ?? true {
                tools.insert(Connection.qwenwork.rawValue)
            } else {
                tools.remove(Connection.qwenwork.rawValue)
            }
            return tools
        }

        static func read(_ enabled: Set<String>) -> [String: String] {
            var options: [String: String] = [:]
            for connection in Connection.allCases where enabled.contains(connection.rawValue) {
                if connection == .qwenwork {
                    options["qwenwork_quota_enabled"] = "1"
                    continue
                }
                var query = attributes(connection)
                query[kSecReturnData as String] = true
                query[kSecMatchLimit as String] = kSecMatchLimitOne
                var data: CFTypeRef?
                if SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess,
                   let data = data as? Data, let values = try? JSONDecoder().decode([String: String].self, from: data) {
                    options.merge(values, uniquingKeysWith: { _, value in value })
                }
            }
            return options
        }

        static func save(_ connection: Connection, fields: [String: String], defaults: UserDefaults) throws {
            if connection == .qwenwork {
                defaults.set(true, forKey: qwenAutomaticKey)
                return
            }
            let sanitized = fields.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let values = sanitized.filter { key, value in connection.fields.contains { $0.id == key && ($0.choices.isEmpty || $0.choices.contains(value)) } &&
                !value.isEmpty && !value.contains("\n") && !value.contains("\r") && value.utf8.count <= 8192 }
            guard connection.fields.allSatisfy({ !$0.required || values[$0.id] != nil }) else {
                throw KeychainError(status: errSecParam)
            }
            if connection == .cursor {
                guard let email = values["cursor_member_email"],
                      email.wholeMatch(of: /[^@\s]+@[^@\s]+\.[^@\s]+/) != nil else {
                    throw KeychainError(status: errSecParam)
                }
            }
            if connection == .sub2api {
                guard let address = values["sub2api_base_url"], let url = URLComponents(string: address),
                      url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else {
                    throw KeychainError(status: errSecParam)
                }
            }
            if !connection.fields.isEmpty {
                let query = attributes(connection)
                let data = try JSONEncoder().encode(values)
                let update = [kSecValueData as String: data]
                var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
                if status == errSecItemNotFound {
                    var added = query
                    added[kSecValueData as String] = data
                    added[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                    status = SecItemAdd(added as CFDictionary, nil)
                }
                guard status == errSecSuccess else { throw KeychainError(status: status) }
            }
            defaults.set(enabled(defaults).union([connection.rawValue]).sorted(), forKey: enabledKey)
        }

        static func remove(_ connection: Connection, defaults: UserDefaults) throws {
            if connection == .qwenwork {
                defaults.set(false, forKey: qwenAutomaticKey)
                return
            }
            if !connection.fields.isEmpty {
                let status = SecItemDelete(attributes(connection) as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            }
            defaults.set(enabled(defaults).subtracting([connection.rawValue]).sorted(), forKey: enabledKey)
        }

        private static func attributes(_ connection: Connection) -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
             kSecAttrAccount as String: connection.rawValue]
        }
    }
}
