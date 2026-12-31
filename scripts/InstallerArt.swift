import AppKit

// Finder places the real app and Applications link over this 660 × 416 pt background.
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let ink = NSColor(srgbRed: 0.04, green: 0.16, blue: 0.17, alpha: 1)
let teal = NSColor(srgbRed: 0, green: 0.52, blue: 0.44, alpha: 1)
let muted = NSColor(srgbRed: 0.19, green: 0.33, blue: 0.34, alpha: 1)

func caption(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
    ]
    let label = NSAttributedString(string: text, attributes: attributes)
    label.draw(at: CGPoint(x: round(330 - label.size().width/2), y: y))
}

for scale in [1,2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 660*scale, pixelsHigh: 416*scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    let c = context.cgContext
    c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    let bounds = CGRect(x: 0, y: 0, width: 660, height: 416)
    let mint = NSColor(srgbRed: 0.82, green: 0.98, blue: 0.93, alpha: 1)
    let ice = NSColor(srgbRed: 0.95, green: 0.98, blue: 1, alpha: 1)
    NSGradient(colors: [mint, .white, ice])!.draw(in: bounds, angle: -29)

    // A pair of sound waves, mirrored around the installation path.
    for side in 0..<2 {
        c.saveGState()
        if side == 1 { c.translateBy(x: 660, y: 0); c.scaleBy(x: -1,y: 1) }
        for i in 0..<17 {
            let t = CGFloat(i) / 16
            c.setStrokeColor(teal.withAlphaComponent(0.07 + 0.18*t).cgColor)
            c.setLineWidth(0.85)
            c.move(to: CGPoint(x: -10, y: 294 + t*100))
            c.addCurve(to: CGPoint(x: 180, y: 354), control1: CGPoint(x: 88, y: 465 - t*244),
                       control2: CGPoint(x: 127, y: 334 + t*40))
            c.strokePath()
        }
        c.restoreGState()
    }
    caption("Install Heady", y: 328, size: 33, weight: .bold, color: ink)
    caption("Drag Heady to the Applications folder.", y: 297, size: 16, weight: .regular, color: muted)

    let panel = NSBezierPath(roundedRect: CGRect(x: 54, y: 84, width: 552, height: 184), xRadius: 32,yRadius: 32)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0,height: -5), blur: 18, color: ink.withAlphaComponent(0.09).cgColor)
    NSColor.white.withAlphaComponent(0.90).setFill()
    panel.fill()
    c.restoreGState()
    NSColor.white.setStroke()
    panel.stroke()
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.setStrokeColor(teal.cgColor)
    c.setLineWidth(5)
    c.move(to: CGPoint(x: 302, y: 188))
    c.addLine(to: CGPoint(x: 358, y: 188))
    c.move(to: CGPoint(x: 343, y: 203))
    c.addLine(to: CGPoint(x: 358, y: 188))
    c.addLine(to: CGPoint(x: 343, y: 173))
    c.strokePath()

    caption("Open Heady from Applications, then look for the headphones in your menu bar.",
            y: 32, size: 13, weight: .medium, color: muted)
    NSGraphicsContext.restoreGraphicsState()
    rep.size = bounds.size
    let path = destination.appendingPathComponent(scale == 1 ? "Installer.png" : "Installer@2x.png")
    try rep.representation(using: .png, properties: [:])!.write(to: path)
}
