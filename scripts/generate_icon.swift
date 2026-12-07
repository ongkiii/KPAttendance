import AppKit
import Foundation

guard CommandLine.arguments.count > 1 else {
    fatalError("Usage: generate_icon.swift <iconset_dir>")
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

func renderIcon(size px: Int) -> Data {
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Unable to create bitmap")
    }

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    // Squircle background
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = s * 0.22
    let bgPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(red: 0.09, green: 0.45, blue: 0.92, alpha: 1.0),
        CGColor(red: 0.16, green: 0.72, blue: 0.68, alpha: 1.0)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1])!
    cg.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )
    cg.restoreGState()

    // Outer progress ring track
    let center = CGPoint(x: s / 2, y: s / 2)
    let radius = s * 0.26
    let strokeWidth = max(1.5, s * 0.075)

    cg.setLineCap(.round)
    cg.setLineWidth(strokeWidth)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
    cg.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    cg.strokePath()

    // Progress arc (~75% complete)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
    cg.addArc(
        center: center,
        radius: radius,
        startAngle: .pi / 2,
        endAngle: -.pi * 0.95,
        clockwise: true
    )
    cg.strokePath()

    // Clock hands
    cg.setLineWidth(max(1.2, s * 0.055))
    cg.move(to: center)
    cg.addLine(to: CGPoint(x: center.x, y: center.y + radius * 0.56))
    cg.move(to: center)
    cg.addLine(to: CGPoint(x: center.x + radius * 0.48, y: center.y - radius * 0.22))
    cg.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (filename, px) in specs {
    let data = renderIcon(size: px)
    try data.write(to: outputDir.appendingPathComponent(filename))
}
