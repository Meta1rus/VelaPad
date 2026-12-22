import Foundation
import ImageIO
import UniformTypeIdentifiers

enum BackgroundMode: String, CaseIterable {
    case desktop, gradient, picture

    static var selected: BackgroundMode {
        BackgroundMode(rawValue: UserDefaults.standard.string(forKey: "backgroundMode") ?? "") ?? .desktop
    }

    static var blurPicture: Bool { UserDefaults.standard.bool(forKey: "blurPicture") }

    func save(blurred: Bool) {
        UserDefaults.standard.set(rawValue, forKey: "backgroundMode")
        UserDefaults.standard.set(blurred, forKey: "blurPicture")
    }
}

enum BackgroundImage {
    static var location: URL { URL.applicationSupportDirectory.appending(path: "VelaPad/Background.png") }

    static func read(_ url: URL, maxPixels: Int) throws -> CGImage {
        let flags: [CFString: Any] = [kCGImageSourceShouldCache: false]
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        guard url.isFileURL, let file = CGImageSourceCreateWithURL(url as CFURL, flags as CFDictionary),
              CGImageSourceGetCount(file) > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return image
    }

    // Keep an orientation-corrected local copy with no source path or EXIF.
    // A failed decode or write leaves the previous background untouched.
    static func install(_ source: URL, at destination: URL = location) throws {
        guard source.standardizedFileURL != destination.standardizedFileURL else { return }
        let image = try read(source, maxPixels: 4096)
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (data as Data).write(to: destination, options: .atomic)
    }
}
