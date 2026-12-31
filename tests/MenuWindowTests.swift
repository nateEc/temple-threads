import AppKit
import SwiftUI

@main
struct MenuWindowTests {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let suite = "MenuTests." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }

        let menu = MenuWindow(preferences: preferences)
        // Exercise AppKit's real visible state without displaying a test window to the user.
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
        func show(_ panel: MenuWindow) {
            panel.alphaValue = 0
            panel.contentView = content
            panel.setContentSize(content.frame.size)
            panel.orderFront(nil)
            precondition(panel.isVisible)
        }
        show(menu)
        precondition(!menu.isPinned)
        precondition(!menu.styleMask.contains(.resizable))
        menu.resignKey()
        precondition(!menu.isVisible && menu.contentView !== content)

        show(menu)
        menu.togglePin()
        guard menu.isMovable && menu.styleMask.contains(.resizable) else {
            print("Pinned panel does not allow movement and resizing")
            exit(1)
        }
        menu.resignKey()
        menu.dismissIfUnpinned()
        precondition(menu.isVisible && menu.contentView === content && menu.isPinned && !menu.hidesOnDeactivate)
        menu.dismiss()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(!menu.isVisible && menu.isPinned)
        show(menu)
        menu.cancelOperation(nil)
        precondition(!menu.isVisible && menu.contentView !== content && menu.isPinned)

        let reopened = MenuWindow(preferences: preferences)
        precondition(reopened.isPinned)
        show(reopened)
        reopened.performClose(nil)
        precondition(!reopened.isVisible && reopened.contentView !== content && reopened.isPinned)
        show(reopened)
        reopened.togglePin()
        precondition(!reopened.styleMask.contains(.resizable))
        precondition(reopened.contentView === content)
        reopened.resignKey()
        precondition(!reopened.isVisible && !MenuWindow(preferences: preferences).isPinned)

        checkPlacement(preferences: preferences)
        print("Menu focus, pinned placement, resizing, reset and explicit dismissal passed")
    }

    @MainActor private static func checkPlacement(preferences: UserDefaults) {
        let left = NSRect(x: -1450, y: 100, width: 1450, height: 880)
        let right = NSRect(x: 0, y: 0, width: 1360, height: 730)
        let fallback = NSRect(x: 900, y: 320, width: 385, height: 400)
        let saved = NSRect(x: -915, y: 200, width: 520, height: 430)
        precondition(pinnedMenuFrame(saved, visibleFrames: [right, left], fallback: fallback) == saved)
        precondition(pinnedMenuFrame(saved, visibleFrames: [right], fallback: fallback) == fallback)
        let oversized = NSRect(x: 200, y: -40, width: 1550, height: 950)
        precondition(pinnedMenuFrame(oversized, visibleFrames: [right], fallback: fallback) == right)

        guard let screen = NSScreen.main else { return }
        let area = screen.visibleFrame
        let item = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 50, height: 22))
        let bar = NSWindow(contentRect: NSRect(x: area.midX, y: area.maxY - 25, width: 50, height: 22),
                           styleMask: .borderless, backing: .buffered, defer: false)
        bar.contentView = item
        func panel() -> MenuWindow {
            let window = MenuWindow(preferences: preferences)
            window.alphaValue = 0
            if !window.isPinned { window.togglePin() }
            window.present(at: item, takeFocus: false) { _ in
                Color.clear.frame(idealWidth: 385, idealHeight: 360)
            }
            window.orderFront(nil)
            return window
        }
        let first = panel()
        let initial = first.frame
        precondition(initial.width == 385 && initial.height == 360)
        let adjusted = NSRect(x: area.minX + 24, y: area.minY + 70, width: 448, height: 314)
        first.setFrame(adjusted, display: false)
        first.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification))
        first.resizeToFit()
        precondition(first.frame == adjusted)
        first.dismiss()

        let second = panel()
        precondition(second.frame == adjusted)
        let moved = adjusted.offsetBy(dx: 37, dy: 29)
        second.dragHeader(grabbedAt: NSPoint(x: 50, y: 260), to: NSPoint(x: moved.minX + 50, y: moved.minY + 260))
        second.resizeToFit()
        precondition(second.frame == moved)
        second.finishHeaderDrag()
        second.resizeToFit()
        precondition(second.frame == moved)
        second.togglePin()
        second.resizeToFit()
        precondition(second.frame == initial)
        second.togglePin()
        second.resizeToFit()
        precondition(second.frame == moved)
        second.resetPlacement()
        precondition(second.frame == initial)
        second.dismiss()
        let reset = panel()
        precondition(reset.frame == initial)
        reset.dismiss()
    }
}
