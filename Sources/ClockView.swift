import Cocoa
import CoreText

@MainActor
final class ClockView: NSView {
    static let padH: CGFloat = 10
    static let padTop: CGFloat = 8
    static let padBottom: CGFloat = 12

    private static let tileColor = NSColor(srgbRed: 0.04, green: 0.04, blue: 0.04, alpha: 1.0)
    private static let upperTileColor = NSColor(srgbRed: 0.085, green: 0.085, blue: 0.085, alpha: 1.0)
    private static let borderColor = NSColor(white: 1.0, alpha: 0.12)
    private static let highlightColor = NSColor(white: 1.0, alpha: 0.05)
    private static let shadowColor = NSColor(white: 0.0, alpha: 0.35)
    private static let secShadowHaloColor = NSColor(white: 0.0, alpha: 0.65).cgColor
    private static let secShadowDropColor = NSColor(white: 0.0, alpha: 0.50).cgColor

    var hourText: String = "00"
    var minuteText: String = "00"
    var secondText: String = "00"
    var showSeconds: Bool = false
    var isBold: Bool = false
    var clockSize: ClockSize = .medium
    var menuProvider: (() -> NSMenu)?

    // Cached fonts & attributes
    private var cachedSize: ClockSize?
    private var cachedIsBold: Bool?
    private var cachedMainFont: NSFont!
    private var cachedSecFont: NSFont!
    private var cachedMainAttrs: [NSAttributedString.Key: Any]!
    private var cachedSecAttrs: [NSAttributedString.Key: Any]!

    // Cached CoreText lines & widths
    private var cachedHourText: String?
    private var cachedHourLine: CTLine?
    private var cachedHourWidth: CGFloat = 0

    private var cachedMinuteText: String?
    private var cachedMinuteLine: CTLine?
    private var cachedMinuteWidth: CGFloat = 0

    private var cachedSecondText: String?
    private var cachedSecondLine: CTLine?

    // Pre-baked static 2-tile card background (shadow + fill + shading + border)
    private var cachedCardBg: CGImage?
    private var cachedBgBoundsSize: NSSize = .zero
    private var cachedBgScale: CGFloat = 0
    private var cachedBgClockSize: ClockSize?

    static func visualSize(for size: ClockSize, showSeconds: Bool) -> NSSize {
        let baseWidth = 2 * size.tileWidth + size.tileGap
        let width = showSeconds ? (baseWidth + size.secondsGap + size.secondsAreaWidth) : baseWidth
        return NSSize(width: width, height: size.tileHeight)
    }

    static func windowSize(for size: ClockSize, showSeconds: Bool) -> NSSize {
        let visual = visualSize(for: size, showSeconds: showSeconds)
        return NSSize(width: visual.width + padH * 2, height: visual.height + padTop + padBottom)
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuProvider?()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        invalidateBackgroundCache()
        needsDisplay = true
    }

    private func invalidateBackgroundCache() {
        cachedCardBg = nil
        cachedBgBoundsSize = .zero
        cachedBgScale = 0
        cachedBgClockSize = nil
    }

    private func ensureFonts() {
        guard cachedSize != clockSize || cachedIsBold != isBold else { return }
        cachedSize = clockSize
        cachedIsBold = isBold

        let weight: NSFont.Weight = isBold ? .bold : .regular
        let mainFont = NSFont.monospacedDigitSystemFont(ofSize: clockSize.fontSize, weight: weight)
        let secFont = NSFont.monospacedDigitSystemFont(
            ofSize: clockSize.secondsFontSize,
            weight: isBold ? .bold : .medium
        )

        cachedMainFont = mainFont
        cachedSecFont = secFont
        cachedMainAttrs = [.font: mainFont, .foregroundColor: NSColor.white]
        cachedSecAttrs = [.font: secFont, .foregroundColor: NSColor.white]

        cachedHourText = nil
        cachedMinuteText = nil
        cachedSecondText = nil
    }

    private func ensureHourLine() -> (CTLine, CGFloat) {
        if cachedHourText != hourText || cachedHourLine == nil {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: hourText, attributes: cachedMainAttrs))
            cachedHourLine = line
            cachedHourWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            cachedHourText = hourText
        }
        return (cachedHourLine!, cachedHourWidth)
    }

    private func ensureMinuteLine() -> (CTLine, CGFloat) {
        if cachedMinuteText != minuteText || cachedMinuteLine == nil {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: minuteText, attributes: cachedMainAttrs))
            cachedMinuteLine = line
            cachedMinuteWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            cachedMinuteText = minuteText
        }
        return (cachedMinuteLine!, cachedMinuteWidth)
    }

    private func ensureSecondLine() -> CTLine {
        if cachedSecondText != secondText || cachedSecondLine == nil {
            cachedSecondLine = CTLineCreateWithAttributedString(NSAttributedString(string: secondText, attributes: cachedSecAttrs))
            cachedSecondText = secondText
        }
        return cachedSecondLine!
    }

    private func ensureBackgroundImage(scale: CGFloat) -> CGImage? {
        if let image = cachedCardBg,
           cachedBgBoundsSize == bounds.size,
           cachedBgScale == scale,
           cachedBgClockSize == clockSize {
            return image
        }

        let pixelW = max(1, Int((bounds.width * scale).rounded()))
        let pixelH = max(1, Int((bounds.height * scale).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let bgCtx = CGContext(
                  data: nil,
                  width: pixelW,
                  height: pixelH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        bgCtx.scaleBy(x: scale, y: scale)
        let nsBgCtx = NSGraphicsContext(cgContext: bgCtx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsBgCtx

        for index in 0..<2 {
            let tileRect = NSRect(
                x: Self.padH + CGFloat(index) * (clockSize.tileWidth + clockSize.tileGap),
                y: Self.padBottom,
                width: clockSize.tileWidth,
                height: clockSize.tileHeight
            )
            let tilePath = NSBezierPath(
                roundedRect: tileRect,
                xRadius: clockSize.cornerRadius,
                yRadius: clockSize.cornerRadius
            )

            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = Self.shadowColor
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.shadowBlurRadius = clockSize.shadowBlur
            shadow.set()
            Self.tileColor.setFill()
            tilePath.fill()
            NSGraphicsContext.restoreGraphicsState()

            bgCtx.saveGState()
            tilePath.addClip()
            Self.upperTileColor.setFill()
            NSRect(x: tileRect.minX, y: tileRect.midY, width: tileRect.width, height: tileRect.height / 2.0).fill()
            Self.tileColor.setFill()
            NSRect(x: tileRect.minX, y: tileRect.minY, width: tileRect.width, height: tileRect.height / 2.0).fill()
            bgCtx.restoreGState()

            let borderRect = tileRect.insetBy(dx: 0.5, dy: 0.5)
            let borderRadius = max(0, clockSize.cornerRadius - 0.5)
            let borderPath = NSBezierPath(
                roundedRect: borderRect,
                xRadius: borderRadius,
                yRadius: borderRadius
            )
            borderPath.lineWidth = 1.0
            Self.borderColor.setStroke()
            borderPath.stroke()
        }

        NSGraphicsContext.restoreGraphicsState()

        let image = bgCtx.makeImage()
        cachedCardBg = image
        cachedBgBoundsSize = bounds.size
        cachedBgScale = scale
        cachedBgClockSize = clockSize
        return image
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        ensureFonts()
        let scale = window?.backingScaleFactor ?? 2.0
        func snap(_ value: CGFloat) -> CGFloat {
            (value * scale).rounded() / scale
        }

        if let bgImage = ensureBackgroundImage(scale: scale) {
            ctx.draw(bgImage, in: bounds)
        }

        let (hourLine, hourWidth) = ensureHourLine()
        let (minuteLine, minuteWidth) = ensureMinuteLine()
        let lines: [(CTLine, CGFloat)] = [(hourLine, hourWidth), (minuteLine, minuteWidth)]
        let thickness = clockSize.dividerThickness

        for (index, pair) in lines.enumerated() {
            let (line, lineWidth) = pair
            let tileRect = NSRect(
                x: Self.padH + CGFloat(index) * (clockSize.tileWidth + clockSize.tileGap),
                y: Self.padBottom,
                width: clockSize.tileWidth,
                height: clockSize.tileHeight
            )
            let textX = tileRect.minX + (tileRect.width - lineWidth) / 2.0
            let textY = tileRect.minY + (tileRect.height - cachedMainFont.capHeight) / 2.0

            ctx.saveGState()
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: textX, y: textY)
            CTLineDraw(line, ctx)
            ctx.restoreGState()

            let lineY = snap(tileRect.midY - thickness / 2.0)
            let lineRect = NSRect(
                x: tileRect.minX + 1.0,
                y: lineY,
                width: tileRect.width - 2.0,
                height: thickness
            )
            NSColor.black.setFill()
            lineRect.fill()

            let hairlineRect = NSRect(
                x: tileRect.minX + 1.0,
                y: snap(lineRect.minY - 0.5),
                width: tileRect.width - 2.0,
                height: 0.5
            )
            Self.highlightColor.setFill()
            hairlineRect.fill()
        }

        if showSeconds {
            let minuteTileRect = NSRect(
                x: Self.padH + clockSize.tileWidth + clockSize.tileGap,
                y: Self.padBottom,
                width: clockSize.tileWidth,
                height: clockSize.tileHeight
            )
            let secLine = ensureSecondLine()
            let secX = minuteTileRect.maxX + clockSize.secondsGap
            let secY = minuteTileRect.maxY - clockSize.secondsTopOffset - cachedSecFont.capHeight

            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 2.0, color: Self.secShadowHaloColor)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: secX, y: secY)
            CTLineDraw(secLine, ctx)
            ctx.restoreGState()

            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3.5, color: Self.secShadowDropColor)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: secX, y: secY)
            CTLineDraw(secLine, ctx)
            ctx.restoreGState()
        }
    }
}
