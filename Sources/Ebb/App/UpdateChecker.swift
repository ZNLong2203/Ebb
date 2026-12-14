import AppKit
import Foundation

/// Semantic version parser supporting optional `v` prefix, 2- or 3-part versions, and `-prerelease` tags.
struct SemVer: Comparable, Sendable, Equatable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: String?

    init?(_ raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }

        // Strip build metadata (+...) if present.
        if let plus = trimmed.firstIndex(of: "+") {
            trimmed = String(trimmed[..<plus])
        }

        let coreAndPre = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let parts = coreAndPre[0].split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
              let major = Int(parts[0]) else { return nil }
        let minor = parts.count > 1 ? Int(parts[1]) : 0
        let patch = parts.count > 2 ? Int(parts[2]) : 0
        guard let minor, let patch, major >= 0, minor >= 0, patch >= 0 else { return nil }

        self.major = major
        self.minor = minor
        self.patch = patch
        if coreAndPre.count > 1, !coreAndPre[1].isEmpty {
            self.prerelease = String(coreAndPre[1])
        } else {
            self.prerelease = nil
        }
    }

    var isPrerelease: Bool { prerelease != nil }

    var normalized: String {
        if let prerelease {
            return "\(major).\(minor).\(patch)-\(prerelease)"
        }
        return "\(major).\(minor).\(patch)"
    }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (_?, nil): return true
        case (nil, _?): return false
        case (let l?, let r?): return l.localizedStandardCompare(r) == .orderedAscending
        }
    }
}

/// Checks GitHub Releases for newer versions of Ebb and optionally downloads & installs them in place.
@Observable @MainActor
final class UpdateChecker {
    struct Release: Equatable, Sendable {
        let version: String
        let tagName: String
        let title: String
        let notes: String
        let htmlURL: URL
        let zipURL: URL?
        let dmgURL: URL?
        let publishedAt: Date?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading(Release, progress: Double)
        case installing(Release)
        case readyToRelaunch(Release)
        case failed(String)
    }

    static let repo = "ZNLong2203/Ebb"
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/ZNLong2203/Ebb/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/ZNLong2203/Ebb/releases")!
    nonisolated static let expectedBundleID = "io.github.znlong2203.ebb"
    static let homebrewUpgradeCommand = "brew upgrade --cask ebb"

    private enum DefaultsKey {
        static let autoCheck = "EbbAutoCheckUpdates"
        static let autoInstall = "EbbAutoInstallUpdates"
        static let skippedVersion = "EbbSkippedUpdateVersion"
        static let lastCheckDate = "EbbUpdateLastCheckDate"
    }

    var automaticallyChecksForUpdates: Bool {
        didSet {
            UserDefaults.standard.set(automaticallyChecksForUpdates, forKey: DefaultsKey.autoCheck)
            if automaticallyChecksForUpdates {
                schedulePeriodicChecks()
            } else {
                periodicTask?.cancel()
                periodicTask = nil
            }
        }
    }

    var automaticallyDownloadsAndInstallsUpdates: Bool {
        didSet {
            UserDefaults.standard.set(automaticallyDownloadsAndInstallsUpdates, forKey: DefaultsKey.autoInstall)
            if automaticallyDownloadsAndInstallsUpdates {
                if !automaticallyChecksForUpdates {
                    automaticallyChecksForUpdates = true
                }
                if case .available(let release) = state, canAutoInstall, release.zipURL != nil {
                    downloadAndStage(release, relaunchImmediately: false)
                }
            }
        }
    }

    private(set) var skippedVersion: String? {
        didSet {
            if let skippedVersion {
                UserDefaults.standard.set(skippedVersion, forKey: DefaultsKey.skippedVersion)
            } else {
                UserDefaults.standard.removeObject(forKey: DefaultsKey.skippedVersion)
            }
        }
    }

    private(set) var lastCheckDate: Date? {
        didSet {
            if let lastCheckDate {
                UserDefaults.standard.set(lastCheckDate, forKey: DefaultsKey.lastCheckDate)
            } else {
                UserDefaults.standard.removeObject(forKey: DefaultsKey.lastCheckDate)
            }
        }
    }

    private(set) var state: State = .idle
    var showUpdateSheet = false {
        didSet {
            if showUpdateSheet {
                bringMainWindowToFront()
            }
        }
    }
    private(set) var bannerDismissedForVersion: String?

    @ObservationIgnored private var periodicTask: Task<Void, Never>?
    @ObservationIgnored private var activeDownloadTask: Task<Void, Never>?
    @ObservationIgnored private var stagedAppURL: URL?
    @ObservationIgnored private var stagedDirectoryURL: URL?
    @ObservationIgnored private var stagedVersion: String?
    @ObservationIgnored private var didLaunchInstaller = false

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: DefaultsKey.autoCheck) == nil {
            self.automaticallyChecksForUpdates = true
        } else {
            self.automaticallyChecksForUpdates = defaults.bool(forKey: DefaultsKey.autoCheck)
        }
        self.automaticallyDownloadsAndInstallsUpdates = defaults.bool(forKey: DefaultsKey.autoInstall)
        self.skippedVersion = defaults.string(forKey: DefaultsKey.skippedVersion)
        self.lastCheckDate = defaults.object(forKey: DefaultsKey.lastCheckDate) as? Date
    }

    // MARK: - Environment & Capabilities

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.0.0-dev"
    }

    var isDevBuild: Bool {
        currentVersion.contains("dev") || currentVersion == "0.0.0"
    }

    /// True when running from a writable `.app` bundle outside a read-only DMG volume or App Translocation.
    var canInstallInPlace: Bool {
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        guard bundleURL.pathExtension == "app" else { return false }
        let path = bundleURL.path
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
            return false
        }
        let parentPath = bundleURL.deletingLastPathComponent().path
        return FileManager.default.isWritableFile(atPath: parentPath)
    }

    var canAutoInstall: Bool {
        canInstallInPlace && !isDevBuild
    }

    var isHomebrewInstall: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: "/opt/homebrew/Caskroom/ebb")
            || fm.fileExists(atPath: "/usr/local/Caskroom/ebb")
    }

    var shouldShowBanner: Bool {
        switch state {
        case .available(let release):
            return bannerDismissedForVersion != release.version && skippedVersion != release.version
        case .downloading, .installing, .readyToRelaunch:
            return true
        case .idle, .checking, .upToDate, .failed:
            return false
        }
    }

    var availableOrReadyRelease: Release? {
        switch state {
        case .available(let release),
             .downloading(let release, _),
             .installing(let release),
             .readyToRelaunch(let release):
            return release
        case .idle, .checking, .upToDate, .failed:
            return nil
        }
    }

    // MARK: - Lifecycle

    func start() {
        cleanupStaleStagingDirectories()
        if automaticallyChecksForUpdates {
            schedulePeriodicChecks()
        }
    }

    private func schedulePeriodicChecks() {
        periodicTask?.cancel()
        periodicTask = Task { [weak self] in
            // Let the window appear smoothly before making any background request.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }

            if !self.isDevBuild,
               self.lastCheckDate.map({ Date().timeIntervalSince($0) >= 4 * 3600 }) ?? true {
                await self.performCheck(userInitiated: false)
            }

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(24 * 3600))
                guard !Task.isCancelled else { return }
                if self.automaticallyChecksForUpdates && !self.isDevBuild {
                    await self.performCheck(userInitiated: false)
                }
            }
        }
    }

    // MARK: - Checking GitHub Releases

    func checkForUpdates(userInitiated: Bool) {
        if userInitiated {
            showUpdateSheet = true
            bannerDismissedForVersion = nil
            switch state {
            case .downloading, .installing, .readyToRelaunch:
                return
            default:
                break
            }
        }
        Task {
            await performCheck(userInitiated: userInitiated)
        }
    }

    private func performCheck(userInitiated: Bool) async {
        switch state {
        case .checking, .downloading, .installing, .readyToRelaunch:
            return
        default:
            break
        }

        let previousState = state
        if userInitiated {
            state = .checking
        }

        do {
            let release = try await fetchLatestRelease()
            lastCheckDate = Date()

            guard let release else {
                state = userInitiated ? .upToDate : (previousState == .idle ? .idle : previousState)
                return
            }

            let isNewer = isVersion(release.version, newerThan: currentVersion)
            if isNewer {
                if !userInitiated && skippedVersion == release.version {
                    state = previousState == .checking ? .idle : previousState
                    return
                }
                if stagedVersion == release.version, stagedAppURL != nil {
                    state = .readyToRelaunch(release)
                    return
                }
                state = .available(release)
                if !userInitiated && automaticallyDownloadsAndInstallsUpdates && canAutoInstall && release.zipURL != nil {
                    downloadAndStage(release, relaunchImmediately: false)
                }
            } else {
                state = userInitiated ? .upToDate : .idle
            }
        } catch {
            if userInitiated {
                state = .failed(friendlyErrorMessage(error))
            } else {
                state = previousState == .checking ? .idle : previousState
            }
        }
    }

    private func fetchLatestRelease() async throws -> Release? {
        var request = URLRequest(url: Self.latestReleaseAPI)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Ebb/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }
        if http.statusCode == 404 {
            return nil
        }
        if http.statusCode == 403 || http.statusCode == 429 {
            throw UpdateError.rateLimited
        }
        guard (200..<300).contains(http.statusCode) else {
            throw UpdateError.httpStatus(http.statusCode)
        }

        let dto = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
        return Self.parseReleaseDTO(dto)
    }

    static func parseReleaseDTO(_ dto: GitHubReleaseDTO) -> Release? {
        guard !dto.draft, !dto.prerelease else { return nil }
        guard let htmlURL = URL(string: dto.htmlUrl) else { return nil }

        let parsedVersion = SemVer(dto.tagName)?.normalized
            ?? dto.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let zipAsset = dto.assets.first { $0.name.hasSuffix(".zip") && $0.name.localizedCaseInsensitiveContains("Ebb") }
            ?? dto.assets.first { $0.name.hasSuffix(".zip") }
        let dmgAsset = dto.assets.first { $0.name.hasSuffix(".dmg") }

        let publishedAt: Date? = dto.publishedAt.flatMap { raw in
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = iso.date(from: raw) { return d }
            iso.formatOptions = [.withInternetDateTime]
            return iso.date(from: raw)
        }

        return Release(
            version: parsedVersion,
            tagName: dto.tagName,
            title: dto.name?.isEmpty == false ? dto.name! : "Ebb \(parsedVersion)",
            notes: dto.body ?? "",
            htmlURL: htmlURL,
            zipURL: zipAsset.flatMap { URL(string: $0.browserDownloadUrl) },
            dmgURL: dmgAsset.flatMap { URL(string: $0.browserDownloadUrl) },
            publishedAt: publishedAt
        )
    }

    private func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        guard let cand = SemVer(candidate), let curr = SemVer(current) else {
            return candidate != current
        }
        return cand > curr
    }

    // MARK: - Download, Stage, and Atomic Swap

    func installUpdate(_ release: Release) {
        if stagedVersion == release.version, stagedAppURL != nil {
            relaunchToApplyStagedUpdate()
            return
        }
        guard canInstallInPlace, release.zipURL != nil else {
            openDownload(release)
            return
        }
        downloadAndStage(release, relaunchImmediately: true)
    }

    func cancelDownload() {
        activeDownloadTask?.cancel()
        activeDownloadTask = nil
    }

    private func downloadAndStage(_ release: Release, relaunchImmediately: Bool) {
        guard let zipURL = release.zipURL else {
            if relaunchImmediately { openDownload(release) }
            return
        }
        activeDownloadTask?.cancel()
        state = .downloading(release, progress: 0)

        activeDownloadTask = Task { [weak self] in
            guard let self else { return }
            let stageDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("EbbUpdate-\(release.version)-\(UUID().uuidString)", isDirectory: true)
            let zipDestination = stageDir.appendingPathComponent("Ebb-\(release.version).zip")

            do {
                try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)

                try await Self.downloadFile(from: zipURL, to: zipDestination) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if case .downloading(let active, _) = self.state, active.version == release.version {
                            self.state = .downloading(active, progress: fraction)
                        }
                    }
                }
                try Task.checkCancellation()

                if relaunchImmediately {
                    self.state = .installing(release)
                }

                let appURL = try await Self.extractAndValidateApp(zipURL: zipDestination, into: stageDir)
                try? FileManager.default.removeItem(at: zipDestination)
                try Task.checkCancellation()

                self.replaceStagedBuild(appURL: appURL, directoryURL: stageDir, version: release.version)

                if relaunchImmediately {
                    self.relaunchToApplyStagedUpdate()
                } else {
                    self.state = .readyToRelaunch(release)
                }
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: stageDir)
                self.state = .available(release)
            } catch {
                try? FileManager.default.removeItem(at: stageDir)
                if relaunchImmediately {
                    self.state = .failed("Could not install Ebb \(release.version): \(error.localizedDescription)")
                } else {
                    self.state = .available(release)
                }
            }
            self.activeDownloadTask = nil
        }
    }

    private func replaceStagedBuild(appURL: URL, directoryURL: URL, version: String) {
        if let oldDir = stagedDirectoryURL, oldDir != directoryURL {
            try? FileManager.default.removeItem(at: oldDir)
        }
        stagedAppURL = appURL
        stagedDirectoryURL = directoryURL
        stagedVersion = version
    }

    func relaunchToApplyStagedUpdate() {
        guard launchSwapHelper(relaunch: true) else { return }
        NSApp.terminate(nil)
    }

    func applyStagedUpdateOnQuit() {
        _ = launchSwapHelper(relaunch: false)
    }

    private func launchSwapHelper(relaunch: Bool) -> Bool {
        guard !didLaunchInstaller,
              let stagedAppURL,
              FileManager.default.fileExists(atPath: stagedAppURL.path),
              canInstallInPlace else {
            return false
        }
        didLaunchInstaller = true

        let destAppPath = Bundle.main.bundleURL.standardizedFileURL.path
        let stageDirPath = stagedDirectoryURL?.path ?? stagedAppURL.deletingLastPathComponent().path
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        let relaunchFlag = relaunch ? "1" : "0"

        // Wait for the running Ebb process to exit, swap the bundle atomically with rollback,
        // clear quarantine on the new bundle, and optionally reopen Ebb.
        let script = """
        PID="$1"
        STAGED_APP="$2"
        DEST_APP="$3"
        RELAUNCH="$4"
        STAGE_DIR="$5"
        BACKUP="${DEST_APP}.ebb-old"

        i=0
        while kill -0 "$PID" 2>/dev/null && [ "$i" -lt 150 ]; do
            sleep 0.1
            i=$((i + 1))
        done

        rm -rf "$BACKUP"
        if [ -e "$DEST_APP" ]; then
            mv "$DEST_APP" "$BACKUP" || exit 1
        fi
        if ! mv "$STAGED_APP" "$DEST_APP"; then
            [ -e "$BACKUP" ] && mv "$BACKUP" "$DEST_APP"
            exit 1
        fi

        rm -rf "$BACKUP" "$STAGE_DIR"
        /usr/bin/xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true

        if [ "$RELAUNCH" = "1" ]; then
            /usr/bin/open "$DEST_APP"
        fi
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "--", pid, stagedAppURL.path, destAppPath, relaunchFlag, stageDirPath]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return true
        } catch {
            didLaunchInstaller = false
            return false
        }
    }

    private nonisolated static func downloadFile(
        from remoteURL: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let delegate = DownloadDelegate(destination: destination, onProgress: onProgress)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let task = session.downloadTask(with: remoteURL)
        try await withTaskCancellationHandler {
            try await delegate.wait(for: task)
        } onCancel: {
            task.cancel()
        }
    }

    private nonisolated static func extractAndValidateApp(zipURL: URL, into stageDir: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", zipURL.path, stageDir.path]
            let errPipe = Pipe()
            process.standardError = errPipe
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "ditto failed"
                throw UpdateError.extractionFailed(msg.trimmingCharacters(in: .whitespacesAndNewlines))
            }

            let appURL = stageDir.appendingPathComponent("Ebb.app", isDirectory: true)
            let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
            let executableURL = appURL.appendingPathComponent("Contents/MacOS/Ebb")
            let fm = FileManager.default
            guard fm.fileExists(atPath: appURL.path),
                  fm.isExecutableFile(atPath: executableURL.path),
                  let plistData = try? Data(contentsOf: plistURL),
                  let info = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                  (info["CFBundleIdentifier"] as? String) == expectedBundleID else {
                throw UpdateError.invalidBundle
            }

            let xattr = Process()
            xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            xattr.arguments = ["-dr", "com.apple.quarantine", appURL.path]
            xattr.standardOutput = FileHandle.nullDevice
            xattr.standardError = FileHandle.nullDevice
            try? xattr.run()
            xattr.waitUntilExit()

            return appURL
        }.value
    }

    private func cleanupStaleStagingDirectories() {
        let tmp = FileManager.default.temporaryDirectory
        guard let entries = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return }
        for entry in entries where entry.lastPathComponent.hasPrefix("EbbUpdate-") {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    // MARK: - User Actions

    func skipVersion(_ version: String) {
        skippedVersion = version
        if case .available(let release) = state, release.version == version {
            state = .idle
        }
        showUpdateSheet = false
    }

    func clearSkippedVersion() {
        skippedVersion = nil
    }

    func dismissBanner(for version: String) {
        bannerDismissedForVersion = version
    }

    private func bringMainWindowToFront() {
        NSApp.activate(ignoringOtherApps: true)
        if let mainWindow = NSApp.windows.first(where: {
            $0.canBecomeMain && ($0.identifier?.rawValue.localizedCaseInsensitiveContains("Settings") != true)
        }) {
            mainWindow.makeKeyAndOrderFront(nil)
        }
    }

    func openDownload(_ release: Release) {
        NSWorkspace.shared.open(release.dmgURL ?? release.htmlURL)
    }

    func openReleasesPage(_ release: Release? = nil) {
        NSWorkspace.shared.open(release?.htmlURL ?? Self.releasesPageURL)
    }

    func copyHomebrewCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.homebrewUpgradeCommand, forType: .string)
    }

    private func friendlyErrorMessage(_ error: Error) -> String {
        if let updateError = error as? UpdateError {
            return updateError.localizedDescription
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "You appear to be offline. Connect to the internet and try again."
            case .timedOut:
                return "GitHub took too long to respond. Try again in a moment."
            default:
                return urlError.localizedDescription
            }
        }
        return error.localizedDescription
    }

    #if DEBUG
    func loadDemoUpdate(ready: Bool = false) {
        let demo = Release(
            version: "9.9.0",
            tagName: "v9.9.0",
            title: "Ebb 9.9.0",
            notes: """
            ## What's Changed
            * Added automatic update notifications and one-click in-app updates
            * Faster Xcode DerivedData & simulator cleanup
            * Improved Disk Map hover details
            """,
            htmlURL: Self.releasesPageURL,
            zipURL: URL(string: "https://github.com/ZNLong2203/Ebb/releases/download/v9.9.0/Ebb-9.9.0.zip"),
            dmgURL: URL(string: "https://github.com/ZNLong2203/Ebb/releases/download/v9.9.0/Ebb.dmg"),
            publishedAt: Date()
        )
        bannerDismissedForVersion = nil
        state = ready ? .readyToRelaunch(demo) : .available(demo)
    }
    #endif
}

// MARK: - GitHub Release DTO & Errors

struct GitHubReleaseDTO: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let name: String
        let browserDownloadUrl: String

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadUrl = "browser_download_url"
        }
    }

    let tagName: String
    let name: String?
    let body: String?
    let htmlUrl: String
    let publishedAt: String?
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlUrl = "html_url"
        case publishedAt = "published_at"
        case draft
        case prerelease
        case assets
    }
}

private enum UpdateError: LocalizedError {
    case invalidResponse
    case rateLimited
    case httpStatus(Int)
    case extractionFailed(String)
    case invalidBundle

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            "Unexpected response from GitHub."
        case .rateLimited:
            "GitHub API rate limit reached. Open the Releases page directly or try again shortly."
        case .httpStatus(let code):
            "GitHub returned HTTP \(code)."
        case .extractionFailed(let detail):
            "Failed to unpack the update archive (\(detail))."
        case .invalidBundle:
            "The downloaded archive didn't contain a valid Ebb app bundle."
        }
    }
}

// MARK: - Download Delegate

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var finished = false

    init(destination: URL, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func wait(for task: URLSessionDownloadTask) async throws {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            continuation = cont
            lock.unlock()
            task.resume()
        }
    }

    private func resume(with result: Result<Void, Error>) {
        lock.lock()
        guard !finished, let cont = continuation else {
            lock.unlock()
            return
        }
        finished = true
        continuation = nil
        lock.unlock()
        cont.resume(with: result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(fraction)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: location, to: destination)
            onProgress(1.0)
            resume(with: .success(()))
        } catch {
            resume(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if (error as NSError).code == NSURLErrorCancelled {
                resume(with: .failure(CancellationError()))
            } else {
                resume(with: .failure(error))
            }
        }
    }
}
