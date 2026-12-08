import AppKit
import ClipShelfKit
import SwiftData
import SwiftUI

/// The menu bar menu. Like CopyClip: a plain menu with one line per clip,
/// Command-0 to Command-9 for the first ten, then Delete All History,
/// Preferences, and Quit. Images show a small thumbnail beside their size.
struct ClipMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Query(sort: \ClipItem.createdAt, order: .reverse) private var items: [ClipItem]
    @AppStorage(Prefs.menuItems) private var menuItems = 20
    @AppStorage(Prefs.menuChars) private var menuChars = 40

    /// Pinned clips first, then the newest, up to the number set in Settings.
    private var shown: [ClipItem] {
        Array((items.filter(\.isPinned) + items.filter { !$0.isPinned }).prefix(menuItems))
    }

    var body: some View {
        Text(items.isEmpty ? "Nothing copied yet" : "Select the clip you want to add to your clipboard")
        Divider()

        ForEach(Array(shown.enumerated()), id: \.element.uuid) { index, item in
            Button { model.copyBack(item) } label: { row(item) }
                .keyboardShortcut(shortcut(for: index))
        }
        if !items.isEmpty { Divider() }

        Button("Show History Window…", systemImage: "macwindow") {
            NSApp.activate()
            openWindow(id: "history")
        }
        Button("Screenshot Area to Clipboard", systemImage: "camera.viewfinder") {
            ScreenshotHotkey.shared.captureArea()
        }
        .keyboardShortcut("2", modifiers: [.command, .shift])
        Toggle(isOn: Bindable(model).isPaused) { Text("Pause Recording") }
        Button(items.contains(where: \.isPinned) ? "Delete History (Keep Pinned)" : "Delete All History") {
            if Confirm.delete("Delete all history?", detail: "Pinned clips stay. This cannot be undone.") { model.clearHistory() }
        }
        .disabled(items.isEmpty)
        Divider()

        Button("Preferences…") {
            NSApp.activate()
            openSettings()
        }
        .keyboardShortcut(",")
        Divider()

        Button("Quit") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Command-0 for the first clip, Command-1 for the second, up to Command-9.
    private func shortcut(for index: Int) -> KeyboardShortcut? {
        guard index < 10, let digit = String(index).first else { return nil }
        return KeyboardShortcut(KeyEquivalent(digit), modifiers: .command)
    }

    @ViewBuilder
    private func row(_ item: ClipItem) -> some View {
        switch item.kind {
        case .text:
            if item.isPinned {
                Label(ClipText.preview(item.text ?? "", maxLength: menuChars), systemImage: "pin.fill")
            } else {
                Text(ClipText.preview(item.text ?? "", maxLength: menuChars))
            }
        case .image:
            if let image = MenuImage.thumbnail(for: item) {
                Label { Text("Image \(item.pixelWidth) × \(item.pixelHeight)") } icon: { Image(nsImage: image) }
            } else {
                Label("Image \(item.pixelWidth) × \(item.pixelHeight)", systemImage: "photo")
            }
        }
    }
}

/// Thumbnails sized for menu rows. A menu draws an image at the size of its NSImage.
@MainActor
enum MenuImage {
    /// Longest side of a menu thumbnail, in points.
    static let side: CGFloat = 32
    private static let cache = NSCache<NSUUID, NSImage>()

    static func thumbnail(for item: ClipItem) -> NSImage? {
        let key = item.uuid as NSUUID
        if let hit = cache.object(forKey: key) { return hit }
        guard let data = item.thumbnail, let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = side / max(image.size.width, image.size.height)
        let sized = NSImage(size: NSSize(width: image.size.width * scale, height: image.size.height * scale), flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
        cache.setObject(sized, forKey: key)
        return sized
    }
}
