import AppKit
import SwiftData
import SwiftUI

// ClipShelf: a menu bar clipboard history for text and images.
//   ClipShelf                      the app (no Dock icon: look in the menu bar)
//   APP_STORE=<file> ClipShelf     use another database, images folder, and clipboard (tests, experiments)
//   APP_SNAPSHOT=<dir> ClipShelf   save a PNG of the History window and every Settings tab in light and dark mode, then quit
//   APP_SEED=1 ClipShelf           fill an empty /tmp store with sample items (tools/snap.sh)
//   ClipShelf --selftest           run the self-test on a /tmp store and quit with 0 or 1 (tools/selftest.sh)
//   APP_ACCENT=<id> ClipShelf      run with another accent from Theme.all (UI/Theme.swift)
//   APP_GRID=1 ClipShelf           draw the 8 pt grid and the layout probes over the window

@main
struct ClipShelfApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel(container: Store.makeContainer())

    var body: some Scene {
        // A plain menu, like CopyClip: one line per clip, click to copy it again.
        MenuBarExtra {
            ClipMenu()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.menu)
        .modelContainer(model.container)

        Window("ClipShelf History", id: "history") {
            HistoryView()
                .environment(model)
                .themed()
                .overlay { if GridOverlay.enabled { GridOverlay() } }
        }
        .modelContainer(model.container)
        .defaultLaunchBehavior(.suppressed)
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
                .environment(model)
                .themed()
        }
        .modelContainer(model.container)
        .windowResizability(.contentSize)
    }
}

/// The menu bar icon. It is on screen from launch, so it also starts the
/// seed data, self-test, and snapshot modes (the menu is not built until it is opened).
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage(Prefs.screenshotHotkey) private var screenshotHotkey = true

    var body: some View {
        Image(systemName: model.isPaused ? "paperclip.badge.ellipsis" : "paperclip")
            .onChange(of: screenshotHotkey) { ScreenshotHotkey.shared.setEnabled(screenshotHotkey) }
            .task {
                SeedData.insertIfRequested(into: model)
                SelfTest.runIfRequested(model: model)
                Snapshot.runIfRequested(model: model, openWindow: openWindow, openSettings: openSettings)
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // A menu bar app: no Dock icon, and it keeps running with no window open.
        NSApp.setActivationPolicy(.accessory)
        // Command-Shift-2 must work from launch, before the menu is ever opened.
        // Tests and snapshots must not grab the shortcut from the real app.
        if !Store.isOverridden {
            ScreenshotHotkey.shared.setEnabled(UserDefaults.standard.object(forKey: Prefs.screenshotHotkey) as? Bool ?? true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The self-test's result becomes the exit code, after a normal quit.
    func applicationWillTerminate(_ notification: Notification) {
        if SelfTest.requested { exit(SelfTest.exitCode) }
    }
}

/// Where the data lives: ~/Library/Application Support/ClipShelf/ClipShelf.store, with images in Images/ beside it.
enum Store {
    /// True when APP_STORE points somewhere else (tests, snapshots, seed data).
    static var isOverridden: Bool {
        !(ProcessInfo.processInfo.environment["APP_STORE"] ?? "").isEmpty
    }

    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        let dir = URL.applicationSupportDirectory.appending(path: "ClipShelf", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "ClipShelf.store")
    }

    /// Full-size image files. A test store gets its own folder next to the store file.
    static var imagesDirectory: URL {
        if isOverridden {
            return URL(fileURLWithPath: url.path + "-images", isDirectory: true)
        }
        return url.deletingLastPathComponent().appending(path: "Images", directoryHint: .isDirectory)
    }

    /// Where sync remembers which clips this Mac trimmed on purpose.
    static var syncStateURL: URL { URL(fileURLWithPath: url.path + "-sync-state.json") }

    static func makeContainer() -> ModelContainer {
        do {
            return try ModelContainer(for: ClipItem.self, configurations: ModelConfiguration(url: url))
        } catch {
            fatalError("Could not open the database at \(url.path): \(error)")
        }
    }
}
