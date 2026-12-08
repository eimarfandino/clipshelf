import AppKit
import ClipShelfKit
import Foundation

/// Shares the history between Macs through a folder in iCloud Drive. No server, no special Apple account.
///
///   iCloud Drive/ClipShelf/clips/<id>.json   one small file per clip (text, pin, times), or a deletion marker
///   iCloud Drive/ClipShelf/images/<id>.png   the full-size image of an image clip
///
/// Each Mac writes only its own changes and reads everyone's. The rules in `SyncRules` decide what wins,
/// so all Macs end with the same history. History limits stay per Mac: a clip trimmed on one Mac is
/// kept on the others and is not brought back on the Mac that trimmed it.
@MainActor
@Observable
final class SyncEngine {
    /// What one clip file holds. Everything but the id and the time is optional, so older or newer versions can read it.
    struct Record: Codable {
        var uuid: UUID
        var updatedAt: Date
        /// Set on a deletion marker.
        var deletedAt: Date?
        var kind: String?
        var createdAt: Date?
        var text: String?
        var fingerprint: String?
        var sourceApp: String?
        var isPinned: Bool?
    }

    /// Shown in Settings: "Off", "Synced", or what is wrong.
    private(set) var status = "Off"
    private(set) var lastSync: Date?
    /// The self-test points this at a /tmp folder; normally nil.
    @ObservationIgnored var overrideFolder: URL?

    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored private var timer: Timer?
    /// File name -> modification time already handled, so unchanged files are not read again.
    @ObservationIgnored private var seen: [String: Date] = [:]
    /// Clips this Mac removed because of its own limits.
    @ObservationIgnored private var trimmed: Set<UUID> = []

    private let fm = FileManager.default

    init(model: AppModel, overrideFolder: URL?, stateURL: URL) {
        self.model = model
        self.overrideFolder = overrideFolder
        self.stateURL = stateURL
        if let data = try? Data(contentsOf: stateURL),
           let ids = try? JSONDecoder().decode([UUID].self, from: data) {
            trimmed = Set(ids)
        }
    }

    // MARK: Folder

    static var iCloudRoot: URL {
        URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
    }

    /// The shared folder, or nil while sync is off. Tests and snapshots never use the real iCloud.
    var folder: URL? {
        if let overrideFolder { return overrideFolder }
        guard UserDefaults.standard.bool(forKey: Prefs.sync), !Store.isOverridden else { return nil }
        return Self.iCloudRoot.appending(path: "ClipShelf", directoryHint: .isDirectory)
    }

    private var clipsDir: URL? { folder?.appending(path: "clips", directoryHint: .isDirectory) }
    private var imagesDir: URL? { folder?.appending(path: "images", directoryHint: .isDirectory) }

    /// Creates the folders. False, with a status, when iCloud Drive is not there.
    @discardableResult
    private func prepareFolders() -> Bool {
        guard let clipsDir, let imagesDir else { return false }
        if overrideFolder == nil, !fm.fileExists(atPath: Self.iCloudRoot.path) {
            status = "iCloud Drive is not available. Turn it on in System Settings > Apple Account > iCloud."
            return false
        }
        do {
            try fm.createDirectory(at: clipsDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
            return true
        } catch {
            status = "Could not open the iCloud Drive folder: \(error.localizedDescription)"
            return false
        }
    }

    // MARK: Running

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    /// Called when the Settings switch changes.
    func settingChanged() {
        if folder == nil {
            status = "Off"
        } else {
            syncNow()
        }
    }

    /// Writes clips the folder does not have yet, then reads what other Macs wrote.
    func syncNow() {
        guard folder != nil, prepareFolders() else { return }
        for item in model.allItems() where !exists(clipFile(item.uuid)) { push(item) }
        pull()
        pruneMarkers()
    }

    private func tick() {
        guard folder != nil else {
            if status != "Off" { status = "Off" }
            return
        }
        pull()
    }

    // MARK: Writing

    private func clipFile(_ id: UUID) -> URL? { clipsDir?.appending(path: "\(id.uuidString).json") }
    private func imageFile(_ id: UUID) -> URL? { imagesDir?.appending(path: "\(id.uuidString).png") }

    /// Shares a new or changed clip.
    func push(_ item: ClipItem) {
        guard folder != nil, prepareFolders(), let file = clipFile(item.uuid) else { return }
        do {
            if item.kind == .image, let dest = imageFile(item.uuid), !exists(dest),
               let name = item.imageFileName, let data = model.images.data(named: name) {
                try write(data, to: dest)
            }
            let record = Record(uuid: item.uuid, updatedAt: item.updatedAt, kind: item.kindRaw, createdAt: item.createdAt,
                                text: item.text, fingerprint: item.fingerprint, sourceApp: item.sourceApp, isPinned: item.isPinned)
            try write(encode(record), to: file)
            note(file)
        } catch {
            status = "Could not write to iCloud Drive: \(error.localizedDescription)"
        }
    }

    /// Shares a deletion: a small marker replaces the clip, and the image file goes.
    func pushDeletion(of item: ClipItem) {
        pushMarker(uuid: item.uuid, kind: item.kindRaw, fingerprint: item.fingerprint)
    }

    private func pushMarker(uuid: UUID, kind: String?, fingerprint: String?) {
        guard folder != nil, prepareFolders(), let file = clipFile(uuid) else { return }
        if let image = imageFile(uuid) { try? fm.removeItem(at: image) }
        let record = Record(uuid: uuid, updatedAt: .now, deletedAt: .now, kind: kind, fingerprint: fingerprint)
        do {
            try write(encode(record), to: file)
            note(file)
        } catch {
            status = "Could not write to iCloud Drive: \(error.localizedDescription)"
        }
    }

    /// Remembers that this Mac trimmed a clip on purpose, so a later read does not bring it back.
    func markTrimmed(_ id: UUID) {
        guard folder != nil else { return }
        trimmed.insert(id)
        let ids = Array(trimmed.suffix(10_000))
        if let data = try? JSONEncoder().encode(ids) { try? data.write(to: stateURL, options: .atomic) }
    }

    // MARK: Reading

    /// Reads every clip file that changed and applies it.
    func pull() {
        guard folder != nil, prepareFolders(), let clipsDir else { return }
        let urls = (try? fm.contentsOfDirectory(at: clipsDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var waiting = 0
        for url in urls {
            let name = url.lastPathComponent
            // iCloud shows a file that is not downloaded yet as ".name.icloud". Ask for it and look again next time.
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let real = clipsDir.appending(path: String(name.dropFirst().dropLast(".icloud".count)))
                try? fm.startDownloadingUbiquitousItem(at: real)
                waiting += 1
                continue
            }
            guard name.hasSuffix(".json") else { continue }
            let mod = modified(url)
            if seen[name] == mod { continue }
            guard ready(url), let data = read(url), let record = try? decode(data) else { waiting += 1; continue }
            if apply(record) { seen[name] = mod } else { waiting += 1 }
        }
        model.trim()
        lastSync = .now
        status = waiting > 0 ? "Waiting for iCloud to download \(waiting) item\(waiting == 1 ? "" : "s")…" : "Synced"
    }

    /// Applies one clip file. False means "not possible yet, try again" (an image is still downloading).
    private func apply(_ record: Record) -> Bool {
        let local = model.item(uuid: record.uuid)

        if let deletedAt = record.deletedAt {
            if let local {
                if SyncRules.deletionApplies(deletedAt: deletedAt, localUpdated: local.updatedAt) {
                    model.remove(local)
                } else {
                    push(local)   // changed after it was deleted elsewhere: it comes back
                }
            }
            return true
        }
        guard !trimmed.contains(record.uuid) else { return true }

        if let local {
            if SyncRules.remoteWins(remoteUpdated: record.updatedAt, localUpdated: local.updatedAt) {
                local.createdAt = record.createdAt ?? local.createdAt
                local.isPinned = record.isPinned ?? local.isPinned
                local.sourceApp = record.sourceApp ?? local.sourceApp
                local.updatedAt = record.updatedAt
                model.save()
            } else if SyncRules.localWins(remoteUpdated: record.updatedAt, localUpdated: local.updatedAt) {
                push(local)
            }
            return true
        }

        guard let kind = record.kind.flatMap(ClipKind.init(rawValue:)), let fingerprint = record.fingerprint else { return true }

        // The same content was copied on two Macs, so each made its own clip. Both Macs keep the one with the smaller id.
        if let twin = model.item(fingerprint: fingerprint) {
            let oldID = twin.uuid
            if SyncRules.adoptRemoteIdentity(remote: record.uuid, local: oldID) {
                twin.uuid = record.uuid
                twin.createdAt = max(twin.createdAt, record.createdAt ?? .distantPast)
                twin.isPinned = twin.isPinned || (record.isPinned ?? false)
                twin.updatedAt = .now
                model.save()
                pushMarker(uuid: oldID, kind: kind.rawValue, fingerprint: fingerprint)
                push(twin)
            }
            return true
        }

        let item = ClipItem(kind: kind, fingerprint: fingerprint)
        item.uuid = record.uuid
        item.createdAt = record.createdAt ?? .now
        item.updatedAt = record.updatedAt
        item.isPinned = record.isPinned ?? false
        item.sourceApp = record.sourceApp
        switch kind {
        case .text:
            item.text = record.text
        case .image:
            guard let source = imageFile(record.uuid) else { return true }
            guard ready(source), let data = read(source), let size = ImageStore.pixelSize(of: data) else { return false }
            let name = "\(record.uuid.uuidString).png"
            guard model.images.save(data, as: name) else { return false }
            item.imageFileName = name
            item.imageBytes = data.count
            item.pixelWidth = size.width
            item.pixelHeight = size.height
            item.thumbnail = ImageStore.thumbnail(of: data)
        }
        model.insertImported(item)
        return true
    }

    /// Deletion markers older than 60 days are no longer needed.
    private func pruneMarkers() {
        guard let clipsDir else { return }
        let limit = Date.now.addingTimeInterval(-SyncRules.tombstoneLifetime)
        for url in (try? fm.contentsOfDirectory(at: clipsDir, includingPropertiesForKeys: nil)) ?? [] where url.pathExtension == "json" {
            if let data = read(url), let record = try? decode(data), let deletedAt = record.deletedAt, deletedAt < limit {
                try? fm.removeItem(at: url)
            }
        }
    }

    // MARK: Files

    private func encode(_ record: Record) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(record)
    }

    private func decode(_ data: Data) throws -> Record {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try decoder.decode(Record.self, from: data)
    }

    private func exists(_ url: URL?) -> Bool {
        url.map { fm.fileExists(atPath: $0.path) } ?? false
    }

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// Remember our own write, so the next read does not treat it as news.
    private func note(_ url: URL) {
        seen[url.lastPathComponent] = modified(url)
    }

    /// False while an iCloud file is not on this Mac yet (starts the download).
    private func ready(_ url: URL) -> Bool {
        let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
        if status == nil || status == .current { return true }
        try? fm.startDownloadingUbiquitousItem(at: url)
        return false
    }

    /// iCloud asks apps to read and write through a file coordinator.
    private func read(_ url: URL) -> Data? {
        var result: Data?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = try? Data(contentsOf: readURL)
        }
        return coordinationError == nil ? result : nil
    }

    private func write(_ data: Data, to url: URL) throws {
        var writeError: Error?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { writeURL in
            do { try data.write(to: writeURL, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }
}
