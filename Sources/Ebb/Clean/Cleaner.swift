import AppKit

/// Performs cleanups and remembers what went to the Trash so it can be put back.
@Observable @MainActor
final class Cleaner {
    struct TrashedItem: Identifiable {
        let id = UUID()
        let original: URL
        let trashed: URL
        let size: Int64
    }

    struct CommandRun: Identifiable {
        let id = UUID()
        let command: String
        let output: String
        let succeeded: Bool
    }

    struct Report {
        var movedToTrash: Int64 = 0
        /// Estimated space released by tools' own commands (docker rmi, conda clean…).
        var freedByCommands: Int64 = 0
        var commands: [CommandRun] = []
        var failures: [String] = []
        var emptiedTrash = false
    }

    /// Live state of the running cleanup, shown while it works so it never looks frozen.
    struct Progress {
        var total = 0
        var completed = 0
        var bytesTotal: Int64 = 0
        var bytesDone: Int64 = 0
        var current = ""
        var detail = ""

        var fraction: Double { bytesTotal > 0 ? Double(bytesDone) / Double(bytesTotal) : Double(completed) / Double(max(total, 1)) }
    }

    private(set) var history: [TrashedItem] = []
    private(set) var isCleaning = false
    /// Finder can take minutes on a big Trash; the UI shows this instead of looking frozen.
    private(set) var isEmptyingTrash = false
    var isWorking: Bool { isCleaning || isEmptyingTrash }
    private(set) var progress = Progress()

    /// Bytes sitting in the Trash because of Ebb; they only become free space once the Trash is emptied.
    var trashedBytes: Int64 { history.reduce(0) { $0 + $1.size } }

    func clean(_ items: [JunkItem]) async -> Report {
        isCleaning = true
        defer { isCleaning = false }
        var report = Report()
        progress = Progress(total: items.count, bytesTotal: items.reduce(0) { $0 + $1.size })
        for item in items {
            progress.current = item.title
            switch item.action {
            case .trash(let targets):
                progress.detail = "Moving to the Trash…"
                for target in targets {
                    do {
                        try await moveToTrash(URL(fileURLWithPath: target.path), size: target.size)
                        report.movedToTrash += target.size
                    } catch {
                        report.failures.append("\((target.path as NSString).abbreviatingWithTildeInPath): \(error.localizedDescription)")
                    }
                }
            case .command(let command):
                progress.detail = "Running \(command)"
                let (status, output) = await Self.run(command)
                report.commands.append(CommandRun(command: command, output: output, succeeded: status == 0))
                if status == 0 {
                    report.freedByCommands += item.size
                } else {
                    report.failures.append("`\(command)` exited with status \(status)")
                }
            case .emptyTrash:
                progress.detail = "Emptying the Trash…"
                if let error = await emptyTrash() { report.failures.append(error) } else { report.emptiedTrash = true }
            case .launchAgent(let target):
                progress.detail = "Stopping and removing the login item…"
                _ = await Self.run("launchctl bootout gui/$(id -u) '\(target.path)' 2>/dev/null; true")
                do {
                    try await moveToTrash(URL(fileURLWithPath: target.path), size: target.size)
                    report.movedToTrash += target.size
                } catch {
                    report.failures.append("\((target.path as NSString).lastPathComponent): \(error.localizedDescription)")
                }
            }
            progress.completed += 1
            progress.bytesDone += item.size
        }
        // Keep the last item on screen; the sheet lingers a moment before showing the result.
        progress.detail = "Finishing up…"
        return report
    }

    func moveToTrash(_ url: URL, size: Int64) async throws {
        let trashed = try await Task.detached {
            var result: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
            return result as URL?
        }.value
        if let trashed {
            history.append(TrashedItem(original: url, trashed: trashed, size: size))
        }
    }

    /// Moves an item back from the Trash to where it was.
    func restore(_ item: TrashedItem) throws {
        try FileManager.default.createDirectory(at: item.original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: item.trashed, to: item.original)
        history.removeAll { $0.id == item.id }
    }

    /// Puts back everything Ebb trashed this session; returns the names it couldn't restore.
    func restoreAll() -> [String] {
        var failures: [String] = []
        for item in history.reversed() {
            do { try restore(item) } catch { failures.append(item.original.lastPathComponent) }
        }
        return failures
    }

    /// Asks Finder to empty the Trash (out of process, so the UI stays responsive). Returns an error message on failure.
    func emptyTrash() async -> String? {
        guard !isEmptyingTrash else { return "The Trash is already being emptied." }
        isEmptyingTrash = true
        defer { isEmptyingTrash = false }
        // Apple events give up after 2 minutes by default, while Finder keeps deleting. A big Trash
        // then reported an error even though it ended up empty, so wait as long as Finder needs.
        let (status, output) = await Self.exec("/usr/bin/osascript", [
            "-e", "with timeout of 86400 seconds",
            "-e", "tell application \"Finder\" to empty trash",
            "-e", "end timeout",
        ])
        let succeeded = status == 0 || Self.trashLooksEmpty(history)
        // Whatever Finder managed to delete is no longer in the Trash, even if it stopped part way.
        history.removeAll { !Self.stillExists($0.trashed.path) }
        if succeeded {
            history.removeAll()
            return nil
        }
        let message = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.contains("-1743") {
            return "Ebb isn't allowed to control Finder. Allow it in System Settings › Privacy & Security › Automation, then try again."
        }
        if message.contains("-128") { return "Emptying the Trash was cancelled." }
        return "Couldn't empty the Trash: \(message)"
    }

    /// Checks the result directly when Finder reports a failure, since the deletion may still have happened.
    nonisolated private static func trashLooksEmpty(_ items: [TrashedItem]) -> Bool {
        let trash = NSHomeDirectory() + "/.Trash"
        // Listing ~/.Trash needs Full Disk Access; without it, Ebb's own items are the evidence.
        if let names = try? FileManager.default.contentsOfDirectory(atPath: trash) {
            return names.allSatisfy { $0 == ".DS_Store" || $0 == ".localized" }
        }
        return !items.isEmpty && items.allSatisfy { !stillExists($0.trashed.path) }
    }

    /// False only when the path is really gone, not when macOS just won't let Ebb look.
    nonisolated private static func stillExists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 || errno != ENOENT
    }

    /// Runs a command through the user's login shell so Homebrew, conda and Docker are on PATH.
    nonisolated static func run(_ command: String) async -> (Int32, String) {
        await exec("/bin/zsh", ["-lc", command])
    }

    /// Runs a program directly and returns its exit status and combined output.
    nonisolated static func exec(_ executable: String, _ arguments: [String]) async -> (Int32, String) {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
            } catch {
                return (Int32(-1), error.localizedDescription)
            }
            // Drain while it runs: a full pipe would otherwise block the command forever.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}

/// One trip through the cleanup sheet.
struct CleanFlow: Identifiable {
    enum Phase {
        case confirm
        case running
        case done(Cleaner.Report)
    }

    let id = UUID()
    let items: [JunkItem]
    var phase: Phase = .confirm
}
