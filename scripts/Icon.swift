import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        let c = context.cgContext
        c.scaleBy(x: CGFloat(n)/1024,y: CGFloat(n)/1024)
        let background = NSBezierPath(roundedRect: NSRect(x: 100,y: 100,width: 824,height: 824),xRadius: 192,yRadius: 192)
        c.saveGState()
        c.setShadow(offset: CGSize(width:0,height:-14),blur:24,color:NSColor.black.withAlphaComponent(0.23).cgColor)
        NSColor.black.setFill()
        background.fill()
        c.restoreGState()
        let dark = NSColor(srgbRed: 0.035,green:0.092,blue:0.11,alpha:1)
        let green = NSColor(srgbRed: 0.08,green:0.25,blue:0.26,alpha:1)
        NSGradient(starting: green,ending: dark)!.draw(in: background,angle: -65)
        let mint = NSColor(srgbRed: 0.52,green:0.97,blue:0.82,alpha:1)
        c.setStrokeColor(mint.cgColor)
        c.setLineWidth(65)
        c.setLineCap(.round)
        c.move(to: CGPoint(x: 268,y:402))
        c.addLine(to: CGPoint(x: 268,y:515))
        c.addCurve(to: CGPoint(x: 756,y:515),control1: CGPoint(x:268,y:845),control2: CGPoint(x:756,y:845))
        c.addLine(to: CGPoint(x: 756,y:402))
        c.strokePath()
        for sign in [-1.0,1.0] {
            c.saveGState()
            c.translateBy(x: 512+212*sign,y:380)
            c.rotate(by: -sign*0.15)
            mint.setFill()
            NSBezierPath(roundedRect:NSRect(x:-81,y:-122,width:162,height:244),xRadius:69,yRadius:69).fill()
            if n >= 64 {
                dark.setFill()
                NSBezierPath(roundedRect:NSRect(x:-sign*42-7,y:-67,width:14,height:134),xRadius:7,yRadius:7).fill()
            }
            c.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(points)x\(points)" + (scale == 1 ? "" : "@2x") + ".png"
        try rep.representation(using:.png,properties:[:])!.write(to: destination.appendingPathComponent(file))
    }
}
