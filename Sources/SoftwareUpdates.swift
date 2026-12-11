import Foundation
import CryptoKit
import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ReleaseVersion: Comparable, Sendable {
    let parts: [Int]
    init?(_ raw: String) {
        let value = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
        let segments = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(segments.count), segments.allSatisfy({ !$0.isEmpty && $0.count <= 9 && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        var numbers = segments.compactMap { Int($0) }
        guard numbers.count == segments.count else { return nil }
        if numbers.count == 2 { numbers.append(0) }
        parts = numbers
    }
    var description: String { parts.map(String.init).joined(separator: ".") }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
}

struct UpdateRelease: Sendable {
    let version: ReleaseVersion
    let notes: String
    let name: String
    let url: URL
    let size: Int
    let digest: String
}

private enum UpdateFailure: LocalizedError {
    case badResponse, unsupportedRelease, invalidPackage, tooLarge, unsafeSave
    var errorDescription: String? {
        switch self {
        case .badResponse: "无法读取 GitHub 的发布信息，请稍后重试。"
        case .unsupportedRelease: "新版缺少可验证的通用安装包，请在 GitHub 发布页查看。"
        case .invalidPackage: "安装包大小或 SHA-256 不匹配，未保存文件。"
        case .tooLarge: "发布数据超过允许大小，请在 GitHub 发布页查看。"
        case .unsafeSave: "无法保留系统下载安全标记，未保存安装包。"
        }
    }
}

// 只读取固定公开仓库，不使用 GitHub 登录信息或本地统计数据。
enum UpdateService {
    static let repository = "woshidaxiaa/luma"
    static let releasePage = URL(string: "https://github.com/\(repository)/releases")!
    static let api = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let maxPackage = 64 * 1024 * 1024
    private struct APIRelease: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int
            let state: String
            let browser_download_url: String
            let digest: String?
        }
        let tag_name: String
        let draft, prerelease: Bool
        let body: String?
        let assets: [Asset]
    }
    static func parse(_ data: Data, current: ReleaseVersion) throws -> UpdateRelease? {
        guard let release = try? JSONDecoder().decode(APIRelease.self, from: data),
              !release.draft, !release.prerelease, let version = ReleaseVersion(release.tag_name),
              release.tag_name == "v\(version.description)" || release.tag_name == "v\(version.parts[0]).\(version.parts[1])" && version.parts[2] == 0 else { throw UpdateFailure.badResponse }
        guard version > current else { return nil }
        let name = "Luma-\(version.description)-macos-universal.dmg"
        let assets = release.assets.filter { $0.name == name }
        let url = URL(string: "https://github.com/\(repository)/releases/download/\(release.tag_name)/\(name)")!
        guard assets.count == 1, let asset = assets.first, asset.state == "uploaded",
              asset.size > 0, asset.size <= maxPackage, asset.browser_download_url == url.absoluteString,
              let raw = asset.digest, raw.hasPrefix("sha256:") else { throw UpdateFailure.unsupportedRelease }
        let digest = String(raw.dropFirst(7)).lowercased()
        guard digest.utf8.count == 64, digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw UpdateFailure.unsupportedRelease }
        return UpdateRelease(version: version, notes: String((release.body ?? "暂无更新日志。").prefix(16_000)), name: name, url: url, size: asset.size, digest: digest)
    }
    static func verify(_ data: Data, release: UpdateRelease) throws {
        guard data.count == release.size, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == release.digest else { throw UpdateFailure.invalidPackage }
    }
    private final class RedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            guard task.originalRequest?.url?.host == "github.com", let url = request.url,
                  UpdateService.isAssetHost(url), url.host == "release-assets.githubusercontent.com" || url.host == "objects.githubusercontent.com" else { return nil }
            return request
        }
    }
    private static func isAssetHost(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && (url.port == nil || url.port == 443) && ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(url.host ?? "")
    }
    private static func fetch(_ url: URL, limit: Int, metadata: Bool) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        let session = URLSession(configuration: configuration, delegate: RedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Luma-Update", forHTTPHeaderField: "User-Agent")
        if metadata { request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, let finalURL = response.url,
              metadata ? finalURL == api : isAssetHost(finalURL) else { throw UpdateFailure.badResponse }
        guard response.expectedContentLength <= Int64(limit) else { throw UpdateFailure.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw UpdateFailure.tooLarge }
            data.append(byte)
        }
        return data
    }
    static func latest(current: ReleaseVersion) async throws -> UpdateRelease? {
        let data = try await fetch(api, limit: 1024 * 1024, metadata: true)
        return try parse(data, current: current)
    }
    static func download(_ release: UpdateRelease, to destination: URL) async throws {
        let data = try await fetch(release.url, limit: release.size, metadata: false)
        try saveVerified(data, release: release, to: destination)
    }
    static func saveVerified(_ data: Data, release: UpdateRelease, to destination: URL) throws {
        try verify(data, release: release)
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("luma-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: directory) }
        var file = directory.appendingPathComponent(release.name)
        try data.write(to: file, options: .atomic)
        // 保留 macOS 对网络下载文件的安全检查；不挂载、启动或替换应用。
        var values = URLResourceValues()
        values.quarantineProperties = ["LSQuarantineType": "LSQuarantineTypeWebDownload", "LSQuarantineAgentName": "Luma", "LSQuarantineDataURL": release.url.absoluteString, "LSQuarantineOriginURL": releasePage.absoluteString]
        try file.setResourceValues(values)
        guard try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil else { throw UpdateFailure.unsafeSave }
        try fm.copyItem(at: file, to: destination)
        if (try? destination.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties) == nil {
            try? fm.removeItem(at: destination)
            throw UpdateFailure.unsafeSave
        }
    }
}

@MainActor @Observable final class SoftwareUpdates {
    private static let preferenceKey = "luma.updates.automatic.v1"
    private let defaults: UserDefaults
    let currentVersion: String
    var automatic: Bool {
        didSet { defaults.set(automatic, forKey: Self.preferenceKey) }
    }
    private(set) var release: UpdateRelease?
    private(set) var busy = false
    private(set) var status = "尚未检查更新"
    private(set) var savedFile: URL?
    var showReminder = false
    init(defaults: UserDefaults) {
        self.defaults = defaults
        automatic = defaults.object(forKey: Self.preferenceKey) as? Bool ?? true
        currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发构建"
    }
    func check(automaticCheck: Bool = false) {
        guard !busy, !automaticCheck || automatic else { return }
        guard let current = ReleaseVersion(currentVersion) else { status = "请使用打包后的 Luma 检查更新"; return }
        busy = true
        status = "正在检查更新…"
        release = nil
        savedFile = nil
        Task {
            defer { busy = false }
            do {
                release = try await UpdateService.latest(current: current)
                if let release {
                    status = "发现新版 v\(release.version.description)"
                    if automaticCheck && automatic { showReminder = true }
                } else { status = "当前已是最新版本" }
            } catch { status = (error as? UpdateFailure)?.localizedDescription ?? "检查失败，请检查网络后重试。" }
        }
    }
    func download() {
        guard !busy, let release else { return }
        let panel = NSSavePanel()
        panel.title = "保存已校验的安装包"
        panel.message = "下载后将校验 SHA-256。请保存到新的文件名，不会覆盖已有文件。"
        panel.nameFieldStringValue = release.name
        panel.allowedContentTypes = [UTType(filenameExtension: "dmg") ?? .diskImage]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        guard !FileManager.default.fileExists(atPath: destination.path) else { status = "文件已存在，请选择新的文件名。"; return }
        busy = true
        savedFile = nil
        status = "正在下载安装包并校验…"
        Task {
            defer { busy = false }
            do {
                try await UpdateService.download(release, to: destination)
                savedFile = destination
                status = "SHA-256 校验通过，安装包已保存"
            } catch { status = (error as? UpdateFailure)?.localizedDescription ?? "下载或保存失败，请重试。" }
        }
    }
    func revealSavedFile() {
        if let savedFile { NSWorkspace.shared.activateFileViewerSelecting([savedFile]) }
    }
}

struct SoftwareUpdateCard: View {
    @Bindable var updates: SoftwareUpdates
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("软件更新", systemImage: "arrow.down.circle").font(.headline)
            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("当前版本"); Spacer()
                        Text(updates.currentVersion).font(.caption).foregroundStyle(muted)
                        Button("检查更新") { updates.check() }.buttonStyle(.bordered).disabled(updates.busy)
                    }
                    Toggle("启动时自动检查更新", isOn: $updates.automatic).toggleStyle(.switch).tint(coral)
                    Text("仅访问 GitHub 公开发布信息，不上传本地统计。")
                        .font(.caption).foregroundStyle(muted)
                    Divider()
                    HStack(spacing: 8) {
                        if updates.busy { ProgressView().controlSize(.small).accessibilityLabel("正在处理更新") }
                        Text(updates.status).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                    }
                    if let release = updates.release {
                        Text("更新日志").font(.caption.weight(.semibold))
                        ScrollView {
                            Text(release.notes).font(.caption).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 132).padding(8).background(wash, in: RoundedRectangle(cornerRadius: 8))
                        HStack {
                            Button("下载并校验") { updates.download() }.buttonStyle(.borderedProminent).tint(ink).disabled(updates.busy)
                            if updates.savedFile != nil { Button("在 Finder 中显示") { updates.revealSavedFile() }.buttonStyle(.bordered) }
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: Int64(release.size), countStyle: .file)).font(.caption).foregroundStyle(muted)
                        }
                        Text("校验 GitHub 提供的 SHA-256，仅验证完整性；保存后需手动安装。系统安全检查仍然有效。")
                            .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Link("查看 GitHub 发布页面", destination: UpdateService.releasePage).font(.caption)
                }
            }
        }
    }
}
