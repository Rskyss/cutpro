import AppKit
import Foundation

/// 语义化版本号比较器（精准支持 v0.1 / v0.1.2 / v0.10 / v1.0，避免字符串排序误判）
struct SemanticVersion: Comparable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int
    let rawLabel: String

    init?(_ raw: String) {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let stripped = (cleaned.hasPrefix("v") || cleaned.hasPrefix("V")) ? String(cleaned.dropFirst()) : cleaned
        let core = stripped.split(separator: "-", maxSplits: 1).first.map(String.init) ?? stripped
        let parts = core.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return nil }
        self.major = parts[0]
        self.minor = parts.count > 1 ? parts[1] : 0
        self.patch = parts.count > 2 ? parts[2] : 0
        self.rawLabel = cleaned.hasPrefix("v") || cleaned.hasPrefix("V") ? cleaned : "v\(cleaned)"
    }

    var description: String { rawLabel }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

/// 远端可升级版本信息
struct AppReleaseInfo: Equatable {
    let version: SemanticVersion
    let title: String
    let summaryLines: [String]
    let dmgDownloadURL: URL?
    let releasePageURL: URL
    let assetSizeBytes: Int64
}

/// 更新检查与安装状态机
enum AppUpdateState: Equatable {
    case idle
    case checking
    case upToDate
    case available(AppReleaseInfo)
    case downloading(AppReleaseInfo, progress: Double, downloadedBytes: Int64, totalBytes: Int64)
    case installing(AppReleaseInfo)
    case failed(String, fallbackURL: URL?)
}

/// 原生 GitHub Releases 自动检查更新与原子原地替换升级服务
@MainActor
final class UpdateService: NSObject, ObservableObject {
    static let shared = UpdateService()

    nonisolated static let repoOwner = "Rskyss"
    nonisolated static let repoName = "cutpro"
    nonisolated static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest")!
    nonisolated static let releasesPageURL = URL(string: "https://github.com/\(repoOwner)/\(repoName)/releases")!

    @Published var state: AppUpdateState = .idle

    var currentVersionString: String {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.1.2"
        return short.hasPrefix("v") ? short : "v\(short)"
    }

    var currentVersion: SemanticVersion {
        SemanticVersion(currentVersionString) ?? SemanticVersion("0.1.2")!
    }

    /// 供顶部菜单栏弹窗展示克制小圆点提醒
    var hasAvailableUpdate: Bool {
        switch state {
        case .available, .downloading, .installing:
            return true
        default:
            return false
        }
    }

    var availableVersionTag: String? {
        switch state {
        case .available(let info), .downloading(let info, _, _, _), .installing(let info):
            return info.version.rawLabel
        default:
            return nil
        }
    }

    private var downloadSession: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var downloadingRelease: AppReleaseInfo?

    private override init() {
        super.init()
    }

    // MARK: - 1. 检查 GitHub 最新 Release

    func checkForUpdates(silent: Bool = false) {
        switch state {
        case .checking, .downloading, .installing:
            return
        default:
            break
        }

        if !silent {
            state = .checking
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                let latest = try await Self.fetchLatestRelease(currentVersion: self.currentVersionString)
                if latest.version > self.currentVersion {
                    self.state = .available(latest)
                } else if !silent {
                    self.state = .upToDate
                } else {
                    self.state = .idle
                }
            } catch {
                if !silent {
                    let msg: String
                    if let urlErr = error as? URLError {
                        switch urlErr.code {
                        case .notConnectedToInternet:
                            msg = tr("网络未连接，请检查网络后重试", "No internet connection — check network and retry")
                        case .timedOut:
                            msg = tr("连接 GitHub 超时，请稍后重试或浏览器查看", "GitHub timed out — retry later or open in browser")
                        default:
                            msg = tr("暂时无法连接 GitHub，请稍后重试", "Cannot reach GitHub — please try again later")
                        }
                    } else {
                        msg = error.localizedDescription
                    }
                    self.state = .failed(msg, fallbackURL: Self.releasesPageURL)
                }
            }
        }
    }

    /// 拉取并解析 GitHub 最新 Release（静态可独立单测）
    nonisolated static func fetchLatestRelease(currentVersion: String) async throws -> AppReleaseInfo {
        var req = URLRequest(url: latestReleaseAPIURL)
        req.timeoutInterval = 12
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("CutPro/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "CutProUpdate", code: -1, userInfo: [NSLocalizedDescriptionKey: tr("版本接口返回异常", "Unexpected response from update server")])
        }
        guard (200..<300).contains(http.statusCode) else {
            let reason = http.statusCode == 403
                ? tr("请求过于频繁，请稍后再试", "Rate limit reached — please try again later")
                : tr("检查更新失败（状态码 \(http.statusCode)）", "Update check failed (HTTP \(http.statusCode))")
            throw NSError(domain: "CutProUpdate", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: reason])
        }

        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = obj["tag_name"] as? String,
              let version = SemanticVersion(tagName) else {
            throw NSError(domain: "CutProUpdate", code: -2, userInfo: [NSLocalizedDescriptionKey: tr("无法解析最新版本号", "Failed to parse latest version")])
        }

        let title = (obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? tagName
        let body = (obj["body"] as? String) ?? ""
        let pageURL = (obj["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPageURL

        var dmgURL: URL?
        var assetSize: Int64 = 0
        if let assets = obj["assets"] as? [[String: Any]] {
            if let dmgAsset = assets.first(where: { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".dmg") }) {
                if let urlStr = dmgAsset["browser_download_url"] as? String {
                    dmgURL = URL(string: urlStr)
                }
                if let sz = dmgAsset["size"] as? Int64 {
                    assetSize = sz
                } else if let szInt = dmgAsset["size"] as? Int {
                    assetSize = Int64(szInt)
                }
            }
        }

        return AppReleaseInfo(
            version: version,
            title: title,
            summaryLines: extractSummaryLines(from: body, maxCount: 3),
            dmgDownloadURL: dmgURL,
            releasePageURL: pageURL,
            assetSizeBytes: assetSize
        )
    }

    /// 从 Release Notes 提炼简洁的人话要点供设置页展示
    nonisolated static func extractSummaryLines(from body: String, maxCount: Int = 3) -> [String] {
        let lines = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var results: [String] = []
        for line in lines {
            let lowerLine = line.lowercased()
            if line.hasPrefix("#") || line.hasPrefix("解决问题") || line.hasPrefix("新增功能") || line.hasPrefix("优化功能") || line.hasPrefix("修复bug")
                || lowerLine.hasPrefix("what's new") || lowerLine.hasPrefix("features") || lowerLine.hasPrefix("improvements")
                || lowerLine.hasPrefix("bug fixes") || lowerLine.hasPrefix("resolved") {
                continue
            }
            var clean = line
            if let range = clean.range(of: #"^(\d+\.\s*|[-*•]\s*)"#, options: .regularExpression) {
                clean = String(clean[range.upperBound...])
            }
            clean = clean
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !clean.isEmpty {
                results.append(clean)
                if results.count >= maxCount { break }
            }
        }
        return results
    }

    // MARK: - 2. 一键下载与原地原子覆盖重启

    func startDownloadAndInstall(_ release: AppReleaseInfo) {
        guard let dmgURL = release.dmgDownloadURL else {
            NSWorkspace.shared.open(release.releasePageURL)
            return
        }

        // 预检当前运行包路径是否可原地替换
        let appBundleURL = Bundle.main.bundleURL
        guard appBundleURL.pathExtension == "app" else {
            state = .failed(tr("当前为开发运行模式，请通过打包版 CutPro.app 使用自动更新", "Auto-update requires the packaged CutPro.app"), fallbackURL: release.releasePageURL)
            return
        }
        let appPath = appBundleURL.path
        if appPath.hasPrefix("/Volumes/") {
            state = .failed(tr("请先将 CutPro 拖入「应用程序」文件夹后再使用自动更新", "Move CutPro to Applications before updating"), fallbackURL: release.releasePageURL)
            return
        }
        let parentDir = appBundleURL.deletingLastPathComponent().path
        if !FileManager.default.isWritableFile(atPath: parentDir) {
            state = .failed(tr("当前安装目录无写入权限，请点击浏览器手动下载更新", "Folder not writable — download via browser"), fallbackURL: release.releasePageURL)
            return
        }

        cancelDownload()
        downloadingRelease = release
        state = .downloading(release, progress: 0, downloadedBytes: 0, totalBytes: release.assetSizeBytes)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.downloadSession = session

        var req = URLRequest(url: dmgURL)
        req.setValue("CutPro/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: req)
        self.downloadTask = task
        task.resume()
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        downloadSession?.invalidateAndCancel()
        downloadSession = nil
        if let rel = downloadingRelease {
            downloadingRelease = nil
            state = .available(rel)
        }
    }

    private func installDownloadedDMG(at tempLocation: URL, release: AppReleaseInfo) {
        state = .installing(release)

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CutProUpdate-\(UUID().uuidString)", isDirectory: true)
        let dmgFile = workDir.appendingPathComponent("CutPro-update.dmg")
        let mountDir = workDir.appendingPathComponent("mount", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: mountDir, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: tempLocation, to: dmgFile)
        } catch {
            state = .failed(tr("保存更新包失败，请重试或浏览器下载", "Failed to save update — retry or use browser"), fallbackURL: release.releasePageURL)
            return
        }

        let targetAppPath = Bundle.main.bundleURL.path
        let currentPID = ProcessInfo.processInfo.processIdentifier

        Task.detached(priority: .userInitiated) {
            do {
                // 1. 静默挂载下载好的 DMG
                let attach = Process()
                attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                attach.arguments = ["attach", dmgFile.path, "-nobrowse", "-readonly", "-quiet", "-mountpoint", mountDir.path]
                try attach.run()
                attach.waitUntilExit()
                guard attach.terminationStatus == 0 else {
                    throw NSError(domain: "CutProUpdate", code: 10, userInfo: [NSLocalizedDescriptionKey: tr("更新安装包挂载失败，请稍后重试", "Failed to mount update installer — try again")])
                }

                // 2. 校验镜像内包含完整的 CutPro.app
                let sourceApp = mountDir.appendingPathComponent("CutPro.app")
                let sourceExec = sourceApp.appendingPathComponent("Contents/MacOS/CutPro")
                guard FileManager.default.fileExists(atPath: sourceExec.path) else {
                    Self.detachDMG(mountPoint: mountDir.path)
                    try? FileManager.default.removeItem(at: workDir)
                    throw NSError(domain: "CutProUpdate", code: 11, userInfo: [NSLocalizedDescriptionKey: tr("安装包校验失败，请通过浏览器下载", "Installer verification failed — use browser")])
                }

                // 3. 启动脱离当前进程的原子替换重启脚本（失败自动回滚旧版，确保万无一失）
                let scriptURL = workDir.appendingPathComponent("apply_update.sh")
                let scriptContent = """
                #!/bin/zsh
                set -u
                OLD_PID="$1"
                SRC_APP="$2"
                DST_APP="$3"
                MOUNT_DIR="$4"
                WORK_DIR="$5"

                # 等待旧版优雅退出（最多 8 秒）
                for _ in {1..40}; do
                  if ! kill -0 "$OLD_PID" 2>/dev/null; then
                    break
                  fi
                  sleep 0.2
                done

                TMP_NEW="${DST_APP}.updating"
                TMP_BAK="${DST_APP}.backup"
                rm -rf "$TMP_NEW" "$TMP_BAK"

                if /usr/bin/ditto "$SRC_APP" "$TMP_NEW"; then
                  /usr/bin/xattr -cr "$TMP_NEW" 2>/dev/null || true
                  if mv "$DST_APP" "$TMP_BAK" && mv "$TMP_NEW" "$DST_APP"; then
                    rm -rf "$TMP_BAK"
                  else
                    rm -rf "$TMP_NEW"
                    [[ -d "$TMP_BAK" && ! -d "$DST_APP" ]] && mv "$TMP_BAK" "$DST_APP"
                  fi
                else
                  rm -rf "$TMP_NEW"
                fi

                /usr/bin/hdiutil detach "$MOUNT_DIR" -quiet -force 2>/dev/null || true
                rm -rf "$WORK_DIR"
                /usr/bin/open -n "$DST_APP"
                """
                try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

                let helper = Process()
                helper.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
                helper.arguments = ["/bin/zsh", scriptURL.path, "\(currentPID)", sourceApp.path, targetAppPath, mountDir.path, workDir.path]
                helper.standardOutput = FileHandle.nullDevice
                helper.standardError = FileHandle.nullDevice
                try helper.run()

                await MainActor.run {
                    NSApplication.shared.terminate(nil)
                }
            } catch {
                Self.detachDMG(mountPoint: mountDir.path)
                try? FileManager.default.removeItem(at: workDir)
                await MainActor.run {
                    UpdateService.shared.state = .failed(error.localizedDescription, fallbackURL: release.releasePageURL)
                }
            }
        }
    }

    nonisolated private static func detachDMG(mountPoint: String) {
        let detach = Process()
        detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        detach.arguments = ["detach", mountPoint, "-quiet", "-force"]
        try? detach.run()
        detach.waitUntilExit()
    }
}

// MARK: - URLSessionDownloadDelegate（实时回调下载进度）

extension UpdateService: URLSessionDownloadDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        Task { @MainActor in
            guard let release = self.downloadingRelease else { return }
            let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : max(release.assetSizeBytes, 1)
            let progress = min(1.0, max(0.0, Double(totalBytesWritten) / Double(expected)))
            self.state = .downloading(release, progress: progress, downloadedBytes: totalBytesWritten, totalBytes: expected)
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // URLSession 临时文件在回调返回后会被立刻删除，必须同步挪到安全位置
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("cutpro-dl-\(UUID().uuidString).dmg")
        do {
            try FileManager.default.copyItem(at: location, to: staged)
        } catch {
            Task { @MainActor in
                let fallback = self.downloadingRelease?.releasePageURL ?? Self.releasesPageURL
                self.downloadingRelease = nil
                self.state = .failed(tr("读取已下载更新包失败，请重试", "Failed to read update package — try again"), fallbackURL: fallback)
            }
            return
        }

        Task { @MainActor in
            guard let release = self.downloadingRelease else {
                try? FileManager.default.removeItem(at: staged)
                return
            }
            self.downloadingRelease = nil
            self.downloadTask = nil
            self.downloadSession?.finishTasksAndInvalidate()
            self.downloadSession = nil
            self.installDownloadedDMG(at: staged, release: release)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
            return
        }
        Task { @MainActor in
            let fallback = self.downloadingRelease?.releasePageURL ?? Self.releasesPageURL
            self.downloadingRelease = nil
            self.downloadTask = nil
            self.downloadSession?.invalidateAndCancel()
            self.downloadSession = nil
            self.state = .failed(tr("下载更新失败，请检查网络或用浏览器下载", "Download failed — check network or use browser"), fallbackURL: fallback)
        }
    }
}
