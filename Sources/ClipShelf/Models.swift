import AppKit
import Foundation
import SwiftData
import ClipShelfKit

enum ClipKind: String {
    case text, image
}

/// One thing that was copied: a piece of text, or an image.
/// Every property has a default value, so the model could sync through CloudKit later.
@Model
final class ClipItem {
    var uuid: UUID = UUID()
    var kindRaw: String = ClipKind.text.rawValue
    var createdAt: Date = Date.now
    /// The copied text (text items).
    var text: String?
    /// File name of the full-size PNG inside the images folder (image items).
    var imageFileName: String?
    /// A small PNG for list rows (image items).
    var thumbnail: Data?
    var pixelWidth: Int = 0
    var pixelHeight: Int = 0
    /// Size of the PNG file on disk.
    var imageBytes: Int = 0
    /// Content fingerprint: copying the same thing again keeps one item.
    var fingerprint: String = ""
    var sourceApp: String?
    var isPinned: Bool = false
    /// When this clip last changed (copied again, pinned). With sync on, the newest change wins.
    var updatedAt: Date = Date.now

    var kind: ClipKind { ClipKind(rawValue: kindRaw) ?? .text }

    init(kind: ClipKind, fingerprint: String) {
        self.kindRaw = kind.rawValue
        self.fingerprint = fingerprint
    }
}

/// The filter tabs at the top of the history. Snapshot mode walks through every case.
enum ClipFilter: String, CaseIterable, Identifiable {
    case all, text, images, pinned

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .text: "Text"
        case .images: "Images"
        case .pinned: "Pinned"
        }
    }

    func matches(_ item: ClipItem) -> Bool {
        switch self {
        case .all: true
        case .text: item.kind == .text
        case .images: item.kind == .image
        case .pinned: item.isPinned
        }
    }
}

/// App-wide state that menus, window, and Settings share.
@Observable
final class AppModel {
    let container: ModelContainer
    let images: ImageStore
    /// The system clipboard. Tests and snapshots use a private one, so they never touch yours.
    let pasteboard: NSPasteboard
    @ObservationIgnored private(set) var monitor: ClipboardMonitor!
    @ObservationIgnored private(set) var sync: SyncEngine!

    var filter: ClipFilter = .all
    var search = ""
    /// Settings reopens on the last tab. Test and snapshot runs leave it alone.
    var settingsTab: SettingsTab = SettingsTab(rawValue: UserDefaults.standard.string(forKey: "settings.tab") ?? "") ?? .general {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(settingsTab.rawValue, forKey: "settings.tab") } }
    }
    /// While paused, copies are not recorded.
    var isPaused = false {
        didSet { if !Store.isOverridden { UserDefaults.standard.set(isPaused, forKey: "paused") } }
    }

    var maxItems: Int { UserDefaults.standard.integer(forKey: Prefs.maxItems) }
    var maxImageBytes: Int { UserDefaults.standard.integer(forKey: Prefs.maxImageMB) * 1_000_000 }

    /// `imagesDirectory`, `pasteboard`, `syncFolder` and `syncStateURL` are only set by the self-test,
    /// which runs a second "Mac" next to the first.
    init(container: ModelContainer, imagesDirectory: URL = Store.imagesDirectory, pasteboard: NSPasteboard? = nil,
         syncFolder: URL? = nil, syncStateURL: URL = Store.syncStateURL) {
        UserDefaults.standard.register(defaults: [Prefs.maxItems: 200, Prefs.maxImageMB: 500, Prefs.menuItems: 20, Prefs.menuChars: 40,
                                                       Prefs.screenshotHotkey: true])
        self.container = container
        self.images = ImageStore(directory: imagesDirectory)
        self.pasteboard = pasteboard ?? (Store.isOverridden ? NSPasteboard(name: .init("com.efandino.clipshelf.test")) : .general)
        if !Store.isOverridden { isPaused = UserDefaults.standard.bool(forKey: "paused") }
        monitor = ClipboardMonitor(model: self)
        monitor.start()
        sync = SyncEngine(model: self, overrideFolder: syncFolder, stateURL: syncStateURL)
        sync.start()
    }

    private var context: ModelContext { container.mainContext }

    func allItems() -> [ClipItem] {
        (try? context.fetch(FetchDescriptor<ClipItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
    }

    func item(uuid: UUID) -> ClipItem? {
        var query = FetchDescriptor<ClipItem>(predicate: #Predicate { $0.uuid == uuid })
        query.fetchLimit = 1
        return (try? context.fetch(query))?.first
    }

    func item(fingerprint: String) -> ClipItem? {
        var query = FetchDescriptor<ClipItem>(predicate: #Predicate { $0.fingerprint == fingerprint })
        query.fetchLimit = 1
        return (try? context.fetch(query))?.first
    }

    func save() { try? context.save() }

    /// Adds a clip that came from another Mac (no sharing back, no trimming here).
    func insertImported(_ item: ClipItem) {
        context.insert(item)
        save()
    }

    /// Marks a clip as changed now and shares the change.
    func touch(_ item: ClipItem) {
        item.updatedAt = .now
        save()
        sync.push(item)
    }

    // MARK: Recording

    /// Records copied text. Copying the same text again moves its item to the top.
    @discardableResult
    func addText(_ text: String, source: String?) -> ClipItem? {
        guard ClipText.isWorthKeeping(text) else { return nil }
        let fingerprint = ClipText.fingerprint(text: text)
        if let old = item(fingerprint: fingerprint) {
            old.createdAt = .now
            touch(old)
            return old
        }
        let item = ClipItem(kind: .text, fingerprint: fingerprint)
        item.text = text
        item.sourceApp = source
        context.insert(item)
        finishInsert(item)
        return item
    }

    /// Records a copied image (PNG data). The file goes to the images folder.
    @discardableResult
    func addImage(png: Data, source: String?) -> ClipItem? {
        let fingerprint = ClipText.fingerprint(png)
        if let old = item(fingerprint: fingerprint) {
            old.createdAt = .now
            touch(old)
            return old
        }
        guard let size = ImageStore.pixelSize(of: png) else { return nil }
        let item = ClipItem(kind: .image, fingerprint: fingerprint)
        let fileName = "\(item.uuid.uuidString).png"
        guard images.save(png, as: fileName) else { return nil }
        item.imageFileName = fileName
        item.imageBytes = png.count
        item.pixelWidth = size.width
        item.pixelHeight = size.height
        item.thumbnail = ImageStore.thumbnail(of: png)
        item.sourceApp = source
        context.insert(item)
        finishInsert(item)
        return item
    }

    private func finishInsert(_ item: ClipItem) {
        save()
        sync.push(item)
        trim()
    }

    // MARK: Using and removing

    /// Puts an item back on the clipboard and moves it to the top of the history.
    func copyBack(_ item: ClipItem) {
        pasteboard.clearContents()
        switch item.kind {
        case .text:
            pasteboard.setString(item.text ?? "", forType: .string)
        case .image:
            guard let name = item.imageFileName, let png = images.data(named: name) else { return }
            // The original PNG bytes, so the image comes back unchanged. TIFF is for apps that only read TIFF.
            pasteboard.setData(png, forType: .png)
            if let tiff = NSImage(data: png)?.tiffRepresentation { pasteboard.setData(tiff, forType: .tiff) }
        }
        monitor.ignoreCurrentContents()
        item.createdAt = .now
        touch(item)
    }

    /// Deletes a clip here and on every Mac that shares the history.
    func delete(_ item: ClipItem) {
        sync.pushDeletion(of: item)
        remove(item)
    }

    /// Removes a clip from this Mac only (history limits, or a deletion that came from another Mac).
    func remove(_ item: ClipItem) {
        if let name = item.imageFileName { images.remove(named: name) }
        context.delete(item)
        save()
    }

    func togglePin(_ item: ClipItem) {
        item.isPinned.toggle()
        touch(item)
    }

    /// Removes everything except pinned items.
    func clearHistory() {
        for item in allItems() where !item.isPinned { delete(item) }
    }

    /// Applies the history limits from Settings. Limits are per Mac: a clip that is
    /// trimmed here stays on your other Macs, and is not brought back here.
    func trim(maxItems: Int? = nil, maxImageBytes: Int? = nil) {
        let items = allItems()
        let maxItems = maxItems ?? self.maxItems
        let maxImageBytes = maxImageBytes ?? self.maxImageBytes
        let entries = items.map { TrimEntry(id: $0.uuid, createdAt: $0.createdAt, isPinned: $0.isPinned, imageBytes: $0.imageBytes) }
        let doomed = Set(HistoryTrim.idsToDelete(entries, maxItems: maxItems, maxImageBytes: maxImageBytes))
        for item in items where doomed.contains(item.uuid) {
            sync.markTrimmed(item.uuid)
            remove(item)
        }
    }
}

/// UserDefaults keys for the settings.
enum Prefs {
    static let maxItems = "maxItems"
    static let maxImageMB = "maxImageMB"
    /// How many clips the menu bar menu lists.
    static let menuItems = "menuItems"
    /// How many characters of a text clip the menu shows.
    static let menuChars = "menuChars"
    /// Bundle ids of apps whose copies are never recorded.
    static let ignoredApps = "ignoredApps"
    /// Share the history through iCloud Drive.
    static let sync = "syncICloud"
    /// Command-Shift-2 takes a screenshot of an area to the clipboard.
    static let screenshotHotkey = "screenshotHotkey"
}
