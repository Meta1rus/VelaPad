import AppKit
import CoreImage
import ImageIO

// Only a downsampled blur lives in memory. No desktop screenshots, disk cache or screen recording.
final class Backdrop: Plane {
    private let wallpaper = CALayer()
    private let gradient = CAGradientLayer()
    private let tint = CAGradientLayer()
    private var glows = [CAGradientLayer]()
    private var source: URL?
    private var revision: Date?
    private var request = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        gradient.colors = [
            NSColor(srgbRed: 0.075, green: 0.17, blue: 0.33, alpha: 1).cgColor,
            NSColor(srgbRed: 0.23, green: 0.25, blue: 0.50, alpha: 1).cgColor,
            NSColor(srgbRed: 0.18, green: 0.13, blue: 0.29, alpha: 1).cgColor
        ]
        gradient.startPoint = CGPoint(x: 0.1, y: 0)
        gradient.endPoint = CGPoint(x: 0.9, y: 1)
        layer?.addSublayer(gradient)
        for (hue, strength) in [(0.52, 0.54), (0.97, 0.42), (0.64, 0.48)] {
            let glow = CAGradientLayer()
            let color = NSColor(calibratedHue: hue, saturation: 0.7, brightness: 0.94, alpha: strength)
            glow.type = .radial
            glow.colors = [color.cgColor, color.withAlphaComponent(0).cgColor]
            glow.endPoint = CGPoint(x: 1, y: 1)
            gradient.addSublayer(glow)
            glows.append(glow)
        }
        wallpaper.contentsGravity = .resizeAspectFill
        wallpaper.masksToBounds = true
        layer?.addSublayer(wallpaper)
        tint.colors = [NSColor(white: 0.04, alpha: 0.25).cgColor, NSColor(white: 0.02, alpha: 0.43).cgColor]
        layer?.addSublayer(tint)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for item in [gradient, wallpaper, tint] { item.frame = bounds }
        for (glow, center) in zip(glows, [(0.17, 0.12), (0.89, 0.36), (0.53, 0.95)]) {
            glow.frame = bounds
            glow.startPoint = CGPoint(x: center.0, y: center.1)
            glow.endPoint = CGPoint(x: center.0 + 0.61, y: center.1 + 0.61 * bounds.width / max(1, bounds.height))
        }
        CATransaction.commit()
    }

    func update(for screen: NSScreen) {
        wallpaper.isHidden = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        gradient.isHidden = !wallpaper.isHidden && wallpaper.contents != nil
        let url = NSWorkspace.shared.desktopImageURL(for: screen)
        let modified = try? url?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard url != source || modified != revision else { return }
        source = url
        revision = modified
        request += 1
        let version = request
        gradient.isHidden = false
        wallpaper.contents = nil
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
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.wallpaper.contents = image
                self.gradient.isHidden = !self.wallpaper.isHidden
                CATransaction.commit()
            }
        }
    }
}
