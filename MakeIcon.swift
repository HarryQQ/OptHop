import AppKit

// 使用矢量路径绘制各档尺寸，确保菜单、访达和高分辨率屏幕上的边缘清晰。
let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
for pointSize in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = pointSize * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = AffineTransform(scale: CGFloat(pixels) / 1024)
        (transform as NSAffineTransform).concat()
        let shape = NSBezierPath(roundedRect: NSRect(x: 80, y: 80, width: 864, height: 864), xRadius: 194, yRadius: 194)
        NSGradient(starting: NSColor(srgbRed: 0.32, green: 0.35, blue: 0.94, alpha: 1),
                   ending: NSColor(srgbRed: 0.17, green: 0.11, blue: 0.52, alpha: 1))!.draw(in: shape, angle: -65)
        // 两枚错开的跳转箭头，在小尺寸下也能区分。
        for (x, color) in [(CGFloat(282), NSColor(srgbRed: 0.47, green: 0.94, blue: 0.86, alpha: 1)),
                           (CGFloat(548), NSColor.white)] {
            let mark = NSBezierPath()
            mark.move(to: NSPoint(x: x, y: 713))
            mark.line(to: NSPoint(x: x + 194, y: 512))
            mark.line(to: NSPoint(x: x, y: 311))
            mark.lineWidth = 88
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            color.setStroke()
            mark.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent("icon_\(pointSize)x\(pointSize)\(suffix).png"))
    }
}
