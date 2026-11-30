import SwiftUI

struct OverviewView: View {
    let model: AppModel

    /// What "Clean" on this screen removes: everything rated safe and selected by default.
    private var safeItems: [JunkItem] { model.allItems.filter { $0.safety == .safe && $0.isPreselected } }

    var body: some View {
        let safeBytes = safeItems.reduce(0) { $0 + $1.size }
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header(safeBytes: safeBytes)
                Shoreline(disk: model.disk, cleanable: safeBytes, inTrash: model.cleaner.trashedBytes,
                          isHeld: model.cleanFlow != nil)
                actions(safeBytes: safeBytes)
                biggestSafe
                moreWays
                HStack(alignment: .top, spacing: 18) {
                    TopFolders(model: model)
                    VStack(spacing: 18) {
                        systemData
                        scanStats
                    }
                    .frame(width: 300)
                }
                if let skipped = model.result?.skipped, !skipped.isEmpty {
                    skippedNote(skipped)
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 30)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - The finding

    private func header(safeBytes: Int64) -> some View {
        let trashed = model.cleaner.trashedBytes
        let worthALook = max(0, model.allItems.reduce(0) { $0 + $1.size } - safeBytes)
        let title = safeBytes > 0 ? "You can safely clean \(safeBytes.bytes)"
            : trashed > 0 ? "\(trashed.bytes) is waiting in the Trash"
            : "Nothing safe to clean right now"
        let detail = safeBytes > 0 ? "Caches and build folders that rebuild themselves. \(worthALook.bytes) more is worth a look."
            : trashed > 0 ? "Empty the Trash to turn it into free space, or undo from the sidebar."
            : "\(worthALook.bytes) more is worth a look in Developer Junk."
        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 36, weight: .bold))
                .tracking(-0.6)
                .contentTransition(.numericText())
            Text(detail)
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(.easeInOut(duration: 0.4), value: title)
    }

    private func actions(safeBytes: Int64) -> some View {
        HStack(spacing: 12) {
            Button { model.requestClean(safeItems) } label: {
                Label("Clean \(safeBytes.bytes)", systemImage: "trash")
            }
            .buttonStyle(TideButtonStyle())
            .disabled(safeItems.isEmpty || model.isScanning || model.cleaner.isWorking)
            Button("Review all \(model.allItems.reduce(0) { $0 + $1.size }.bytes)") { model.section = .junk }
                .buttonStyle(GlassButtonStyle(large: true))
            Text("You'll see every item before anything is touched.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var biggestSafe: some View {
        // The same items the Clean button takes, so the list adds up to its number.
        let items = Array(safeItems.sorted { $0.size > $1.size }.prefix(4))
        if !items.isEmpty {
            let largest = max(items[0].size, 1)
            VStack(alignment: .leading, spacing: 0) {
                Text("Biggest safe items").font(.headline).foregroundStyle(.secondary).padding(.bottom, 8)
                ForEach(items) { item in
                    Divider()
                    SafeItemRow(item: item, fraction: CGFloat(item.size) / CGFloat(largest), model: model)
                }
                Divider()
            }
        }
    }

    private var moreWays: some View {
        let unused = model.apps.unusedApps
        let broken = model.system.items.filter(\.isBroken).count
        let duplicates = model.duplicates.groups
        return VStack(alignment: .leading, spacing: 10) {
            Label("More ways to free space", systemImage: "magnifyingglass").font(.headline).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Button { model.section = .apps } label: {
                    SummaryTile(symbol: "moon.zzz.fill", color: Tide.accent, title: "Unused apps",
                                value: model.apps.apps.isEmpty ? "…" : "\(unused.count)",
                                caption: "not opened in 90 days · \(unused.reduce(0) { $0 + $1.totalSize }.bytes)")
                }
                Button { model.section = .duplicates } label: {
                    SummaryTile(symbol: "doc.on.doc.fill", color: Tide.accent, title: "Duplicates",
                                value: duplicates.isEmpty ? "Find" : duplicates.reduce(0) { $0 + $1.reclaimable }.bytes,
                                caption: duplicates.isEmpty ? "identical files, clone-aware" : "\(duplicates.count) sets of copies")
                }
                Button { model.section = .system } label: {
                    SummaryTile(symbol: "bandage.fill", color: Tide.coral, title: "Broken startup items",
                                value: model.system.isLoaded ? "\(broken)" : "…", caption: "left behind by deleted apps")
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var systemData: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("What is \"System Data\"?", systemImage: "questionmark.bubble.fill")
                    .font(.headline)
                    .foregroundStyle(Tide.accentText)
                Text("macOS lumps caches, developer tools, Docker and Time Machine snapshots into System Data. Ebb breaks the parts it can see into the lists here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                LabeledContent("Local snapshots", value: "\(model.disk.localSnapshots)")
                LabeledContent("Purgeable", value: model.disk.purgeable.bytes)
                Text("macOS clears snapshots and purgeable space by itself when the disk runs low.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var scanStats: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("Last scan", systemImage: "clock.fill").font(.headline).foregroundStyle(Tide.accentText)
                if let result = model.result {
                    LabeledContent("Files read", value: result.fileCount.formatted())
                    LabeledContent("Size", value: result.root.size.bytes)
                    LabeledContent("Took", value: String(format: "%.1f s", result.duration))
                    LabeledContent("When", value: result.finishedAt.formatted(date: .omitted, time: .shortened))
                }
            }
            .monospacedDigit()
        }
    }

    private func skippedNote(_ skipped: [String]) -> some View {
        Card {
            HStack(alignment: .top, spacing: 14) {
                SymbolTile(symbol: "lock.shield.fill", color: .orange, size: 38)
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(skipped.count) protected folders weren't scanned").font(.headline)
                    Text(skipped.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Allow Full Disk Access to include them, then reopen Ebb.").font(.callout)
                    HStack {
                        Button("Open Settings") { Permissions.openFullDiskAccessSettings() }
                            .buttonStyle(TideButtonStyle(compact: true))
                        Button("Reopen Ebb") { model.relaunch() }
                            .buttonStyle(GlassButtonStyle())
                    }
                }
            }
        }
    }
}

// MARK: - Shoreline

/// The startup disk drawn as a shore: deep water is space in use, shallow water is what Ebb can
/// clean safely, wet sand is what's waiting in the Trash, dry sand is free. Cleaning makes the
/// tide go out; emptying the Trash dries the sand.
private struct Shoreline: View {
    let disk: DiskInfo
    let cleanable: Int64
    let inTrash: Int64
    /// True while a cleanup sheet covers the screen: the picture waits, so the tide goes out
    /// where it can be seen once the sheet closes.
    let isHeld: Bool

    private struct Snapshot: Equatable {
        var total: Int64, free: Int64, cleanable: Int64, inTrash: Int64
        var used: Int64 { max(0, total - free - inTrash - cleanable) }
    }

    /// Widths as fractions of the shore. Bands too thin to see at true scale (a few GB on a big
    /// disk) are drawn wider, so the tide visibly moves; the labels carry the exact sizes.
    private struct Bands {
        var used = 0.0, clean = 0.0, trash = 0.0, free = 0.0

        /// `minFree` keeps the sand wide enough for its label.
        init(_ s: Snapshot, minFree: Double) {
            let total = Double(max(s.total, 1))
            let taken = Double(max(0, s.total - s.free))
            let trash = min(Double(s.inTrash), taken) / total
            let clean = min(Double(s.cleanable), taken - trash * total) / total
            func lift(_ x: Double, to minimum: Double) -> Double { x > 0 ? max(x, minimum) : 0 }
            self.clean = lift(clean, to: 0.07)
            self.trash = lift(trash, to: 0.07)
            self.free = max(Double(s.free) / total, minFree)
            self.used = max(0.2, 1 - self.clean - self.trash - self.free)
            let sum = used + self.clean + self.trash + free
            used /= sum; self.clean /= sum; self.trash /= sum; free /= sum
        }
    }

    @ViewState private var shown: Snapshot?
    @ViewState private var width: CGFloat = 800

    private var current: Snapshot {
        Snapshot(total: disk.total, free: disk.free, cleanable: cleanable, inTrash: inTrash)
    }

    var body: some View {
        let state = shown ?? current
        // Room for "Free" and a number like "103,48 GB" beside the wave.
        let bands = Bands(state, minFree: min(0.5, 190 / max(width, 1)))
        VStack(alignment: .leading, spacing: 6) {
            callout(at: bands.used + bands.clean / 2, text: "Safe to clean \(state.cleanable.bytes)", visible: state.cleanable > 0)
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    SandTexture()
                    ShoreShape(amplitude: 4).fill(Tide.wetSand)
                        .frame(width: w * (bands.used + bands.clean + bands.trash) + 4)
                    ShoreShape(amplitude: 7).fill(Tide.shallowWater)
                        .frame(width: w * (bands.used + bands.clean) + 7)
                    ShoreShape(amplitude: 5).fill(Tide.deepWater)
                        .frame(width: w * bands.used + 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Used by your files and apps").font(.callout).foregroundStyle(.white.opacity(0.75))
                        Text(state.used.bytes).font(.system(size: 26, weight: .bold)).foregroundStyle(.white).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .padding(20)
                    .frame(maxHeight: .infinity, alignment: .bottomLeading)
                    .opacity(w * bands.used > 260 ? 1 : 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Free").font(.callout)
                        Text(state.free.bytes).font(.system(size: 26, weight: .bold)).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .foregroundStyle(Tide.sandInk)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
            .frame(height: 156)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { width = geo.size.width }
                    .onChange(of: geo.size.width) { _, new in width = new }
            })
            callout(at: bands.used + bands.clean + bands.trash / 2, text: "In the Trash \(state.inTrash.bytes)", visible: state.inTrash > 0)
            HStack {
                Text("Macintosh HD · \(disk.total.bytes)")
                Spacer()
                if disk.purgeable > 0 {
                    Text("macOS can also reclaim \(disk.purgeable.bytes) of purgeable space on its own")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .onAppear { shown = current }
        .onChange(of: current) { _, new in
            guard !isHeld else { return }
            withAnimation(.easeInOut(duration: 1.2)) { shown = new }
        }
        .onChange(of: isHeld) { _, held in
            guard !held, shown != current else { return }
            // A beat after the sheet slides away, then the water recedes.
            withAnimation(.easeInOut(duration: 1.6).delay(0.35)) { shown = current }
        }
        .accessibilityElement(children: .combine)
    }

    /// A label above or below the shore, pointing at the middle of its band.
    @ViewBuilder private func callout(at fraction: Double, text: String, visible: Bool) -> some View {
        if visible {
            GeometryReader { geo in
                let x = min(max(geo.size.width * fraction, 90), geo.size.width - 90)
                Text(text)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Tide.accentText)
                    .monospacedDigit()
                    .fixedSize()
                    .position(x: x, y: geo.size.height / 2)
            }
            .frame(height: 20)
            .transition(.opacity)
        }
    }
}

/// A band whose trailing edge is a gentle wave, so water meets sand like a real shoreline.
private struct ShoreShape: Shape {
    var amplitude: CGFloat
    var wavelength: CGFloat = 78

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let edge = max(rect.maxX - amplitude, rect.minX)
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: edge, y: rect.minY))
        // Half waves bulging out and in alternately, so the edge rolls instead of scalloping.
        var y = rect.minY
        var outward = true
        while y < rect.maxY {
            let next = min(y + wavelength / 2, rect.maxY)
            path.addQuadCurve(to: CGPoint(x: edge, y: next),
                              control: CGPoint(x: edge + (outward ? amplitude : -amplitude), y: (y + next) / 2))
            outward.toggle()
            y = next
        }
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Dry sand with a faint, fixed grain.
private struct SandTexture: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Tide.sand))
            var seed: UInt64 = 7
            func random() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(seed >> 33) / CGFloat(UInt32.max >> 1)
            }
            var y: CGFloat = 6
            while y < size.height {
                var x: CGFloat = 6
                while x < size.width {
                    let dot = CGRect(x: x + random() * 6, y: y + random() * 6, width: 1.6, height: 1.6)
                    context.fill(Path(ellipseIn: dot), with: .color(Tide.wetSand.opacity(0.55)))
                    x += 14
                }
                y += 14
            }
        }
    }
}

// MARK: - Rows

private struct SafeItemRow: View {
    let item: JunkItem
    let fraction: CGFloat
    let model: AppModel

    var body: some View {
        HStack(spacing: 14) {
            JunkIcon(item: item, artifactKind: model.artifactKind(for: item), size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.semibold)).lineLimit(1)
                Text(item.explanation).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary.opacity(0.6))
                    Capsule().fill(Tide.shallowWater).frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(width: 180, height: 6)
            Text(item.size.bytes).font(.body.weight(.semibold)).monospacedDigit().frame(width: 80, alignment: .trailing)
            Button("Clean") { model.requestClean([item]) }
                .buttonStyle(GlassButtonStyle())
                .disabled(model.isScanning || model.cleaner.isWorking)
        }
        .padding(.vertical, 10)
    }
}

private struct TopFolders: View {
    let model: AppModel

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                Label("Where your space goes", systemImage: "chart.bar.fill").font(.headline).foregroundStyle(Tide.accentText)
                if let root = model.result?.root {
                    let top = Array(root.children.prefix(8))
                    let largest = max(top.first?.size ?? 1, 1)
                    ForEach(Array(top.enumerated()), id: \.offset) { index, node in
                        FolderBar(node: node, fraction: CGFloat(node.size) / CGFloat(largest),
                                  color: Treemap.palette[index % Treemap.palette.count]) {
                            model.mapFocus = node.isDirectory && !node.children.isEmpty ? node : nil
                            model.section = .diskMap
                        }
                    }
                }
            }
        }
    }
}

private struct FolderBar: View {
    let node: ScanNode
    let fraction: CGFloat
    let color: Color
    let action: () -> Void

    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(nsImage: IconCache.icon(forFile: node.path)).resizable().frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(node.name).lineLimit(1)
                        Spacer()
                        Text(node.size.bytes).monospacedDigit().foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary.opacity(0.5))
                            Capsule().fill(color).frame(width: max(6, geo.size.width * fraction))
                        }
                    }
                    .frame(height: 7)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).opacity(hovering ? 1 : 0)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Color.secondary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open in Disk Map")
    }
}
