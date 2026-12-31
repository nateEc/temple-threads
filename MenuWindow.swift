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

/// Keep the title and resize edges reachable after a display is moved or unplugged.
func pinnedMenuFrame(_ saved: NSRect, visibleFrames: [NSRect], fallback: NSRect) -> NSRect {
    func overlap(_ screen: NSRect) -> CGFloat {
        let rect = screen.intersection(saved)
        return rect.isEmpty ? 0 : rect.width * rect.height
    }
    guard let visible = visibleFrames.max(by: { overlap($0) < overlap($1) }),
          overlap(visible) > 0 else { return fallback }
    let width = min(saved.width, visible.width)
    let height = min(saved.height, visible.height)
    return NSRect(x: min(max(saved.minX, visible.minX), visible.maxX - width),
                  y: min(max(saved.maxY - height, visible.minY), visible.maxY - height),
                  width: width, height: height)
}

final class MenuWindow: NSPanel, ObservableObject, NSWindowDelegate {
    override var canBecomeKey: Bool { true }
    private static let pinKey = "menuPinned"
    private static let frameKey = "menuPinnedFrame"
    private static let pinnedMinimum = NSSize(width: 320, height: 235)
    private let preferences: UserDefaults
    @Published private(set) var isPinned: Bool
    private var applyingLayout = false
    private var lastLayout: NSRect?
    private var dragging = false
    private var anchor = NSRect.zero
    private var targetScreen: NSScreen?
    private var menuHeight: CGFloat = 0

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        isPinned = preferences.bool(forKey: Self.pinKey)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        configurePin()
        delegate = self
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        title = "Temple Threads"
    }

    func togglePin() {
        isPinned.toggle()
        preferences.set(isPinned, forKey: Self.pinKey)
        configurePin()
        // Give the SwiftUI view a chance to switch between flexible and compact layout.
        DispatchQueue.main.async { [weak self] in self?.resizeToFit() }
        // After working in another app, unpinning must re-arm click-away dismissal.
        if !isPinned && isVisible && !isKeyWindow { makeKey() }
    }

    private func configurePin() {
        applyingLayout = true
        defer { applyingLayout = false }
        level = isPinned ? .floating : .popUpMenu
        isMovable = isPinned
        if isPinned {
            styleMask.insert(.resizable)
            minSize = Self.pinnedMinimum
        } else {
            minSize = .zero
            styleMask.remove(.resizable)
        }
    }

    private var savedFrame: NSRect? {
        guard isPinned, let value = preferences.string(forKey: Self.frameKey) else { return nil }
        let rect = NSRectFromString(value)
        guard rect.width >= Self.pinnedMinimum.width, rect.height >= Self.pinnedMinimum.height,
              rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite else { return nil }
        return rect
    }

    func dragHeader(grabbedAt offset: NSPoint, to pointer: NSPoint) {
        guard isPinned else { return }
        dragging = true
        setFrameOrigin(NSPoint(x: pointer.x - offset.x, y: pointer.y - offset.y))
    }

    func finishHeaderDrag() {
        guard dragging else { return }
        dragging = false
        rememberPlacement()
        resizeToFit()
    }

    func resetPlacement() {
        preferences.removeObject(forKey: Self.frameKey)
        resizeToFit()
    }

    private func rememberPlacement() {
        guard isPinned, isVisible, !applyingLayout, !dragging, !inLiveResize,
              frame != lastLayout else { return }
        lastLayout = frame
        preferences.set(NSStringFromRect(frame), forKey: Self.frameKey)
    }

    func windowDidMove(_ notification: Notification) { rememberPlacement() }
    func windowDidEndLiveResize(_ notification: Notification) { rememberPlacement() }

    func present<Content: View>(at button: NSStatusBarButton, takeFocus: Bool = true,
                                @ViewBuilder content: (CGFloat) -> Content) {
        guard let window = button.window, let screen = window.screen ?? NSScreen.main else {
            dismiss()
            return
        }
        anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        targetScreen = screen
        menuHeight = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness, anchor.height)
        let top = min(screen.visibleFrame.maxY, screen.frame.maxY - menuHeight, anchor.minY)
        let available = top - screen.visibleFrame.minY
        let host = NSHostingView(rootView: content(min(390, max(90, available - 196))))
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
        resizeToFit()
        if takeFocus { makeKeyAndOrderFront(nil) }
    }

    func resizeToFit() {
        guard !inLiveResize, !dragging, let targetScreen, let contentView else { return }
        let saved = savedFrame
        var size = saved?.size ?? contentView.intrinsicContentSize
        if isPinned {
            size.width = max(Self.pinnedMinimum.width, size.width)
            size.height = max(Self.pinnedMinimum.height, size.height)
        }
        let anchored = menuFrame(content: size, screen: targetScreen.frame, visible: targetScreen.visibleFrame,
                                 anchor: anchor, menuHeight: menuHeight)
        let newFrame = saved.map {
            pinnedMenuFrame($0, visibleFrames: NSScreen.screens.map(\.visibleFrame), fallback: anchored)
        } ?? anchored
        applyingLayout = true
        defer { applyingLayout = false }
        if frame != newFrame { setFrame(newFrame, display: true) }
        lastLayout = frame
    }

    func dismissIfUnpinned() {
        if !isPinned { dismiss() }
    }

    func dismiss() {
        guard contentView != nil else { return }
        finishHeaderDrag()
        contentView = nil
        targetScreen = nil
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        finishHeaderDrag()
        // The status button handles its own click, including toggling a visible menu off.
        if !anchor.contains(NSEvent.mouseLocation) { dismissIfUnpinned() }
    }

    override func cancelOperation(_ sender: Any?) { dismiss() }
    override func performClose(_ sender: Any?) { dismiss() }
}

/// Only the non-interactive part of the header handles a window drag.
struct MenuDragArea: NSViewRepresentable {
    final class Header: NSView {
        private var grabOffset: NSPoint?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                grabOffset = nil
                (window as? MenuWindow)?.resetPlacement()
            } else {
                grabOffset = event.locationInWindow
            }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let grabOffset, let panel = window as? MenuWindow else { return }
            panel.dragHeader(grabbedAt: grabOffset, to: panel.convertPoint(toScreen: event.locationInWindow))
        }
        override func mouseUp(with event: NSEvent) {
            grabOffset = nil
            (window as? MenuWindow)?.finishHeaderDrag()
        }
    }

    func makeNSView(context: Context) -> Header {
        let view = Header()
        view.toolTip = "Drag to move · Double-click to reset position and size"
        return view
    }
    func updateNSView(_ view: Header, context: Context) {}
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
