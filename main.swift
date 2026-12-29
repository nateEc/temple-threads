import AppKit
import SwiftUI
import UserNotifications
import Combine

struct Turn: Decodable, Equatable {
    let id: String
    let status: String
    let duration: Int?

    var label: String {
        switch status {
        case "completed": return "Completed"
        case "interrupted": return "Interrupted"
        case "failed": return "Failed"
        default: return "Idle"
        }
    }
}

struct Session: Decodable, Identifiable, Equatable {
    let id, title, parent, group, state: String
    let started: Double?
    let last: Turn?
}

struct Snapshot: Decodable {
    let threads: [Session]
}

let dashboard = URL(string: "http://127.0.0.1:8764/")!
let center = UNUserNotificationCenter.current()
let defaults = UserDefaults.standard

func threadURL(_ id: String) -> URL? {
    guard UUID(uuidString: id) != nil else { return nil }
    return URL(string: "codex://threads/" + id)
}

func duration(_ seconds: Int) -> String {
    if seconds >= 3600 { return "\(seconds / 3600)h \(seconds / 60 % 60)m" }
    if seconds >= 60 { return "\(seconds / 60)m \(seconds % 60)s" }
    return "\(max(0, seconds))s"
}

func notification(for session: Session, test: Bool = false) -> UNNotificationRequest {
    let content = UNMutableNotificationContent()
    content.title = session.title
    let result = test ? "Test notification" : session.last?.label ?? "Idle"
    let time = test ? nil : session.last?.duration
    content.subtitle = result + (time.map { " · " + duration($0 / 1000) } ?? "")
    content.body = session.group
    content.sound = .default
    content.categoryIdentifier = "SESSION"
    content.userInfo = ["threadID": session.id]
    content.threadIdentifier = session.id
    return UNNotificationRequest(identifier: (test ? "test." : "turn.") + session.id,
                                 content: content, trigger: nil)
}

final class Monitor: NSObject, ObservableObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    @Published var sessions: [Session] = []
    @Published var online = false
    let unread = UnreadState()
    @Published var permission: UNAuthorizationStatus = .notDetermined
    @Published var errorMessage: String?
    var running: Int { sessions.filter { $0.state == "running" }.count }
    var permitted: Bool { permission == .authorized || permission == .provisional }
    private var statusItem: NSStatusItem!
    private let mark = StatusMark(frame: .zero)
    private let panel = MenuWindow()
    let appearance = AppearanceStore()
    private var picker: NSWindow?
    private var settings: NSWindow?
    private var themeObserver: AnyCancellable?
    private var selectionRevision = 0
    private var fetching = false
    private var queued: [String: Session] = [:]
    private let client = URLSession(configuration: .ephemeral)

    func applicationDidFinishLaunching(_ note: Notification) {
        center.delegate = self
        appearance.refresh(force: true)
        themeObserver = appearance.$theme.sink { [weak self] theme in
            guard let self else { return }
            for window in [self.picker, self.settings].compactMap({ $0 }) {
                self.style(window, theme)
            }
            DispatchQueue.main.async { [weak self] in self?.panel.resizeToFit() }
        }
        let menu = NSMenu()
        let edit = NSMenu(title: "Edit")
        for (title, selector, key) in [
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a")
        ] {
            edit.addItem(withTitle: title, action: selector, keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        menu.addItem(editItem)
        editItem.submenu = edit
        let file = NSMenu(title: "File")
        // Use the responder chain so the search field can keep keyboard focus.
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let fileItem = NSMenuItem()
        menu.addItem(fileItem)
        fileItem.submenu = file
        let preferences = file.addItem(withTitle: "Appearance…", action: #selector(manageAppearance), keyEquivalent: ",")
        preferences.target = self
        NSApp.mainMenu = menu
        let action = UNNotificationAction(identifier: "OPEN", title: "Open Thread", options: .foreground)
        center.setNotificationCategories([UNNotificationCategory(identifier: "SESSION", actions: [action],
                                                                  intentIdentifiers: [], options: [])])
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        statusItem.button?.sendAction(on: .leftMouseDown)
        NotificationCenter.default.addObserver(self, selector: #selector(hideMenu),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        updateMenu()
        permissions(request: true)
        if defaults.bool(forKey: "openPicker") {
            defaults.removeObject(forKey: "openPicker")
            manageChats()
        }
        refresh()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.permissions() }
    }

    func permissions(request: Bool = false) {
        center.getNotificationSettings { settings in
            if request && settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.sound, .alert]) { _, _ in self.permissions() }
                return
            }
            DispatchQueue.main.async {
                if self.permission != settings.authorizationStatus {
                    self.permission = settings.authorizationStatus
                    defaults.set(self.permission.rawValue, forKey: "notificationAuthorization")
                }
                if self.permitted {
                    for session in self.queued.values { self.send(session) }
                    self.queued.removeAll()
                    self.testIfRequested()
                }
            }
        }
    }

    func testIfRequested() {
        guard permitted, let first = sessions.first, defaults.bool(forKey: "testOnLaunch") else { return }
        defaults.removeObject(forKey: "testOnLaunch")
        send(first, test: true)
    }

    func send(_ session: Session, test: Bool = false) {
        center.add(notification(for: session, test: test)) { error in
            DispatchQueue.main.async {
                self.errorMessage = error?.localizedDescription
                if test {
                    defaults.set(error?.localizedDescription ?? "accepted", forKey: "lastTest")
                }
            }
        }
    }

    private func style(_ window: NSWindow, _ theme: ThreadTheme) {
        window.appearance = theme.appearance
        window.backgroundColor = NSColor(theme.background)
    }

    @objc func manageAppearance() {
        panel.dismiss()
        appearance.reloadFonts()
        appearance.refresh(force: true)
        if let settings, settings.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            settings.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 746, height: 556),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Appearance — Temple Threads"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        style(window, appearance.theme)
        let store = appearance
        let host = NSHostingView(rootView: Themed(store: store) { [weak window] in
            AppearanceView(store: store, close: { [weak window] in window?.close() })
        })
        // AppKit would otherwise size the window to the full scrollable palette list.
        host.sizingOptions = []
        window.contentView = host
        window.contentMinSize = NSSize(width: 700, height: 535)
        window.center()
        settings = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func manageChats() {
        panel.dismiss()
        if let picker, picker.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            picker.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 704, height: 623),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Side chats — Temple Threads"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        style(window, appearance.theme)
        let view = SideChatPicker(onSave: { [weak self] before, after in
            self?.applySelection(before: before, after: after)
        }, close: { [weak window] in window?.close() })
        window.contentView = NSHostingView(rootView: Themed(store: appearance) { view }.environment(unread))
        window.contentMinSize = NSSize(width: 520, height: 370)
        window.center()
        picker = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func applySelection(before: [SideChat], after: [SideChat]) {
        selectionRevision += 1
        let ids = Set(after.map(\.id))
        let removed = Set(before.map(\.id)).subtracting(ids)
        for id in removed {
            queued.removeValue(forKey: id)
            center.removeDeliveredNotifications(withIdentifiers: ["turn." + id, "test." + id])
        }
        unread.remove(removed)
        sessions.removeAll { removed.contains($0.id) }
        updateMenu()
        refresh()
    }

    func refresh() {
        appearance.refresh()
        guard !fetching else { return }
        fetching = true
        let revision = selectionRevision
        let request = URLRequest(url: dashboard.appendingPathComponent("status"),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        client.dataTask(with: request) { data, response, _ in
            let snapshot = data.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
            DispatchQueue.main.async {
                self.fetching = false
                if revision != self.selectionRevision {
                    self.refresh()
                    return
                }
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let snapshot else {
                    if self.online {
                        self.online = false
                        self.updateMenu()
                    }
                    return
                }
                self.receive(snapshot)
            }
        }.resume()
    }

    func receive(_ snapshot: Snapshot) {
        if online && sessions == snapshot.threads { return }
        if !online { online = true }
        if sessions != snapshot.threads { sessions = snapshot.threads }
        testIfRequested()
        for session in snapshot.threads where session.state != "unknown" {
            // Record the badge even when macOS alerts are disabled.
            guard unread.observe(id: session.id, lastTurnID: session.last?.id) else { continue }
            if permitted { send(session) }
            else { queued[session.id] = session }
        }
        updateMenu()
    }

    func updateMenu() {
        if panel.isVisible {
            DispatchQueue.main.async { [weak self] in self?.panel.resizeToFit() }
        }
        guard let button = statusItem.button else { return }
        let status = online ? "\(running) running" : "Reconnecting"
        button.title = online ? " \(running)/\(sessions.count)" : " –"
        mark.update(button, unread: !unread.ids.isEmpty)
        button.toolTip = "\(status) · \(unread.ids.count) unread"
        button.setAccessibilityLabel("Temple Threads, \(status), \(unread.ids.count) unread")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isVisible { toggle() }
        return false
    }

    @objc func hideMenu() { panel.dismiss() }

    @objc func toggle() {
        if panel.isVisible { panel.dismiss(); return }
        permissions()
        guard let button = statusItem.button else { return }
        panel.present(at: button, model: self)
    }

    func open(_ id: String) {
        guard let url = threadURL(id) else { return }
        panel.dismiss()
        if NSWorkspace.shared.open(url) {
            markRead(id)
        } else {
            errorMessage = "Could not open Codex."
        }
    }

    func markRead(_ id: String) {
        unread.markRead(id)
        queued.removeValue(forKey: id)
        center.removeDeliveredNotifications(withIdentifiers: ["turn." + id, "test." + id])
        updateMenu()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler finish: @escaping (UNNotificationPresentationOptions) -> Void) {
        finish([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler finish: @escaping () -> Void) {
        DispatchQueue.main.async {
            defer { finish() }
            if [UNNotificationDefaultActionIdentifier, "OPEN"].contains(response.actionIdentifier),
               let id = response.notification.request.content.userInfo["threadID"] as? String {
                self.open(id)
                defaults.set(id, forKey: "lastNotificationClick")
            }
        }
    }
}

struct Panel: View {
    @ObservedObject var model: Monitor
    let maxListHeight: CGFloat
    @Environment(\.threadTheme) private var theme
    private var ink: Color { theme.ink }
    private var accent: Color { theme.accent }
    @State private var hovering: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Temple Threads").font(theme.ui(17, .semibold))
                Spacer()
                Text(model.online ? "\(model.running) running" : "Reconnecting…")
                    .foregroundStyle(accent).fontWeight(.medium)
            }.lineLimit(1).minimumScaleFactor(0.7)
            HStack {
                Button { model.manageChats() } label: {
                    Label("Add side chats…", systemImage: "plus.circle").foregroundStyle(accent)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                Button { model.manageAppearance() } label: {
                    Label("Appearance…", systemImage: "paintpalette")
                        .font(theme.ui(12, .medium)).foregroundStyle(theme.muted)
                }.help("Appearance (⌘,)")
            }.lineLimit(1).minimumScaleFactor(0.7)
            if model.sessions.isEmpty && model.online {
                Text("No side chats selected").font(theme.ui(11.5))
            } else if CGFloat(listHeight) > maxListHeight {
                ScrollView { sessionGroups }.frame(height: maxListHeight)
            } else {
                sessionGroups
            }
            if let error = model.errorMessage { Text(error).font(theme.ui(11.5)).foregroundStyle(.orange) }
            Divider()
            HStack(spacing: 16) {
                Button("Dashboard") { model.hideMenu(); NSWorkspace.shared.open(dashboard) }
                if model.permitted {
                    Button("Test alert") {
                        if let session = model.sessions.first { model.send(session, test: true) }
                    }.disabled(model.sessions.isEmpty)
                } else {
                    Button("Allow notifications…") {
                        if model.permission == .notDetermined { model.permissions(request: true) }
                        else if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.local.temple-threads") {
                            NSWorkspace.shared.open(url)
                        }
                    }.foregroundStyle(accent)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }.font(theme.ui(12, .medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .buttonStyle(.plain).padding(16).frame(width: 385).fixedSize(horizontal: false, vertical: true)
        .font(theme.ui(13)).foregroundStyle(ink).background(theme.background)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ink.opacity(0.17)))
    }

    private var listHeight: Int {
        model.sessions.count * 38 + Set(model.sessions.map(\.parent)).count * 38
    }

    private var sessionGroups: some View {
        VStack(alignment: .leading, spacing: 12) {
            let grouped = Dictionary(grouping: model.sessions, by: \.parent)
            ForEach(model.sessions.filter { $0.id == grouped[$0.parent]?.first?.id }) { first in
                VStack(alignment: .leading, spacing: 3) {
                    Button { model.open(first.parent) } label: {
                        HStack {
                            Image(systemName: "arrow.triangle.branch")
                            Text(first.group).lineLimit(1)
                            Image(systemName: "arrow.up.right").font(.caption2)
                        }.font(theme.ui(12, .medium))
                    }.foregroundStyle(ink.opacity(0.78)).padding(.bottom, 3)
                    ForEach(grouped[first.parent] ?? []) { session in
                        row(session)
                    }
                }
            }
        }
    }

    func row(_ session: Session) -> some View {
        let active = model.online && session.state == "running"
        let unread = model.unread.ids.contains(session.id)
        return HStack(spacing: 0) {
            if unread {
                Button { model.markRead(session.id) } label: {
                    UnreadDot().frame(width: 25, height: 35).contentShape(Rectangle())
                }
                .accessibilityLabel("Mark \(session.title) as read")
                .help("Mark as read")
            }
            Button { model.open(session.id) } label: {
                HStack(spacing: 8) {
                    if !unread {
                        Circle().fill(ink.opacity(0.22)).frame(width: 6, height: 6)
                            .frame(width: 8).accessibilityHidden(true)
                    }
                    Text(session.title).fontWeight(.medium).lineLimit(1)
                    Spacer()
                    if active {
                        if let started = session.started {
                            Text(Date(timeIntervalSince1970: started), style: .timer)
                                .font(theme.code(13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                                .multilineTextAlignment(.trailing).frame(width: min(115, CGFloat(theme.values.codeSize) * 6))
                        }
                        RunningIndicator(color: theme.accent).frame(width: 13, height: 13).accessibilityLabel("Running")
                    } else {
                        Text(!model.online || session.state == "unknown" ? "Unknown" :
                                unread ? session.last?.label ?? "Idle" : "Idle")
                            .font(theme.ui(11.5)).foregroundStyle(unread ? accent : ink.opacity(0.73))
                    }
                }
                .padding(.leading, unread ? 0 : 9).padding(.trailing, 9).frame(height: 35)
                .contentShape(Rectangle())
            }
            .accessibilityValue(unread ? "Unread" : "")
        }
        .background(hovering == session.id ? ink.opacity(0.16) : ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .onHover { inside in hovering = inside ? session.id : nil }
        .contextMenu {
            if unread {
                Button("Mark as read", systemImage: "checkmark") { model.markRead(session.id) }
            }
        }
    }
}

let app = NSApplication.shared
let monitor = Monitor()
app.delegate = monitor
app.setActivationPolicy(.accessory)
app.run()
