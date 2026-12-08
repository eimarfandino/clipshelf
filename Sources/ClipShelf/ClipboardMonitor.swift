import AppKit
import ClipShelfKit

/// Watches the clipboard and records what gets copied.
/// macOS has no "clipboard changed" notification, so this checks the
/// pasteboard's change counter twice a second. The counter is a number,
/// so checking it costs almost nothing.
@MainActor
final class ClipboardMonitor {
    private unowned let model: AppModel
    private var timer: Timer?
    private var lastChangeCount: Int
    /// The app being used while the copy happens, as (name, bundle id). Replaced in the self-test.
    var frontmostApp: () -> (name: String?, bundleID: String?) = {
        let app = NSWorkspace.shared.frontmostApplication
        return (app?.localizedName, app?.bundleIdentifier)
    }
    /// Apps whose copies are never recorded (Settings > Ignored Apps).
    var ignoredBundleIDs: () -> Set<String> = {
        Set(UserDefaults.standard.stringArray(forKey: Prefs.ignoredApps) ?? [])
    }

    init(model: AppModel) {
        self.model = model
        // Start from "now": what is on the clipboard at launch is not a new copy.
        self.lastChangeCount = model.pasteboard.changeCount
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        // Common modes: keep running while a menu or the popover tracks the mouse.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Call after ClipShelf itself writes to the clipboard, so the write is not recorded again.
    func ignoreCurrentContents() {
        lastChangeCount = model.pasteboard.changeCount
    }

    /// Records the clipboard if it changed since the last check.
    func poll() {
        let pasteboard = model.pasteboard
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        guard !model.isPaused else { return }

        // Passwords and other secret copies are marked by the app that made them. Never keep those.
        let types = (pasteboard.types ?? []).map(\.rawValue)
        guard !PasteboardPrivacy.shouldSkip(types: types) else { return }

        let front = frontmostApp()
        if let id = front.bundleID, ignoredBundleIDs().contains(id) { return }
        let source = front.name
        // Text wins when a copy holds both text and an image (a spreadsheet range, a Finder file):
        // the text is what people expect to paste. A copy with only an image is kept as an image.
        if let text = pasteboard.string(forType: .string), model.addText(text, source: source) != nil {
            return
        }
        if let png = ImageStore.png(from: pasteboard), png.count <= Self.maxImageBytes {
            model.addImage(png: png, source: source)
        }
    }

    /// One image larger than this is not kept (a 50 MB PNG would fill the history by itself).
    static let maxImageBytes = 50_000_000
}
