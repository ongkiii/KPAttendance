import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum IconVariant {
    case macOS
    case iosLight
    case iosDark
}

func drawClockArtwork(in cg: CGContext, size s: CGFloat, radiusScale: CGFloat, variant: IconVariant) {
    let center = CGPoint(x: s / 2, y: s / 2)
    let radius = s * radiusScale
    let strokeWidth = max(1.5, s * (variant == .macOS ? 0.075 : 0.088))

    cg.setLineCap(.round)
    cg.setLineWidth(strokeWidth)

    let trackColor: CGColor
    let arcColor: CGColor
    let handColor: CGColor

    switch variant {
    case .macOS, .iosLight:
        trackColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.28)
        arcColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.96)
        handColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.96)
    case .iosDark:
        trackColor = CGColor(red: 0.20, green: 0.68, blue: 0.92, alpha: 0.26)
        arcColor = CGColor(red: 0.20, green: 0.80, blue: 0.86, alpha: 0.98)
        handColor = CGColor(red: 0.94, green: 0.98, blue: 1.0, alpha: 0.96)
    }

    // Outer progress ring track
    cg.setStrokeColor(trackColor)
    cg.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    cg.strokePath()

    // Progress arc (~75% complete)
    cg.setStrokeColor(arcColor)
    cg.addArc(
        center: center,
        radius: radius,
        startAngle: .pi / 2,
        endAngle: -.pi * 0.95,
        clockwise: true
    )
    cg.strokePath()

    // Clock hands
    cg.setStrokeColor(handColor)
    cg.setLineWidth(max(1.2, s * (variant == .macOS ? 0.055 : 0.064)))
    cg.move(to: center)
    cg.addLine(to: CGPoint(x: center.x, y: center.y + radius * 0.56))
    cg.move(to: center)
    cg.addLine(to: CGPoint(x: center.x + radius * 0.48, y: center.y - radius * 0.22))
    cg.strokePath()
}

func renderPNGData(size px: Int, variant: IconVariant) -> Data {
    let s = CGFloat(px)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo: UInt32 = (variant == .macOS)
        ? CGImageAlphaInfo.premultipliedLast.rawValue
        : CGImageAlphaInfo.noneSkipLast.rawValue

    guard let cg = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: px * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Unable to allocate CGContext")
    }

    let rect: CGRect
    if variant == .macOS {
        let inset = s * 0.08
        rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
        let corner = s * 0.22
        let bgPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        cg.saveGState()
        cg.addPath(bgPath)
        cg.clip()
    } else {
        // iOS requires a full-bleed opaque square; SpringBoard applies the squircle mask.
        rect = CGRect(x: 0, y: 0, width: s, height: s)
        cg.saveGState()
    }

    let gradientColors: [CGColor]
    switch variant {
    case .macOS, .iosLight:
        gradientColors = [
            CGColor(red: 0.09, green: 0.45, blue: 0.92, alpha: 1.0),
            CGColor(red: 0.16, green: 0.72, blue: 0.68, alpha: 1.0)
        ]
    case .iosDark:
        gradientColors = [
            CGColor(red: 0.05, green: 0.08, blue: 0.14, alpha: 1.0),
            CGColor(red: 0.08, green: 0.14, blue: 0.22, alpha: 1.0)
        ]
    }

    let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors as CFArray, locations: [0, 1])!
    cg.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )
    cg.restoreGState()

    drawClockArtwork(
        in: cg,
        size: s,
        radiusScale: variant == .macOS ? 0.26 : 0.30,
        variant: variant
    )

    guard let image = cg.makeImage() else {
        fatalError("Unable to snapshot CGImage")
    }
    let mutableData = CFDataCreateMutable(nil, 0)!
    guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Unable to create PNG destination")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        fatalError("Unable to encode PNG data")
    }
    return mutableData as Data
}

let args = Array(CommandLine.arguments.dropFirst())
guard !args.isEmpty else {
    fatalError("Usage: generate_icon.swift <iconset_dir> | --ios-appiconset <appiconset_dir>")
}

private func monochromeTintedPNGData(from pngData: Data, size px: Int) -> Data {
    guard
        let provider = CGDataProvider(data: pngData as CFData),
        let sourceImage = CGImage(
            pngDataProviderSource: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ),
        let ctx = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: px,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        )
    else {
        fatalError("Failed to create grayscale context for tinted icon")
    }
    ctx.interpolationQuality = .high
    ctx.draw(sourceImage, in: CGRect(x: 0, y: 0, width: px, height: px))
    guard let grayImage = ctx.makeImage() else {
        fatalError("Failed to create grayscale CGImage")
    }
    let rep = NSBitmapImageRep(cgImage: grayImage)
    rep.size = NSSize(width: px, height: px)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode tinted PNG")
    }
    return data
}

if args.first == "--ios-appiconset" {
    guard args.count >= 2 else {
        fatalError("Usage: generate_icon.swift --ios-appiconset <appiconset_dir>")
    }
    let outputDir = URL(fileURLWithPath: args[1], isDirectory: true)
    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

    struct IOSSlot {
        let pointSize: String
        let scale: String?
        let pixels: Int
        let suffix: String
    }

    let slots: [IOSSlot] = [
        IOSSlot(pointSize: "20x20", scale: "2x", pixels: 40, suffix: "-20@2x"),
        IOSSlot(pointSize: "20x20", scale: "3x", pixels: 60, suffix: "-20@3x"),
        IOSSlot(pointSize: "29x29", scale: "2x", pixels: 58, suffix: "-29@2x"),
        IOSSlot(pointSize: "29x29", scale: "3x", pixels: 87, suffix: "-29@3x"),
        IOSSlot(pointSize: "40x40", scale: "2x", pixels: 80, suffix: "-40@2x"),
        IOSSlot(pointSize: "40x40", scale: "3x", pixels: 120, suffix: "-40@3x"),
        IOSSlot(pointSize: "60x60", scale: "2x", pixels: 120, suffix: "-60@2x"),
        IOSSlot(pointSize: "60x60", scale: "3x", pixels: 180, suffix: "-60@3x"),
        IOSSlot(pointSize: "76x76", scale: "2x", pixels: 152, suffix: "-76@2x"),
        IOSSlot(pointSize: "83.5x83.5", scale: "2x", pixels: 167, suffix: "-83.5@2x"),
        IOSSlot(pointSize: "1024x1024", scale: nil, pixels: 1024, suffix: "")
    ]

    var images: [[String: Any]] = []
    for slot in slots {
        let lightFilename = "AppIcon\(slot.suffix).png"
        let darkFilename = "AppIcon-Dark\(slot.suffix).png"
        let tintedFilename = "AppIcon-Tinted\(slot.suffix).png"

        let lightData = renderPNGData(size: slot.pixels, variant: .iosLight)
        let darkData = renderPNGData(size: slot.pixels, variant: .iosDark)
        let tintedData = monochromeTintedPNGData(from: darkData, size: slot.pixels)

        try lightData.write(to: outputDir.appendingPathComponent(lightFilename))
        try darkData.write(to: outputDir.appendingPathComponent(darkFilename))
        try tintedData.write(to: outputDir.appendingPathComponent(tintedFilename))

        func makeEntry(filename: String, luminosity: String?) -> [String: Any] {
            var entry: [String: Any] = [
                "filename": filename,
                "idiom": "universal",
                "platform": "ios",
                "size": slot.pointSize
            ]
            if let scale = slot.scale {
                entry["scale"] = scale
            }
            if let luminosity {
                entry["appearances"] = [
                    [
                        "appearance": "luminosity",
                        "value": luminosity
                    ]
                ]
            }
            return entry
        }

        images.append(makeEntry(filename: lightFilename, luminosity: nil))
        images.append(makeEntry(filename: darkFilename, luminosity: "dark"))
        images.append(makeEntry(filename: tintedFilename, luminosity: "tinted"))
    }

    let manifest: [String: Any] = [
        "images": images,
        "info": [
            "author": "xcode",
            "version": 1
        ]
    ]
    var jsonData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
    jsonData.append(Data("\n".utf8))
    try jsonData.write(to: outputDir.appendingPathComponent("Contents.json"))
} else if args.first == "--android-res" {
    guard args.count >= 2 else {
        fatalError("Usage: generate_icon.swift --android-res <res_dir>")
    }
    let resDir = URL(fileURLWithPath: args[1], isDirectory: true)
    let densities: [(String, Int)] = [
        ("mipmap-mdpi", 48),
        ("mipmap-hdpi", 72),
        ("mipmap-xhdpi", 96),
        ("mipmap-xxhdpi", 144),
        ("mipmap-xxxhdpi", 192)
    ]
    for (folder, px) in densities {
        let dir = resDir.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = renderPNGData(size: px, variant: .macOS)
        try data.write(to: dir.appendingPathComponent("ic_launcher.png"))
        try data.write(to: dir.appendingPathComponent("ic_launcher_round.png"))
    }
} else {
    let outputDir = URL(fileURLWithPath: args[0], isDirectory: true)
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

    for (filename, px) in specs {
        try renderPNGData(size: px, variant: .macOS)
            .write(to: outputDir.appendingPathComponent(filename))
    }
}
