import AppKit
import CoreImage
import ImageIO

// Only a downsampled blur lives in memory. No desktop screenshots, disk cache or screen recording.
final class Backdrop: Plane {
    private var wallpaper: NSImage?
    private var source: URL?
    private var revision: Date?
    private var request = 0

    func update(for screen: NSScreen) {
        let url = NSWorkspace.shared.desktopImageURL(for: screen)
        let modified = try? url?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard url != source || modified != revision else { return }
        source = url
        revision = modified
        request += 1
        let version = request
        wallpaper = nil
        needsDisplay = true
        guard let url, url.isFileURL, !url.path.hasPrefix("/Volumes/") else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 512]
            guard let file = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let small = CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary) else { return }
            let original = CIImage(cgImage: small)
            let blurred = original.clampedToExtent().applyingGaussianBlur(sigma: 13).cropped(to: original.extent)
            guard let image = CIContext(options: [.cacheIntermediates: false])
                .createCGImage(blurred, from: original.extent) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == version else { return }
                self.wallpaper = NSImage(cgImage: image, size: .zero)
                self.needsDisplay = true
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let wallpaper, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let scale = max(bounds.width / wallpaper.size.width, bounds.height / wallpaper.size.height)
            let w = wallpaper.size.width * scale
            let h = wallpaper.size.height * scale
            let area = NSRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
            wallpaper.draw(in: area, from: .zero, operation: .sourceOver, fraction: 1,
                           respectFlipped: true, hints: nil)
        } else {
            // Animated and managed wallpapers do not always provide a still image.
            let colors: [NSColor] = [
                .init(srgbRed: 0.075, green: 0.17, blue: 0.33, alpha: 0.92),
                .init(srgbRed: 0.23, green: 0.25, blue: 0.50, alpha: 0.90),
                .init(srgbRed: 0.18, green: 0.13, blue: 0.29, alpha: 0.94)
            ]
            NSGradient(colors: colors)?.draw(in: bounds, angle: 58)
            glow(x: 0.17, y: 0.12, hue: 0.52, strength: 0.54)
            glow(x: 0.89, y: 0.36, hue: 0.97, strength: 0.42)
            glow(x: 0.53, y: 0.95, hue: 0.64, strength: 0.48)
        }
        let colors: [NSColor] = [.init(white: 0.04, alpha: 0.25), .init(white: 0.02, alpha: 0.43)]
        NSGradient(colors: colors)?.draw(in: bounds, angle: 90)
    }

    private func glow(x: CGFloat, y: CGFloat, hue: CGFloat, strength: CGFloat) {
        let center = NSPoint(x: x * bounds.width, y: y * bounds.height)
        let start = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)
        let tint = NSColor(calibratedHue: hue, saturation: 0.7, brightness: 0.94, alpha: strength)
        let fill = NSGradient(starting: tint, ending: start)
        fill?.draw(fromCenter: center, radius: 0, toCenter: center, radius: bounds.width * 0.61, options: [])
    }
}
