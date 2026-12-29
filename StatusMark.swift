import AppKit

/// Three stacked strands echo the eaves of a temple. Keep the mark a template
/// so macOS can adjust its contrast independently of the app's chosen theme.
final class StatusMark: NSView {
    private static let size = NSSize(width: 21, height: 18)
    private static let badge = NSRect(x: 14, y: 0, width: 7, height: 7)
    private static let plain = image(unread: false)
    private static let badged = image(unread: true)

    private static func image(unread: Bool) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(2.25)
            context.setLineCap(.round)
            for row in 0...2 {
                let y = CGFloat(row) * 4.6
                let inset = CGFloat(2 - row)
                context.move(to: CGPoint(x: 2 + inset, y: 5.2 + y))
                context.addCurve(to: CGPoint(x: 10.5, y: 2.8 + y),
                                 control1: CGPoint(x: 5 + inset, y: 7 + y),
                                 control2: CGPoint(x: 8, y: 2.8 + y))
                context.addCurve(to: CGPoint(x: 19 - inset, y: 5.2 + y),
                                 control1: CGPoint(x: 13, y: 2.8 + y),
                                 control2: CGPoint(x: 16 - inset, y: 7 + y))
                context.strokePath()
            }
            if unread {
                context.setBlendMode(.clear)
                context.fillEllipse(in: badge.insetBy(dx: -1.5, dy: -1.5))
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    func update(_ button: NSStatusBarButton, unread: Bool) {
        button.imagePosition = .imageLeading
        button.image = unread ? Self.badged : Self.plain
        if superview !== button {
            frame = button.bounds
            autoresizingMask = [.width, .height]
            button.addSubview(self)
        }
        isHidden = !unread
        needsDisplay = true
    }

    // A separate, click-through layer keeps the red out of the template tint.
    override var isFlipped: Bool { true }
    override var allowsVibrancy: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let button = superview as? NSStatusBarButton,
              let imageRect = button.cell?.imageRect(forBounds: button.bounds) else { return }
        let origin = convert(imageRect, from: button).origin
        NSColor(srgbRed: 1, green: 0.22, blue: 0.24, alpha: 1).setFill()
        NSBezierPath(ovalIn: Self.badge.offsetBy(dx: origin.x, dy: origin.y)).fill()
    }
}
