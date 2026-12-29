import AppKit
import SwiftUI

// AppKit screen coordinates grow upwards, even when a screen is stacked above another.
func menuFrame(content: NSSize, screen: NSRect, visible: NSRect, anchor: NSRect,
               menuHeight: CGFloat) -> NSRect {
    let gap: CGFloat = 8
    let top = min(visible.maxY, screen.maxY - menuHeight, anchor.minY) - gap
    let width = min(ceil(content.width), visible.width - 2 * gap)
    let height = min(ceil(content.height), top - visible.minY - gap)
    let left = min(max(floor(anchor.midX - width / 2), visible.minX + gap), visible.maxX - width - gap)
    return NSRect(x: left, y: floor(top - height), width: width, height: height)
}

final class MenuWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    private var anchor = NSRect.zero
    private var targetScreen: NSScreen?
    private var menuHeight: CGFloat = 0

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        title = "Temple Threads"
    }

    func present(at button: NSStatusBarButton, model: Monitor) {
        guard let window = button.window, let screen = window.screen ?? NSScreen.main else { return }
        anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        targetScreen = screen
        menuHeight = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness, anchor.height)
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - menuHeight, anchor.minY)
        let available = top - screen.visibleFrame.minY
        let host = NSHostingView(rootView: Themed(store: model.appearance) {
            Panel(model: model, maxListHeight: min(390, max(90, available - 196)))
        })
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
        resizeToFit()
        makeKeyAndOrderFront(nil)
    }

    func resizeToFit() {
        guard let targetScreen, let contentView else { return }
        let newFrame = menuFrame(content: contentView.fittingSize, screen: targetScreen.frame,
                                 visible: targetScreen.visibleFrame, anchor: anchor, menuHeight: menuHeight)
        if frame != newFrame { setFrame(newFrame, display: true) }
    }

    func dismiss() {
        guard contentView != nil else { return }
        contentView = nil
        targetScreen = nil
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        // The status button handles its own click, including toggling a visible menu off.
        if !anchor.contains(NSEvent.mouseLocation) { dismiss() }
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }
}

// A compositor animation keeps the rest of the menu layout out of the frame loop.
struct RunningIndicator: NSViewRepresentable {
    let color: Color
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 13, height: 13))
        view.wantsLayer = true
        let ring = CAShapeLayer()
        ring.frame = view.bounds
        ring.path = CGPath(ellipseIn: view.bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = NSColor(color).cgColor
        ring.lineWidth = 2
        ring.lineCap = .round
        ring.strokeEnd = 0.72
        view.layer?.addSublayer(ring)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            rotation.fromValue = 0
            rotation.toValue = -Double.pi * 2
            rotation.duration = 0.9
            rotation.repeatCount = .infinity
            ring.add(rotation, forKey: "spin")
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view.layer?.sublayers?.first as? CAShapeLayer)?.strokeColor = NSColor(color).cgColor
    }
}
