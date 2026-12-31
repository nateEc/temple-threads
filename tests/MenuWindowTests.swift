import AppKit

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
        menu.resignKey()
        precondition(!menu.isVisible && menu.contentView !== content)

        show(menu)
        menu.togglePin()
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
        precondition(reopened.contentView === content)
        reopened.resignKey()
        precondition(!reopened.isVisible && !MenuWindow(preferences: preferences).isPinned)

        print("Menu focus, pin persistence, unpinning and explicit dismissal passed")
    }
}
