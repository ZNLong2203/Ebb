import SwiftUI

// MARK: - Sidebar Banner

/// Compact update banner shown at the bottom of the sidebar above TrashBar.
struct UpdateSidebarCard: View {
    let updater: UpdateChecker

    var body: some View {
        if updater.shouldShowBanner {
            switch updater.state {
            case .available(let release):
                availableCard(release)
            case .downloading(let release, let progress):
                downloadingCard(release, progress: progress)
            case .installing(let release):
                installingCard(release)
            case .readyToRelaunch(let release):
                readyCard(release)
            default:
                EmptyView()
            }
        }
    }

    private func availableCard(_ release: UpdateChecker.Release) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                SymbolTile(symbol: "arrow.down.circle.fill", color: Tide.accent, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ebb \(release.version) available")
                        .font(.callout.weight(.semibold))
                    Text("Current: \(updater.currentVersion)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button { updater.dismissBanner(for: release.version) } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
            HStack(spacing: 6) {
                Button("Update") { updater.showUpdateSheet = true }
                    .buttonStyle(TideButtonStyle(compact: true))
                Button("Later") { updater.dismissBanner(for: release.version) }
                    .buttonStyle(GlassButtonStyle())
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tide.accent.opacity(0.1)))
        .padding(.horizontal, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func downloadingCard(_ release: UpdateChecker.Release, progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SymbolTile(symbol: "arrow.down.circle", color: Tide.accent, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Downloading \(release.version)")
                        .font(.callout.weight(.semibold))
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { updater.showUpdateSheet = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Show update details")
            }
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(Tide.accent)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tide.accent.opacity(0.1)))
        .padding(.horizontal, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func installingCard(_ release: UpdateChecker.Release) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Installing \(release.version)…")
                .font(.callout.weight(.semibold))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tide.accent.opacity(0.1)))
        .padding(.horizontal, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func readyCard(_ release: UpdateChecker.Release) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SymbolTile(symbol: "checkmark.circle.fill", color: Tide.kelp, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ebb \(release.version) ready")
                        .font(.callout.weight(.semibold))
                    Text("Restart to finish updating")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                Button("Restart") { updater.relaunchToApplyStagedUpdate() }
                    .buttonStyle(TideButtonStyle(compact: true))
                Button("Details") { updater.showUpdateSheet = true }
                    .buttonStyle(GlassButtonStyle())
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tide.kelp.opacity(0.12)))
        .padding(.horizontal, 10)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - Welcome Pill

/// Subtle pill shown on the Welcome screen when an update is available or ready.
struct WelcomeUpdatePill: View {
    let updater: UpdateChecker

    var body: some View {
        if updater.shouldShowBanner, let release = updater.availableOrReadyRelease {
            switch updater.state {
            case .readyToRelaunch:
                Button { updater.relaunchToApplyStagedUpdate() } label: {
                    Label("Restart to update to \(release.version)", systemImage: "arrow.clockwise.circle.fill")
                }
                .buttonStyle(GlassButtonStyle(onDark: true))
            case .downloading(_, let progress):
                Button { updater.showUpdateSheet = true } label: {
                    Label("Downloading \(release.version) (\(Int((progress * 100).rounded()))%)", systemImage: "arrow.down.circle")
                }
                .buttonStyle(GlassButtonStyle(onDark: true))
            case .installing:
                Button { updater.showUpdateSheet = true } label: {
                    Label("Installing \(release.version)…", systemImage: "hourglass")
                }
                .buttonStyle(GlassButtonStyle(onDark: true))
            default:
                Button { updater.showUpdateSheet = true } label: {
                    Label("Ebb \(release.version) available", systemImage: "sparkles")
                }
                .buttonStyle(GlassButtonStyle(onDark: true))
            }
        }
    }
}

// MARK: - Update Sheet

/// Full update sheet presenting release notes, install options, Homebrew convenience, and auto-update toggle.
struct UpdateSheet: View {
    @Bindable var updater: UpdateChecker
    @ViewState private var copiedBrew = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch updater.state {
            case .idle, .checking:
                checkingView
            case .upToDate:
                upToDateView
            case .available(let release):
                availableView(release)
            case .downloading(let release, let progress):
                downloadingView(release, progress: progress)
            case .installing(let release):
                installingView(release)
            case .readyToRelaunch(let release):
                readyToRelaunchView(release)
            case .failed(let message):
                failedView(message)
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private var checkingView: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                ProgressView().controlSize(.regular)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Checking for updates…").font(.rounded(20, .bold))
                    Text("Current version: \(updater.currentVersion)").foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack {
                Spacer()
                Button("Close") { updater.showUpdateSheet = false }
                    .buttonStyle(GlassButtonStyle(large: true))
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private var upToDateView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                SymbolTile(symbol: "checkmark.circle.fill", color: Tide.kelp, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You're up to date").font(.rounded(22, .bold))
                    Text("Ebb \(updater.currentVersion) is the latest version.").foregroundStyle(.secondary)
                }
                Spacer()
            }

            autoInstallToggleRow

            HStack {
                Button("GitHub Releases") { updater.openReleasesPage() }
                    .buttonStyle(GlassButtonStyle())
                Spacer()
                Button("Done") { updater.showUpdateSheet = false }
                    .buttonStyle(TideButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func availableView(_ release: UpdateChecker.Release) -> some View {
        let canInPlace = updater.canInstallInPlace && release.zipURL != nil
        let notes = cleanReleaseNotes(release.notes)

        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ebb \(release.version) is available").font(.rounded(22, .bold))
                    Text(versionSubtitle(for: release))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if !notes.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(notes.enumerated()), id: \.offset) { _, line in
                            markdownLine(line)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(12)
                }
                .frame(minHeight: 90, maxHeight: 190)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.45)))
            }

            if !updater.canInstallInPlace {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill").foregroundStyle(Tide.accentText)
                    Text("Ebb is running outside a writable Applications folder, so this update will open as a disk image instead of replacing the app automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            autoInstallToggleRow

            HStack(spacing: 8) {
                Button("View on GitHub") { updater.openReleasesPage(release) }
                    .buttonStyle(GlassButtonStyle())
                if release.dmgURL != nil {
                    Button("Download DMG") { updater.openDownload(release) }
                        .buttonStyle(GlassButtonStyle())
                }
                Button {
                    updater.copyHomebrewCommand()
                    copiedBrew = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedBrew = false
                    }
                } label: {
                    Label(copiedBrew ? "Copied brew command" : "Copy brew upgrade",
                          systemImage: copiedBrew ? "checkmark" : "terminal")
                }
                .buttonStyle(GlassButtonStyle())
            }

            Divider()

            HStack {
                Button("Skip This Version") { updater.skipVersion(release.version) }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Later") { updater.showUpdateSheet = false }
                    .buttonStyle(GlassButtonStyle(large: true))
                    .keyboardShortcut(.cancelAction)
                Button {
                    updater.installUpdate(release)
                } label: {
                    Label(canInPlace ? "Update & Restart" : "Download Ebb.dmg",
                          systemImage: canInPlace ? "arrow.down.circle.fill" : "arrow.down.doc.fill")
                }
                .buttonStyle(TideButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func downloadingView(_ release: UpdateChecker.Release, progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                SymbolTile(symbol: "arrow.down.circle.fill", color: Tide.accent, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Downloading Ebb \(release.version)…").font(.rounded(22, .bold))
                    Text("\(Int((progress * 100).rounded()))% complete")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .tint(Tide.accent)

            HStack {
                Spacer()
                Button("Cancel") { updater.cancelDownload() }
                    .buttonStyle(GlassButtonStyle(large: true))
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func installingView(_ release: UpdateChecker.Release) -> some View {
        HStack(spacing: 14) {
            ProgressView().controlSize(.regular)
            VStack(alignment: .leading, spacing: 2) {
                Text("Installing Ebb \(release.version)…").font(.rounded(20, .bold))
                Text("Ebb will restart automatically in a moment.").foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func readyToRelaunchView(_ release: UpdateChecker.Release) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                SymbolTile(symbol: "checkmark.circle.fill", color: Tide.kelp, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ebb \(release.version) is ready").font(.rounded(22, .bold))
                    Text("Restart now to finish updating, or it will apply automatically the next time you quit Ebb.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            HStack {
                Spacer()
                Button("Later") { updater.showUpdateSheet = false }
                    .buttonStyle(GlassButtonStyle(large: true))
                    .keyboardShortcut(.cancelAction)
                Button { updater.relaunchToApplyStagedUpdate() } label: {
                    Label("Restart & Update", systemImage: "arrow.clockwise")
                }
                .buttonStyle(TideButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func failedView(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                SymbolTile(symbol: "exclamationmark.triangle.fill", color: Tide.coral, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update check failed").font(.rounded(22, .bold))
                    Text(message)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            HStack {
                Button("Open GitHub Releases") { updater.openReleasesPage() }
                    .buttonStyle(GlassButtonStyle())
                Spacer()
                Button("Close") { updater.showUpdateSheet = false }
                    .buttonStyle(GlassButtonStyle(large: true))
                    .keyboardShortcut(.cancelAction)
                Button("Try Again") { updater.checkForUpdates(userInitiated: true) }
                    .buttonStyle(TideButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var autoInstallToggleRow: some View {
        Toggle(isOn: $updater.automaticallyDownloadsAndInstallsUpdates) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Automatically download & install future updates")
                    .font(.callout.weight(.medium))
                Text("Downloads in the background and installs when you restart or quit Ebb.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
        .disabled(!updater.canInstallInPlace)
    }

    private func versionSubtitle(for release: UpdateChecker.Release) -> String {
        if let date = release.publishedAt {
            let formatted = date.formatted(date: .abbreviated, time: .omitted)
            return "You have \(updater.currentVersion) · Released \(formatted)"
        }
        return "You have \(updater.currentVersion)"
    }

    private func markdownLine(_ raw: String) -> Text {
        if let attributed = try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attributed).font(.callout)
        }
        return Text(raw).font(.callout)
    }

    /// Strips the static install boilerplate appended by `scripts/release.sh` when changelog lines exist.
    private func cleanReleaseNotes(_ body: String) -> [String] {
        let lines = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }

        var filtered: [String] = []
        var skippingFence = false
        for line in lines {
            if line.hasPrefix("```") {
                skippingFence.toggle()
                continue
            }
            if skippingFence { continue }
            if line.hasPrefix("**Download [Ebb.dmg]")
                || line == "Or with Homebrew:"
                || line.hasPrefix("brew tap ")
                || line.hasPrefix("brew install --cask") {
                continue
            }
            if !line.isEmpty {
                filtered.append(line)
            }
        }
        return filtered
    }
}
