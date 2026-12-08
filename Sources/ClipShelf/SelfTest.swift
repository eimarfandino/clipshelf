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
