import SwiftUI

/// The macOS 27 SDK turns `@State` into a macro whose plugin only ships with Xcode.
/// Spelling the property wrapper through an alias keeps Command Line Tools builds working.
typealias ViewState<Value> = SwiftUI.State<Value>

extension Safety {
    var color: Color {
        switch self {
        case .safe: Tide.kelp
        case .review: .orange
        case .careful: Tide.coral
        }
    }

    var symbol: String {
        switch self {
        case .safe: "checkmark.shield.fill"
        case .review: "eye.fill"
        case .careful: "exclamationmark.triangle.fill"
        }
    }

    var blurb: String {
        switch self {
        case .safe: "Rebuilds itself"
        case .review: "Worth a look"
        case .careful: "May hold your data"
        }
    }
}

struct SafetyBadge: View {
    let safety: Safety

    var body: some View {
        Label(safety.label, systemImage: safety.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(safety.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(safety.color.opacity(0.14)))
            .fixedSize()
            .help(safety.blurb)
    }
}

// MARK: - Item icons

/// Finder icons are slow to look up, and rows redraw while scrolling.
@MainActor
enum IconCache {
    private static var icons: [String: NSImage] = [:]

    static func icon(forFile path: String) -> NSImage {
        if let cached = icons[path] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icons[path] = icon
        return icon
    }
}

/// The real app icon when the item belongs to an app, otherwise a symbol for the tool in the accent colour.
struct JunkIcon: View {
    let item: JunkItem
    let artifactKind: ProjectArtifact.Kind?
    var size: CGFloat = 32

    var body: some View {
        if let app = Self.appPath(for: item) {
            Image(nsImage: IconCache.icon(forFile: app))
                .resizable()
                .frame(width: size + 4, height: size + 4)
                .padding(-2)
        } else {
            SymbolTile(symbol: Self.symbol(for: item, kind: artifactKind), size: size)
        }
    }

    private static func appPath(for item: JunkItem) -> String? {
        let fm = FileManager.default
        if item.id.hasPrefix("editor:") {
            let names = ["Cursor": "Cursor", "Code": "Visual Studio Code", "Code - Insiders": "Visual Studio Code - Insiders",
                         "Windsurf": "Windsurf", "VSCodium": "VSCodium"]
            guard let name = names[String(item.id.dropFirst("editor:".count))] else { return nil }
            return ["/Applications/\(name).app", NSHomeDirectory() + "/Applications/\(name).app"].first(where: fm.fileExists)
        }
        if item.id.hasPrefix("cache:/") {
            let bundleID = (item.id as NSString).lastPathComponent
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
        }
        if item.id == "docker", fm.fileExists(atPath: "/Applications/Docker.app") { return "/Applications/Docker.app" }
        // Uninstalls show the app's own icon; duplicates show the file's.
        if item.id.hasPrefix("app:") { return String(item.id.dropFirst("app:".count)) }
        if item.id.hasPrefix("duplicate:") { return String(item.id.dropFirst("duplicate:".count)) }
        return nil
    }

    private static func symbol(for item: JunkItem, kind: ProjectArtifact.Kind?) -> String {
        if let kind {
            switch kind {
            case .nodeModules: return "shippingbox.fill"
            case .rustTarget: return "gearshape.2.fill"
            case .swiftBuild: return "swift"
            case .cocoaPods: return "circle.hexagongrid.fill"
            case .pythonVenv: return "cube.fill"
            case .nextCache: return "n.square.fill"
            case .gradleProject: return "gearshape.fill"
            }
        }
        let id = item.id.split(separator: ":").first.map(String.init) ?? item.id
        switch id {
        case "npm": return "shippingbox.fill"
        case "yarn": return "shippingbox.fill"
        case "pnpm": return "shippingbox.fill"
        case "bun": return "takeoutbag.and.cup.and.straw.fill"
        case "pip": return "cube.fill"
        case "uv": return "bolt.fill"
        case "conda": return "leaf.fill"
        case "homebrew": return "mug.fill"
        case "gradle": return "gearshape.fill"
        case "cargo": return "shippingbox.circle.fill"
        case "cocoapods": return "circle.hexagongrid.fill"
        case "huggingface": return "face.smiling.inverse"
        case "go": return "hare.fill"
        case "docker": return "ferry.fill"
        case "docker-image": return "square.stack.3d.up.fill"
        case "docker-container": return "shippingbox.fill"
        case "docker-volume": return "cylinder.split.1x2.fill"
        case "docker-buildcache": return "hammer.fill"
        case "orphan": return "puzzlepiece.extension.fill"
        case "agent": return "power"
        case "deriveddata": return "hammer.fill"
        case "simcaches", "simulators": return "iphone"
        case "devicesupport": return "cable.connector"
        case "archives": return "archivebox.fill"
        case "jetbrains": return "hammer.circle.fill"
        case "logs": return "doc.text.fill"
        case "iosbackups": return "iphone.and.arrow.forward"
        case "trash": return "trash.fill"
        default: return "internaldrive.fill"
        }
    }
}

// MARK: - Sidebar pieces

/// Free space at a glance, at the bottom of the sidebar.
struct DiskMiniGauge: View {
    let disk: DiskInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "internaldrive").foregroundStyle(Tide.accentText)
                Text("Macintosh HD").font(.caption.weight(.semibold))
                Spacer()
                Text("\(disk.free.bytes) free").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            GeometryReader { geo in
                // The same shoreline as the Overview: water for used space, sand for free.
                ZStack(alignment: .leading) {
                    Capsule().fill(Tide.sand)
                    Capsule().fill(Tide.shallowWater)
                        .frame(width: geo.size.width * CGFloat(disk.total - disk.free) / CGFloat(max(disk.total, 1)))
                }
            }
            .frame(height: 6)
        }
        .padding(12)
    }
}

/// Shows where Ebb's trashed files are and offers undo / empty, because trashed bytes aren't free yet.
struct TrashBar: View {
    let model: AppModel

    @ViewState private var confirmEmpty = false
    @ViewState private var message: String?

    var body: some View {
        let bytes = model.cleaner.trashedBytes
        if bytes > 0 {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    SymbolTile(symbol: "trash.fill", color: .orange, size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(bytes.bytes) in the Trash").font(.callout.weight(.semibold))
                        Text("Empty it to get the space").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if model.cleaner.isEmptyingTrash {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Emptying the Trash…").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    HStack(spacing: 6) {
                        Button("Undo All") { message = failureText(model.undoAll()) }
                            .buttonStyle(GlassButtonStyle())
                        Button("Empty Trash") { confirmEmpty = true }
                            .buttonStyle(TideButtonStyle(compact: true))
                    }
                    .disabled(model.cleaner.isWorking)
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.orange.opacity(0.1)))
            .padding(.horizontal, 10)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .confirmationDialog("Empty the Trash?", isPresented: $confirmEmpty) {
                Button("Empty Trash", role: .destructive) {
                    message = nil
                    Task { message = await model.emptyTrash() }
                }
            } message: {
                Text("Everything in the Trash is deleted permanently, including items you put there yourself.")
            }
        }
    }

    private func failureText(_ names: [String]) -> String? {
        names.isEmpty ? nil : "Couldn't restore: \(names.joined(separator: ", "))"
    }
}
