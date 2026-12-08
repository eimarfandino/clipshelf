import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Image files on disk: one PNG per copied image, in the images folder.
/// The database only keeps each file's name.
struct ImageStore {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func save(_ png: Data, as name: String) -> Bool {
        (try? png.write(to: directory.appending(path: name), options: .atomic)) != nil
    }

    func data(named name: String) -> Data? {
        try? Data(contentsOf: directory.appending(path: name))
    }

    func remove(named name: String) {
        try? FileManager.default.removeItem(at: directory.appending(path: name))
    }

    func exists(named name: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: name).path)
    }

    /// The image on a pasteboard as PNG data, or nil when it holds no image.
    static func png(from pasteboard: NSPasteboard) -> Data? {
        if let png = pasteboard.data(forType: .png) { return png }
        guard let tiff = pasteboard.data(forType: .tiff),
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func pixelSize(of png: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    /// A small PNG (longest side `maxPixel`) for list rows.
    static func thumbnail(of png: Data, maxPixel: Int = 192) -> Data? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}

/// Decoded thumbnails, so scrolling a long history does not decode PNGs again.
@MainActor
enum ThumbnailCache {
    private static let cache = NSCache<NSUUID, NSImage>()

    static func image(for item: ClipItem) -> NSImage? {
        let key = item.uuid as NSUUID
        if let hit = cache.object(forKey: key) { return hit }
        guard let data = item.thumbnail, let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
