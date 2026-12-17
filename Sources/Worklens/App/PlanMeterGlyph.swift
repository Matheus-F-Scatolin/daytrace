import AppKit

/// A8: the small meter beside the menu tally's Claude plan clause, as a template image, so the
/// menu tints it like its own text: the track faint, the fill solid.
enum PlanMeterGlyph {
    static let size = NSSize(width: 18, height: 6)

    static func image(fraction: Double, accessibilityDescription: String? = nil) -> NSImage {
        let fill = min(max(fraction, 0), 1)
        let image = NSImage(size: size, flipped: false) { rect in
            let radius = rect.height / 2
            NSColor.black.withAlphaComponent(0.28).setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            guard fill > 0 else { return true }
            // Never thinner than the track is tall, so a few percent still reads as a fill.
            let width = max(rect.height, rect.width * CGFloat(fill))
            NSColor.black.setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 0, y: 0, width: width, height: rect.height), xRadius: radius, yRadius: radius
            ).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }
}
