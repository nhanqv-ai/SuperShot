import Foundation
import CoreGraphics
import CoreText

/// Pure CoreText renderer for high-frequency overlay badges, pills, banners, and HUDs.
/// Uses statically cached immutable CTFont instances and CGColor values to completely bypass
/// AppKit's NSCoreTypesetter/NSAttributedString dynamic font bridging path that can throw
/// NSInvalidArgumentException inside TAttributes::ApplyFont during sustained drag redraws.
public enum OverlayTextRenderer {
    public enum Style {
        case dimensionBadge
        case quickCopyPill
        case instructionBanner
        case toolFeedbackHUD
    }

    public static let whiteColor: CGColor = CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)

    private static let cachedDimensionBadgeFont: CTFont = makeMonospacedCTFont(size: 11.0)
    private static let cachedQuickCopyPillFont: CTFont = makeSystemCTFont(size: 11.0, bold: true)
    private static let cachedInstructionBannerFont: CTFont = makeSystemCTFont(size: 13.0, bold: false)
    private static let cachedToolFeedbackHUDFont: CTFont = makeSystemCTFont(size: 12.0, bold: true)

    private static func makeMonospacedCTFont(size: CGFloat) -> CTFont {
        // Menlo-Regular is a static built-in macOS fixed-pitch font (non-variable),
        // avoiding SF Mono dynamic descriptor lookups inside CoreText TAttributes::ApplyFont.
        return CTFontCreateWithName("Menlo-Regular" as CFString, size, nil)
    }

    private static func makeSystemCTFont(size: CGFloat, bold: Bool) -> CTFont {
        let base = CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
        guard bold else { return base }
        return CTFontCreateCopyWithSymbolicTraits(base, size, nil, .boldTrait, .boldTrait) ?? base
    }

    public static func font(for style: Style) -> CTFont {
        switch style {
        case .dimensionBadge:
            return cachedDimensionBadgeFont
        case .quickCopyPill:
            return cachedQuickCopyPillFont
        case .instructionBanner:
            return cachedInstructionBannerFont
        case .toolFeedbackHUD:
            return cachedToolFeedbackHUDFont
        }
    }

    private static func makeLine(text: String, style: Style, color: CGColor) -> CTLine? {
        guard !text.isEmpty else { return nil }
        let attrs = [
            kCTFontAttributeName as String: font(for: style),
            kCTForegroundColorAttributeName as String: color
        ] as CFDictionary
        guard let attributed = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs) else {
            return nil
        }
        return CTLineCreateWithAttributedString(attributed)
    }

    public static func measure(text: String, style: Style) -> CGSize {
        guard let line = makeLine(text: text, style: style, color: whiteColor) else {
            return .zero
        }
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let rawWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let width = (rawWidth.isFinite && rawWidth > 0) ? ceil(rawWidth) : 0
        let rawHeight = ascent + descent
        let height = (rawHeight.isFinite && rawHeight > 0) ? ceil(rawHeight) : 0
        return CGSize(width: width, height: height)
    }

    public static func drawCentered(
        text: String,
        in rect: CGRect,
        style: Style,
        color: CGColor = whiteColor,
        context: CGContext,
        isFlipped: Bool = false
    ) {
        guard let line = makeLine(text: text, style: style, color: color) else { return }
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        guard width.isFinite else { return }

        let originX = rect.midX - width / 2.0
        drawLine(
            line,
            ascent: ascent,
            descent: descent,
            originX: originX,
            midY: rect.midY,
            context: context,
            isFlipped: isFlipped
        )
    }

    public static func drawLeftAligned(
        text: String,
        x: CGFloat,
        midY: CGFloat,
        style: Style,
        color: CGColor = whiteColor,
        context: CGContext,
        isFlipped: Bool = false
    ) {
        guard let line = makeLine(text: text, style: style, color: color) else { return }
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        guard width.isFinite else { return }

        drawLine(
            line,
            ascent: ascent,
            descent: descent,
            originX: x,
            midY: midY,
            context: context,
            isFlipped: isFlipped
        )
    }

    private static func drawLine(
        _ line: CTLine,
        ascent: CGFloat,
        descent: CGFloat,
        originX: CGFloat,
        midY: CGFloat,
        context: CGContext,
        isFlipped: Bool
    ) {
        context.saveGState()
        if isFlipped {
            let baselineY = midY + (ascent - descent) / 2.0
            context.translateBy(x: originX, y: baselineY)
            context.scaleBy(x: 1.0, y: -1.0)
            context.textMatrix = .identity
            context.textPosition = .zero
        } else {
            let baselineY = midY - (ascent - descent) / 2.0
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: originX, y: baselineY)
        }
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
