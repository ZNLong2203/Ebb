import SwiftUI

@main
struct EbbApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ViewState private var model = AppModel()

    var body: some Scene {
        Window("Ebb", id: "main") {
            ContentView(model: model)
                .onAppear {
                    appDelegate.updater = model.updater
                    model.updater.start()
                    #if DEBUG
                    model.installDebugHook()
                    #endif
                }
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    model.updater.checkForUpdates(userInitiated: true)
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Scan Home Folder") { model.scan(root: NSHomeDirectory()) }
                    .keyboardShortcut("r")
                    .disabled(model.isScanning)
                Button("Scan Folder…") { model.chooseFolder() }
                    .keyboardShortcut("o")
                    .disabled(model.isScanning)
            }
        }

        Settings {
            SettingsView(updater: model.updater)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var updater: UpdateChecker?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            updater?.applyStagedUpdateOnQuit()
        }
    }
}
