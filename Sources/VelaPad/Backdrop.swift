import AppKit
import CoreImage
import ImageIO

// The desktop image stays in memory. Only an explicitly selected picture is copied.
final class Backdrop: Plane {
    private let wallpaper = CALayer()
    private let gradient = CAGradientLayer()
    private let tint = CAGradientLayer()
    private var glows = [CAGradientLayer]()
    private var source: URL?
    private var revision: Date?
    private var request = 0
    private var blurred = true
    private var choice = 0
    private let imports = DispatchQueue(label: "VelaPad.background-import", qos: .userInitiated)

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

    func configure(_ mode: BackgroundMode, picked: URL?, blur: Bool, onError: @escaping (Error) -> Void) {
        choice &+= 1
        let token = choice
        let apply: () -> Void = { [weak self] in
            guard let self, self.choice == token else { return }
            mode.save(blurred: blur)
            if let screen = self.window?.screen ?? NSScreen.main { self.update(for: screen, force: true) }
        }
        guard mode == .picture, let picked else { apply(); return }
        imports.async { [weak self] in
            do {
                try BackgroundImage.install(picked)
                DispatchQueue.main.async { apply() }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    if self?.choice == token { onError(error) }
                }
            }
        }
    }

    func update(for screen: NSScreen, force: Bool = false) {
        let mode = BackgroundMode.selected
        let blur = mode != .picture || BackgroundMode.blurPicture
        wallpaper.isHidden = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        gradient.isHidden = !wallpaper.isHidden && wallpaper.contents != nil && mode != .picture
        let url: URL?
        switch mode {
        case .desktop: url = NSWorkspace.shared.desktopImageURL(for: screen)
        case .gradient: url = nil
        case .picture: url = BackgroundImage.location
        }
        let modified = try? url?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard force || url != source || modified != revision || blur != blurred else { return }
        blurred = blur
        source = url
        revision = modified
        request += 1
        let version = request
        gradient.isHidden = false
        wallpaper.contents = nil
        guard let url, url.isFileURL, !url.path.hasPrefix("/Volumes/") else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let bitmap = try? BackgroundImage.read(url, maxPixels: blur ? 512 : 4096) else { return }
            let image: CGImage
            if blur {
                let original = CIImage(cgImage: bitmap)
                let softened = original.clampedToExtent().applyingGaussianBlur(sigma: 13).cropped(to: original.extent)
                guard let rendered = CIContext(options: [.cacheIntermediates: false])
                    .createCGImage(softened, from: original.extent) else { return }
                image = rendered
            } else {
                image = bitmap
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.request == version else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.wallpaper.contents = image
                self.gradient.isHidden = !self.wallpaper.isHidden && mode != .picture
                CATransaction.commit()
            }
        }
    }
}
