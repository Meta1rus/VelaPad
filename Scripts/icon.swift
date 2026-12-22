import AppKit

// VelaPad's mark is constructed from paths at each export size.
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func draw(_ pixels: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let scale = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    let square = NSBezierPath(roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832),
                              xRadius: 188, yRadius: 188)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0.06, 0.06, 0.18, 0.4)
    shadow.shadowOffset = NSSize(width: 0, height: -19 * scale)
    shadow.shadowBlurRadius = 30 * scale
    shadow.set()
    color(0.15, 0.14, 0.34).setFill()
    square.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(0.12, 0.68, 0.92), color(0.25, 0.32, 0.88),
                        color(0.37, 0.15, 0.69)])!.draw(in: square, angle: -55)
    color(1, 1, 1, 0.4).setStroke()
    square.lineWidth = 5
    square.stroke()
    for (x, y) in [(233, 535), (233, 233), (535, 233)] {
        let path = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 256, height: 256),
                                xRadius: 64, yRadius: 64)
        NSGradient(colors: [color(1, 1, 1, 0.99), color(0.75, 0.88, 1, 0.86)])!.draw(in: path, angle: -70)
    }
    let glint = NSBezierPath()
    glint.move(to: NSPoint(x: 668, y: 829))
    glint.curve(to: NSPoint(x: 826, y: 671), controlPoint1: NSPoint(x: 695, y: 713),
                controlPoint2: NSPoint(x: 710, y: 699))
    glint.curve(to: NSPoint(x: 668, y: 513), controlPoint1: NSPoint(x: 710, y: 644),
                controlPoint2: NSPoint(x: 695, y: 629))
    glint.curve(to: NSPoint(x: 510, y: 671), controlPoint1: NSPoint(x: 641, y: 629),
                controlPoint2: NSPoint(x: 626, y: 644))
    glint.curve(to: NSPoint(x: 668, y: 829), controlPoint1: NSPoint(x: 626, y: 699),
                controlPoint2: NSPoint(x: 641, y: 713))
    glint.close()
    NSGradient(colors: [color(1, 1, 0.93), color(1, 0.79, 0.34)])!.draw(in: glint, angle: -60)
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for side in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let file = "icon_\(side)x\(side)" + (multiplier == 2 ? "@2x" : "") + ".png"
        try draw(side * multiplier).write(to: output.appendingPathComponent(file))
    }
}
