import AppKit
import Foundation
import SwiftData

/// Sample data for snapshots: APP_SEED=1 with APP_STORE in /tmp fills an empty
/// store with realistic history (short and long text, images, a pinned item).
/// It goes through the same functions the clipboard monitor uses.
@MainActor
enum SeedData {
    static func insertIfRequested(into model: AppModel) {
        guard ProcessInfo.processInfo.environment["APP_SEED"] == "1" else { return }
        guard Store.isOverridden else {
            print("APP_SEED ignored: APP_STORE must be a file in /tmp")
            return
        }
        guard model.allItems().isEmpty else { return }
        let samples: [(kind: ClipKind, text: String, app: String, pinned: Bool)] = [
            (.text, "https://developer.apple.com/documentation/appkit/nspasteboard", "Safari", false),
            (.image, "Screenshot", "Screenshot", false),
            (.text, "Read the article about local-first software and write down three ideas worth trying this quarter", "Notes", true),
            (.text, "brew install swiftformat", "Terminal", false),
            (.image, "Diagram", "Preview", false),
            (.text, "Anna Visser, +31 6 1234 5678", "Contacts", false),
            (.text, "func poll() {\n    guard pasteboard.changeCount != lastChangeCount else { return }\n    lastChangeCount = pasteboard.changeCount\n}", "Xcode", false),
            (.image, "Receipt", "Safari", false),
        ]
        for (index, sample) in samples.enumerated() {
            let item: ClipItem?
            switch sample.kind {
            case .text:
                item = model.addText(sample.text, source: sample.app)
            case .image:
                let hue = Double(index) / Double(samples.count)
                item = model.addImage(png: samplePNG(width: 1_440 + index * 16, height: 900, hue: hue, label: sample.text), source: sample.app)
            }
            item?.createdAt = Date.now.addingTimeInterval(Double(-index) * 1_500)
            item?.isPinned = sample.pinned
        }
        try? model.container.mainContext.save()
    }

    /// A made-up picture: a colored gradient with a label.
    static func samplePNG(width: Int, height: Int, hue: Double, label: String) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let rect = NSRect(x: 0, y: 0, width: width, height: height)
        NSGradient(starting: NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1),
                   ending: NSColor(hue: (hue + 0.15).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.6, alpha: 1))?
            .draw(in: rect, angle: 35)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: CGFloat(height) / 8, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        (label as NSString).draw(at: NSPoint(x: CGFloat(width) / 12, y: CGFloat(height) / 2.4), withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }
}
