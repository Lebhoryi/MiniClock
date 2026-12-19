import Cocoa
import CoreText

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: swift generate_icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
let fm = FileManager.default
try? fm.removeItem(at: outputDir)
try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        return nil
    }

    rep.size = NSSize(width: pixelSize, height: pixelSize)
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    defer { NSGraphicsContext.restoreGraphicsState() }

    let s = CGFloat(pixelSize)
    let ctx = nsCtx.cgContext

    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // macOS squircle background inset
    let inset = s * 0.095
    let bgRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let bgRadius = bgRect.width * 0.225
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: bgRadius, yRadius: bgRadius)

    NSGraphicsContext.saveGraphicsState()
    let bgShadow = NSShadow()
    bgShadow.shadowColor = NSColor(white: 0.0, alpha: 0.35)
    bgShadow.shadowOffset = NSSize(width: 0, height: -s * 0.02)
    bgShadow.shadowBlurRadius = s * 0.04
    bgShadow.set()
    NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 1.0).setFill()
    bgPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    ctx.saveGState()
    bgPath.addClip()
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(srgbRed: 0.22, green: 0.23, blue: 0.26, alpha: 1.0),
        CGColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 1.0)
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: bgRect.midX, y: bgRect.maxY),
            end: CGPoint(x: bgRect.midX, y: bgRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle outer border on squircle
    let bgBorder = NSBezierPath(
        roundedRect: bgRect.insetBy(dx: max(0.5, s * 0.004), dy: max(0.5, s * 0.004)),
        xRadius: bgRadius,
        yRadius: bgRadius
    )
    bgBorder.lineWidth = max(1.0, s * 0.008)
    NSColor(white: 1.0, alpha: 0.14).setStroke()
    bgBorder.stroke()

    // Two matte-black clock tiles inside the squircle
    let innerPad = bgRect.width * 0.10
    let gap = bgRect.width * 0.06
    let tileWidth = (bgRect.width - innerPad * 2 - gap) / 2.0
    let tileHeight = bgRect.height * 0.56
    let tileY = bgRect.midY - tileHeight / 2.0
    let tileRadius = tileWidth * 0.20

    let labels = ["10", "09"]
    let fontSize = tileHeight * 0.58
    let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
    let textAttrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white
    ]

    for (index, label) in labels.enumerated() {
        let tileX = bgRect.minX + innerPad + CGFloat(index) * (tileWidth + gap)
        let tileRect = CGRect(x: tileX, y: tileY, width: tileWidth, height: tileHeight)
        let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: tileRadius, yRadius: tileRadius)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0.0, alpha: 0.45)
        shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
        shadow.shadowBlurRadius = s * 0.025
        shadow.set()
        NSColor(srgbRed: 0.04, green: 0.04, blue: 0.04, alpha: 1.0).setFill()
        tilePath.fill()
        NSGraphicsContext.restoreGraphicsState()

        let strokeWidth = max(0.5, s * 0.005)
        let tileBorder = NSBezierPath(
            roundedRect: tileRect.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2),
            xRadius: max(0, tileRadius - strokeWidth / 2),
            yRadius: max(0, tileRadius - strokeWidth / 2)
        )
        tileBorder.lineWidth = strokeWidth
        NSColor(white: 1.0, alpha: 0.16).setStroke()
        tileBorder.stroke()

        if pixelSize >= 32 {
            let attrStr = NSAttributedString(string: label, attributes: textAttrs)
            let line = CTLineCreateWithAttributedString(attrStr)
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let textX = tileRect.minX + (tileRect.width - lineWidth) / 2.0
            let textY = tileRect.minY + (tileRect.height - font.capHeight) / 2.0

            ctx.saveGState()
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: textX, y: textY)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        } else {
            // At 16x16, crisp minimal white bars keep the tile motif legible
            let barW = tileRect.width * 0.56
            let barH = max(1.0, tileRect.height * 0.22)
            let barRect = CGRect(
                x: tileRect.midX - barW / 2,
                y: tileRect.midY - barH / 2,
                width: barW,
                height: barH
            )
            NSColor(white: 1.0, alpha: 0.92).setFill()
            NSBezierPath(roundedRect: barRect, xRadius: barH * 0.35, yRadius: barH * 0.35).fill()
        }
    }

    return rep.representation(using: .png, properties: [:])
}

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

for (filename, size) in specs {
    guard let data = renderIcon(pixelSize: size) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: outputDir.appendingPathComponent(filename))
}
print("Generated iconset at \(outputDir.path)")
