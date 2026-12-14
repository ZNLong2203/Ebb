import SwiftUI

/// Native macOS Settings window (`Ebb → Settings…`, ⌘,) for controlling update checks and auto-updates.
struct SettingsView: View {
    @Bindable var updater: UpdateChecker
    @ViewState private var copiedBrew = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            Card {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Updates", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Tide.accentText)

                    Toggle(isOn: $updater.automaticallyChecksForUpdates) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatically check for updates")
                                .font(.body.weight(.medium))
                            Text("Checks GitHub Releases on launch and once a day. Only compares version numbers.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)

                    Divider()

                    Toggle(isOn: $updater.automaticallyDownloadsAndInstallsUpdates) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatically download & install updates")
                                .font(.body.weight(.medium))
                            Text("Downloads new versions in the background and installs them when you restart or quit Ebb.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)
                    .disabled(!updater.canInstallInPlace)

                    if !updater.canInstallInPlace {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "info.circle").foregroundStyle(.secondary)
                            Text("Move Ebb to your Applications folder to enable automatic installation.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Divider()

                    HStack(spacing: 10) {
                        actionButton
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            if let lastCheck = updater.lastCheckDate {
                                Text("Last checked \(lastCheck.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Not checked yet")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let skipped = updater.skippedVersion {
                                Button("Reset skipped (\(skipped))") {
                                    updater.clearSkippedVersion()
                                }
                                .buttonStyle(.plain)
                                .font(.caption)
                                .foregroundStyle(Tide.accentText)
                            }
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Button("GitHub Releases") { updater.openReleasesPage() }
                    .buttonStyle(GlassButtonStyle())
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
                Spacer()
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("Ebb").font(.rounded(20, .bold))
                Text("Version \(updater.currentVersion)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            statusPill
        }
    }

    @ViewBuilder private var statusPill: some View {
        switch updater.state {
        case .checking:
            pill(text: "Checking…", color: Tide.accent)
        case .upToDate:
            pill(text: "Up to date", color: Tide.kelp)
        case .available(let release):
            pill(text: "\(release.version) available", color: Tide.accent)
        case .downloading(_, let progress):
            pill(text: "Downloading \(Int((progress * 100).rounded()))%", color: Tide.accent)
        case .installing:
            pill(text: "Installing…", color: Tide.accent)
        case .readyToRelaunch(let release):
            pill(text: "\(release.version) ready", color: Tide.kelp)
        case .failed:
            pill(text: "Check failed", color: Tide.coral)
        case .idle:
            EmptyView()
        }
    }

    private func pill(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    @ViewBuilder private var actionButton: some View {
        switch updater.state {
        case .readyToRelaunch:
            Button { updater.relaunchToApplyStagedUpdate() } label: {
                Label("Restart to Update", systemImage: "arrow.clockwise")
            }
            .buttonStyle(TideButtonStyle(compact: true))
        case .available, .downloading, .installing:
            Button("View Update…") { updater.showUpdateSheet = true }
                .buttonStyle(TideButtonStyle(compact: true))
        case .checking:
            Button { } label: {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking…")
                }
            }
            .buttonStyle(GlassButtonStyle())
            .disabled(true)
        default:
            Button("Check Now") { updater.checkForUpdates(userInitiated: true) }
                .buttonStyle(TideButtonStyle(compact: true))
        }
    }
}
