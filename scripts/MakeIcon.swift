import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = output.appendingPathComponent("SpaceWall.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let rect = NSRect(x: 60, y: 60, width: 904, height: 904)
        let shape = NSBezierPath(roundedRect: rect, xRadius: 210, yRadius: 210)
        NSGradient(colors: [NSColor(red: 0.17, green: 0.25, blue: 0.38, alpha: 1), NSColor(red: 0.035, green: 0.05, blue: 0.09, alpha: 1)])!.draw(in: shape, angle: -65)
        context.saveGState()
        context.translateBy(x: 512, y: 512)
        context.rotate(by: -.pi / 7)
        let orbit = NSBezierPath(ovalIn: NSRect(x: -310, y: -160, width: 620, height: 320))
        orbit.lineWidth = 16
        NSColor(red: 0.55, green: 0.7, blue: 0.95, alpha: 0.65).setStroke()
        orbit.stroke()
        context.restoreGState()
        let star = NSBezierPath()
        star.move(to: NSPoint(x: 512, y: 770))
        star.curve(to: NSPoint(x: 770, y: 512), controlPoint1: NSPoint(x: 552, y: 565), controlPoint2: NSPoint(x: 565, y: 552))
        star.curve(to: NSPoint(x: 512, y: 254), controlPoint1: NSPoint(x: 565, y: 472), controlPoint2: NSPoint(x: 552, y: 459))
        star.curve(to: NSPoint(x: 254, y: 512), controlPoint1: NSPoint(x: 472, y: 459), controlPoint2: NSPoint(x: 459, y: 472))
        star.curve(to: NSPoint(x: 512, y: 770), controlPoint1: NSPoint(x: 459, y: 552), controlPoint2: NSPoint(x: 472, y: 565))
        star.close()
        NSColor.white.setFill()
        star.fill()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", output.appendingPathComponent("SpaceWall.icns").path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else { exit(1) }
