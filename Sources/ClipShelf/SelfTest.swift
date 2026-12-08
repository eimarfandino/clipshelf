import AppKit
import SwiftData
import ClipShelfKit

/// Self-test for agents: runs the app's real functions on a test store and a
/// private clipboard (never yours), prints PASS or FAIL per check, and quits with exit code 0 or 1.
///   APP_STORE=/tmp/ClipShelf-self.store ~/Applications/ClipShelf.app/Contents/MacOS/ClipShelf --selftest
/// (tools/selftest.sh does this.) Add a check for every story with logic.
@MainActor
enum SelfTest {
    static var requested: Bool { CommandLine.arguments.contains("--selftest") }
    /// Read by AppDelegate.applicationWillTerminate.
    static var exitCode: Int32 = 0
    private static var failures = 0
    private static var count = 0

    static func runIfRequested(model: AppModel) {
        guard requested else { return }
        // Print each line at once, so a crash keeps the lines before it.
        setvbuf(stdout, nil, _IOLBF, 0)
        guard Store.isOverridden else {
            print("SELFTEST refused: set APP_STORE to a file in /tmp")
            finish(code: 1)
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(0.5))
            run(model)
            print(failures == 0 ? "SELFTEST PASS \(count) checks" : "SELFTEST FAIL \(failures) of \(count) checks")
            finish(code: failures == 0 ? 0 : 1)
        }
    }

    /// A copy: replaces the (private) clipboard contents, then lets the monitor look at it.
    private static func copy(_ model: AppModel, text: String? = nil, png: Data? = nil, tiff: Data? = nil, extraTypes: [String] = []) {
        let pb = model.pasteboard
        pb.clearContents()
        if let text { pb.setString(text, forType: .string) }
        if let png { pb.setData(png, forType: .png) }
        if let tiff { pb.setData(tiff, forType: .tiff) }
        for type in extraTypes { pb.setString("x", forType: NSPasteboard.PasteboardType(type)) }
        model.monitor.poll()
    }

    private static func run(_ model: AppModel) {
        func items() -> [ClipItem] { model.allItems() }
        model.clearHistory()
        check("starts empty", items().isEmpty)

        // Text
        copy(model, text: "hello clipboard")
        check("copied text is recorded", items().count == 1 && items().first?.text == "hello clipboard")
        copy(model, text: "second")
        check("newest copy is first", items().first?.text == "second")
        copy(model, text: "hello clipboard")
        check("copying the same text again keeps one item and moves it to the top",
              items().count == 2 && items().first?.text == "hello clipboard")
        copy(model, text: "  \n\t ")
        check("blank text is ignored", items().count == 2)

        // Passwords
        copy(model, text: "hunter2", extraTypes: ["org.nspasteboard.ConcealedType"])
        check("a copy marked concealed (password manager) is not recorded", items().count == 2)
        copy(model, text: "otp 123456", extraTypes: ["org.nspasteboard.TransientType"])
        check("a copy marked transient is not recorded", items().count == 2)

        // Ignored apps
        model.monitor.frontmostApp = { ("Vault", "com.example.vault") }
        model.monitor.ignoredBundleIDs = { ["com.example.vault"] }
        copy(model, text: "from an ignored app")
        check("a copy made in an ignored app is not recorded", items().count == 2)
        model.monitor.ignoredBundleIDs = { [] }
        copy(model, text: "from an allowed app")
        check("a copy from another app is recorded, with its app name",
              items().count == 3 && items().first?.sourceApp == "Vault")
        model.delete(items()[0])

        // Pause
        model.isPaused = true
        copy(model, text: "while paused")
        check("nothing is recorded while paused", items().count == 2)
        model.isPaused = false

        // Images
        let png = SeedData.samplePNG(width: 640, height: 400, hue: 0.3, label: "Test")
        copy(model, png: png)
        let image = items().first
        check("a copied image is recorded as an image", image?.kind == .image && items().count == 3)
        check("the image keeps its pixel size", image?.pixelWidth == 640 && image?.pixelHeight == 400)
        check("the full-size file is on disk", image?.imageFileName.map(model.images.exists(named:)) == true)
        check("the image has a thumbnail", (image?.thumbnail?.count ?? 0) > 0)
        copy(model, png: png)
        check("copying the same image again keeps one item", items().count == 3)

        if let tiff = NSImage(data: png)?.tiffRepresentation {
            copy(model, tiff: tiff)
            check("an image copied only as TIFF is recorded", items().first?.kind == .image && items().count == 4)
        }
        copy(model, text: "range A1:B2", png: SeedData.samplePNG(width: 100, height: 100, hue: 0.9, label: "Cells"))
        check("a copy with both text and image is kept as text",
              items().first?.kind == .text && items().first?.text == "range A1:B2")

        // Round trip: history -> clipboard, unchanged
        if let image, let name = image.imageFileName {
            model.copyBack(image)
            check("clicking an image puts the same PNG bytes back on the clipboard",
                  model.pasteboard.data(forType: .png) == model.images.data(named: name)
                      && model.pasteboard.data(forType: .png) == png)
            check("the pasted image also offers TIFF", model.pasteboard.data(forType: .tiff) != nil)
            let before = items().count
            model.monitor.poll()
            check("putting an item back does not add a duplicate", items().count == before)
            check("the used item moves to the top", items().first?.uuid == image.uuid)
        }

        // Pin, trim, clear
        if let old = items().last { model.togglePin(old); check("pinning marks the item", old.isPinned) }
        let total = items().count
        model.trim(maxItems: 2, maxImageBytes: .max)
        check("trimming keeps the newest items plus pinned ones", items().count == min(total, 3))
        let imagesLeft = items().compactMap(\.imageFileName)
        model.clearHistory()
        check("clearing keeps pinned items only", items().allSatisfy(\.isPinned) && !items().isEmpty)
        let removed = imagesLeft.filter { name in !items().contains { $0.imageFileName == name } }
        check("deleted images are removed from disk", removed.allSatisfy { !model.images.exists(named: $0) })

        // Survives restart: a second database connection to the same store sees the same history.
        if let keep = model.addImage(png: SeedData.samplePNG(width: 320, height: 200, hue: 0.6, label: "Keep"), source: nil) {
            let expected = items().count
            let reopened = try? ModelContainer(for: ClipItem.self, configurations: ModelConfiguration(url: Store.url))
            let stored = (try? reopened?.mainContext.fetch(FetchDescriptor<ClipItem>())) ?? []
            check("history is saved in the store file", stored.count == expected)
            check("saved images are still on disk",
                  stored.filter { $0.kind == .image }.allSatisfy { $0.imageFileName.map(model.images.exists(named:)) == true })
            _ = keep
        }
        model.clearHistory()
        for item in items() { model.togglePin(item) }
        model.clearHistory()

        runSync(model)
    }

    /// Two Macs: this app (A) and a second model (B) with its own database, images folder and clipboard,
    /// sharing one folder, as two Macs share iCloud Drive/ClipShelf.
    private static func runSync(_ a: AppModel) {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/tmp/ClipShelf-selftest-sync-\(getpid())", isDirectory: true)
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        let shared = root.appending(path: "iCloud-Drive-ClipShelf", directoryHint: .isDirectory)
        guard let containerB = try? ModelContainer(for: ClipItem.self, configurations: ModelConfiguration(url: root.appending(path: "b.store"))) else {
            check("a second Mac can be set up for the sync test", false)
            return
        }
        let b = AppModel(container: containerB, imagesDirectory: root.appending(path: "b-images", directoryHint: .isDirectory),
                         pasteboard: NSPasteboard(name: .init("com.efandino.clipshelf.test.b")),
                         syncFolder: shared, syncStateURL: root.appending(path: "b-state.json"))
        a.sync.overrideFolder = shared
        func texts(_ m: AppModel) -> Set<String> { Set(m.allItems().compactMap(\.text)) }
        check("sync test starts with two empty Macs", a.allItems().isEmpty && b.allItems().isEmpty)

        // Text and images travel
        copy(a, text: "one")
        b.sync.pull()
        check("sync: text copied on Mac A shows up on Mac B", texts(b) == ["one"])

        let png = SeedData.samplePNG(width: 800, height: 500, hue: 0.1, label: "Sync")
        copy(a, png: png)
        b.sync.pull()
        let imageOnB = b.allItems().first { $0.kind == .image }
        check("sync: an image copied on A shows up on B", imageOnB != nil)
        check("sync: the image on B is the same PNG, byte for byte",
              imageOnB?.imageFileName.flatMap { b.images.data(named: $0) } == png)
        check("sync: B makes its own thumbnail and keeps the size",
              (imageOnB?.thumbnail?.count ?? 0) > 0 && imageOnB?.pixelWidth == 800 && imageOnB?.pixelHeight == 500)

        // Changes travel
        if let one = a.allItems().first(where: { $0.text == "one" }) { a.togglePin(one) }
        b.sync.pull()
        check("sync: pinning on A pins on B", b.allItems().first { $0.text == "one" }?.isPinned == true)

        // Deleting travels
        if let image = b.allItems().first(where: { $0.kind == .image }) { b.delete(image) }
        a.sync.pull()
        check("sync: deleting an image on B deletes it on A", !a.allItems().contains { $0.kind == .image })
        check("sync: the image file leaves the shared folder",
              !fm.fileExists(atPath: shared.appending(path: "images").path) || ((try? fm.contentsOfDirectory(atPath: shared.appending(path: "images").path)) ?? []).isEmpty)

        // The same text copied on both Macs before they met: one clip, same id, on both
        copy(a, text: "twin")
        copy(b, text: "twin")
        a.sync.pull(); b.sync.pull(); a.sync.pull(); b.sync.pull()
        let twinsA = a.allItems().filter { $0.text == "twin" }
        let twinsB = b.allItems().filter { $0.text == "twin" }
        check("sync: the same text copied on both Macs ends as one clip on each", twinsA.count == 1 && twinsB.count == 1)
        check("sync: both Macs agree on that clip's id", twinsA.first?.uuid == twinsB.first?.uuid)

        // Delete everything on A: unpinned clips go from B too, pinned stay
        a.clearHistory()
        b.sync.pull()
        check("sync: Delete All History on A keeps pinned and removes the rest on B", texts(b) == ["one"])

        // Limits are per Mac
        copy(a, text: "t1"); copy(a, text: "t2"); copy(a, text: "t3")
        b.sync.pull()
        a.trim(maxItems: 1, maxImageBytes: .max)
        b.sync.pull()
        a.sync.pull()
        check("sync: trimming on A keeps the clips on B", texts(b) == ["one", "t1", "t2", "t3"])
        check("sync: A does not bring back what it trimmed", texts(a) == ["one", "t3"])

        // No churn: pulling again changes nothing
        let before = a.allItems().map(\.uuid)
        a.sync.pull(); b.sync.pull(); a.sync.pull()
        check("sync: pulling again changes nothing", a.allItems().map(\.uuid) == before)

        a.sync.overrideFolder = nil
        try? fm.removeItem(at: root)
        try? fm.removeItem(at: Store.syncStateURL)
        for item in a.allItems() where item.isPinned { a.togglePin(item) }
        a.clearHistory()
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        count += 1
        if !ok { failures += 1 }
        print(ok ? "PASS \(name)" : "FAIL \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    }

    /// Quits through NSApp.terminate, never exit(), and closes sheets first:
    /// an open sheet refuses terminate, and the run would wait forever.
    static func finish(code: Int32) {
        exitCode = code
        for window in NSApp.windows { if let sheet = window.attachedSheet { window.endSheet(sheet) } }
        NSApp.terminate(nil)
    }
}
