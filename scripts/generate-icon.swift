import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate-icon.swift <output-iconset-dir>\n", stderr)
    exit(EXIT_FAILURE)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

let entries: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func srgbColor(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1.0) -> CGColor {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    return CGColor(colorSpace: cs, components: [r / 255.0, g / 255.0, b / 255.0, a])!
}

func renderIcon(size: Int) -> CGImage {
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: srgb,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to create CGContext for icon size \(size)")
    }

    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

    // Map CoreGraphics bottom-up coordinates to the 1024x1024 SVG coordinate space.
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: CGFloat(size) / 1024.0, y: -CGFloat(size) / 1024.0)

    // Apply SVG transform="translate(512 512) scale(1.45) translate(-512 -512)"
    ctx.translateBy(x: 512, y: 512)
    ctx.scaleBy(x: 1.45, y: 1.45)
    ctx.translateBy(x: -512, y: -512)

    // Background rounded square (#111216)
    let bgPath = CGPath(
        roundedRect: CGRect(x: 170, y: 170, width: 684, height: 684),
        cornerWidth: 120,
        cornerHeight: 120,
        transform: nil
    )
    ctx.setFillColor(srgbColor(r: 0x11, g: 0x12, b: 0x16))
    ctx.addPath(bgPath)
    ctx.fillPath()

    // Comparison frame (#F4F4F5)
    let framePath = CGPath(
        roundedRect: CGRect(x: 292, y: 292, width: 440, height: 440),
        cornerWidth: 72,
        cornerHeight: 72,
        transform: nil
    )
    ctx.setStrokeColor(srgbColor(r: 0xF4, g: 0xF4, b: 0xF5))
    ctx.setLineWidth(34)
    ctx.addPath(framePath)
    ctx.strokePath()

    // Center divider (#F4F4F5)
    ctx.setLineWidth(28)
    ctx.move(to: CGPoint(x: 512, y: 326))
    ctx.addLine(to: CGPoint(x: 512, y: 698))
    ctx.strokePath()

    // Differing pixel highlights (#FFCC00)
    ctx.setFillColor(srgbColor(r: 0xFF, g: 0xCC, b: 0x00))
    let diff1 = CGPath(
        roundedRect: CGRect(x: 392, y: 452, width: 72, height: 72),
        cornerWidth: 16,
        cornerHeight: 16,
        transform: nil
    )
    ctx.addPath(diff1)
    ctx.fillPath()

    let diff2 = CGPath(
        roundedRect: CGRect(x: 560, y: 560, width: 72, height: 72),
        cornerWidth: 16,
        cornerHeight: 16,
        transform: nil
    )
    ctx.addPath(diff2)
    ctx.fillPath()

    guard let image = ctx.makeImage() else {
        fatalError("Failed to render CGImage for icon size \(size)")
    }
    return image
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw NSError(domain: "GenerateIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "GenerateIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG"])
    }
}

var cache: [Int: CGImage] = [:]
for entry in entries {
    let image = cache[entry.pixels] ?? renderIcon(size: entry.pixels)
    cache[entry.pixels] = image
    try writePNG(image, to: outputDir.appendingPathComponent(entry.name))
}
