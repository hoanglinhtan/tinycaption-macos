import AppKit
import CoreGraphics

let outIconset = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outIconset, withIntermediateDirectories: true)

func renderIcon(px: Int) -> Data? {
    let rep = NSBitmapImageRep(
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
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px)

    let pad = s * 0.08
    let rect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Deep midnight gradient background
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let colors = [
        CGColor(red: 0.07, green: 0.12, blue: 0.24, alpha: 1.0),
        CGColor(red: 0.04, green: 0.06, blue: 0.12, alpha: 1.0)
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: s * 0.5, y: rect.maxY), end: CGPoint(x: s * 0.5, y: rect.minY), options: [])

    // Subtle border
    ctx.addPath(path)
    ctx.setStrokeColor(CGColor(red: 0.35, green: 0.72, blue: 1.0, alpha: 0.45))
    ctx.setLineWidth(max(1.5, s * 0.022))
    ctx.strokePath()
    ctx.restoreGState()

    // Draw "CC" badge at top-center
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let ccAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: s * 0.30, weight: .heavy),
        .foregroundColor: NSColor(calibratedRed: 0.38, green: 0.78, blue: 1.0, alpha: 1.0),
        .paragraphStyle: para
    ]
    let ccStr = NSAttributedString(string: "CC", attributes: ccAttrs)
    let ccSize = ccStr.size()
    ccStr.draw(in: CGRect(x: 0, y: s * 0.44, width: s, height: ccSize.height))

    // Draw two caption lines (EN sky blue + VI emerald green)
    let barH = max(2.0, s * 0.055)
    let bar1 = CGRect(x: s * 0.22, y: s * 0.31, width: s * 0.56, height: barH)
    let bar2 = CGRect(x: s * 0.28, y: s * 0.21, width: s * 0.44, height: barH)

    ctx.setFillColor(CGColor(red: 0.94, green: 0.97, blue: 1.0, alpha: 0.92))
    ctx.addPath(CGPath(roundedRect: bar1, cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil))
    ctx.fillPath()

    ctx.setFillColor(CGColor(red: 0.22, green: 0.86, blue: 0.62, alpha: 0.92))
    ctx.addPath(CGPath(roundedRect: bar2, cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil))
    ctx.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let entries: [(String, Int)] = [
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

for (name, px) in entries {
    if let png = renderIcon(px: px) {
        try png.write(to: URL(fileURLWithPath: outIconset).appendingPathComponent(name))
    }
}
