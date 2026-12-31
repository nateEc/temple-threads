import AppKit
import SwiftUI
import UserNotifications
import Combine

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
    @Published private(set) var issue: ServiceIssue? = .starting
    @Published private(set) var catalogWarning: String?
    @Published private(set) var watchingForNewChats = false
    private(set) var lastSuccess: Date?
    var online: Bool { issue == nil }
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
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.4"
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
        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged),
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
                self.testIfRequested()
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
        panel.dismissIfUnpinned()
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
        panel.dismissIfUnpinned()
        if let picker, picker.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            picker.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 623),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Side chats — Temple Threads"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        style(window, appearance.theme)
        let view = SideChatPicker(onLoad: { [weak self] entries in
            let current = try WatchList.load()
            let synced = try current.syncing(entries)
            if synced != current { self?.applySelection(removed: []) }
            return synced
        }, onSave: { [weak self] original, selected, modes, choices, watchNewThreads in
            let latest = try WatchList.load()
            var next = latest
            try next.apply(original: original, selected: selected, modes: modes,
                           choices: choices.map(\.chat), watchNewThreads: watchNewThreads)
            try next.save(replacing: latest)
            self?.applySelection(removed: latest.ids.subtracting(next.ids))
        }, onRead: { [weak self] in self?.markRead($0) }, close: { [weak window] in window?.close() })
        window.contentView = NSHostingView(rootView: Themed(store: appearance) { view }.environment(unread))
        window.contentMinSize = NSSize(width: 520, height: 370)
        window.center()
        picker = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func applySelection(removed: Set<String>) {
        selectionRevision += 1
        for id in removed {
            center.removeDeliveredNotifications(withIdentifiers: ["turn." + id, "test." + id])
        }
        unread.remove(removed)
        sessions.removeAll { removed.contains($0.id) }
        updateMenu()
        refresh()
    }

    func restoreWatchList() {
        panel.dismiss()
        let alert = NSAlert()
        alert.messageText = "Restore the previous watch list?"
        alert.informativeText = "This restores the last saved selection and Auto Watch settings. A copy of the unreadable file will be kept."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let restored = try WatchList.restore()
            let previous = unread.ids.union(sessions.map(\.id))
            errorMessage = nil
            applySelection(removed: previous.subtracting(restored.ids))
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func refresh() {
        appearance.refresh()
        guard !fetching else { return }
        fetching = true
        let revision = selectionRevision
        Task { @MainActor in
            defer {
                fetching = false
                if revision != selectionRevision { refresh() }
            }
            do {
                let current = try WatchList.load()
                var list = current
                var warning: String?
                if !current.chats.isEmpty || current.watchingForNewChats {
                    let entries = await Task.detached(priority: .utility) { try? CatalogEntry.read() }.value
                    guard revision == selectionRevision else { return }
                    if let entries {
                        do {
                            list = try current.syncing(entries)
                        } catch {
                            warning = "Can’t save new side chats. Check access to the watch list."
                        }
                    } else {
                        warning = "Can’t read the Codex catalog. Auto Watch and title updates are paused."
                    }
                }
                if warning != catalogWarning { catalogWarning = warning }
                if watchingForNewChats != list.watchingForNewChats { watchingForNewChats = list.watchingForNewChats }
                let request = URLRequest(url: dashboard.appendingPathComponent("status"),
                                         cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
                let (data, response) = try await client.data(for: request)
                guard revision == selectionRevision else { return }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let snapshot = try Snapshot.decode(data, status: status, version: version)
                guard snapshot.threads.map(\.id) == list.chats.map(\.id) else { throw ServiceIssue.wrongService }
                receive(snapshot, list: list)
            } catch {
                guard revision == selectionRevision else { return }
                let failure: ServiceIssue
                switch error {
                case let service as ServiceIssue: failure = service
                case WatchError.newer: failure = .newerList
                case is URLError: failure = .disconnected
                default: failure = .watchList
                }
                if issue != failure {
                    issue = failure
                    updateMenu()
                }
            }
        }
    }

    func receive(_ snapshot: Snapshot, list: WatchList) {
        lastSuccess = Date()
        if online && sessions == snapshot.threads { return }
        if !online { issue = nil }
        if sessions != snapshot.threads { sessions = snapshot.threads }
        if !unread.ids.isEmpty { unread.remove(unread.ids.subtracting(list.ids)) }
        testIfRequested()
        let events = unread.ingest(snapshot.threads, firstEligible: list.firstEligible)
        updateMenu()
        // Ask only for fresh results. Never replay a backlog when permission changes.
        guard !events.isEmpty else { return }
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
            DispatchQueue.main.async {
                for event in events where self.unread.ids.contains(event.id) {
                    guard let current = self.sessions.first(where: { $0.id == event.id }),
                          current.last?.id == event.last?.id else { continue }
                    self.send(current)
                }
            }
        }
    }

    func updateMenu() {
        if panel.isVisible {
            DispatchQueue.main.async { [weak self] in self?.panel.resizeToFit() }
        }
        guard let button = statusItem.button else { return }
        let status = issue?.message ?? "\(running) running"
        button.title = online ? " \(running)/\(sessions.count)" : " –"
        mark.update(button, unread: !unread.ids.isEmpty)
        button.toolTip = "\(status) · \(unread.ids.count) unread"
        button.setAccessibilityLabel("Temple Threads, \(status), \(unread.ids.count) unread")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panel.isVisible { toggle() }
        return false
    }

    @objc private func screenParametersChanged() {
        guard panel.isVisible else { return }
        guard panel.isPinned else { panel.dismiss(); return }
        // Recheck the saved frame after the display layout settles, without stealing focus.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible, self.panel.isPinned else { return }
            self.showMenu(takeFocus: false)
        }
    }

    @objc func toggle() {
        if panel.isVisible { panel.dismiss(); return }
        permissions()
        showMenu(takeFocus: true)
    }

    private func showMenu(takeFocus: Bool) {
        guard let button = statusItem.button else { return }
        panel.present(at: button, takeFocus: takeFocus) { height in
            Themed(store: self.appearance) {
                Panel(model: self, window: self.panel, maxListHeight: height)
            }
        }
    }

    func open(_ id: String) {
        guard let url = threadURL(id) else { return }
        panel.dismissIfUnpinned()
        if NSWorkspace.shared.open(url) {
            markRead(id)
        } else {
            errorMessage = "Could not open Codex."
        }
    }

    func markRead(_ id: String) {
        unread.markRead(id)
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
    @ObservedObject var window: MenuWindow
    let maxListHeight: CGFloat
    @Environment(\.threadTheme) private var theme
    private var ink: Color { theme.ink }
    private var accent: Color { theme.accent }
    @State private var hovering: String?

    private var listLimit: CGFloat {
        let hasDiagnostic = (model.issue != nil && model.issue != .starting) || model.catalogWarning != nil
        return hasDiagnostic ? max(80, maxListHeight - 100) : maxListHeight
    }

    @ViewBuilder private var statusMessage: some View {
        if let reason = model.issue, reason != .starting {
            diagnostic(reason.message, canRestore: reason == .watchList)
        } else if let warning = model.catalogWarning {
            diagnostic(warning)
        }
    }

    @ViewBuilder private var chatRows: some View {
        if model.sessions.isEmpty && model.online {
            Text(model.watchingForNewChats ? "Watching for new side chats…" : "No side chats selected")
                .font(theme.ui(11.5)).foregroundStyle(theme.muted)
        } else {
            sessionGroups
        }
    }

    @ViewBuilder private var errorMessage: some View {
        if let error = model.errorMessage { Text(error).font(theme.ui(11.5)).foregroundStyle(.orange) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack {
                    Text("Temple Threads").font(theme.ui(17, .semibold))
                    Spacer(minLength: 4)
                    Text(model.online ? "\(model.running) running" : model.issue == .starting ? "Connecting…" : "Reconnecting…")
                        .foregroundStyle(accent).fontWeight(.medium)
                }
                .frame(minHeight: 26)
                .overlay { if window.isPinned { MenuDragArea() } }
                HStack(spacing: 3) {
                    Button(action: window.togglePin) {
                        Image(systemName: window.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(window.isPinned ? accent : theme.muted)
                            .frame(width: 26, height: 26)
                            .background(accent.opacity(window.isPinned ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(window.isPinned ? "Unpin menu" : "Pin menu")
                    .help(window.isPinned ? "Unpin menu to close it when you click outside" : "Pin menu to keep it open")
                    Button(action: window.dismiss) {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.muted).frame(width: 24, height: 26).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Close menu")
                    .help("Close menu (Esc)")
                }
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
            if window.isPinned {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        statusMessage
                        chatRows
                        errorMessage
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(idealHeight: min(maxListHeight, max(80, CGFloat(listHeight)) + maxListHeight - listLimit))
            } else {
                statusMessage
                if CGFloat(listHeight) > listLimit {
                    ScrollView { chatRows }.frame(height: listLimit)
                } else {
                    chatRows
                }
                errorMessage
            }
            Divider()
            HStack(spacing: 16) {
                Button("Dashboard") { window.dismissIfUnpinned(); NSWorkspace.shared.open(dashboard) }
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
        .buttonStyle(.plain).padding(16)
        .frame(minWidth: window.isPinned ? 0 : 385, idealWidth: 385, maxWidth: window.isPinned ? .infinity : 385,
               maxHeight: window.isPinned ? .infinity : nil, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: !window.isPinned)
        .font(theme.ui(13)).foregroundStyle(ink).background(theme.background)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ink.opacity(0.17)))
    }

    private func diagnostic(_ message: String, canRestore: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(message, systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if !model.online, let last = model.lastSuccess {
                    Text("Last checked \(last.formatted(date: .omitted, time: .standard))")
                        .foregroundStyle(theme.muted)
                }
                Spacer(minLength: 3)
                if canRestore && FileManager.default.fileExists(atPath: WatchList.backup().path) {
                    Button("Restore…") { model.restoreWatchList() }
                }
                Button("Retry") { model.refresh() }
            }.foregroundStyle(theme.accent)
        }
        .padding(10).font(theme.ui(12)).background(ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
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
                        Text(!model.online ? "Unknown" : session.empty == true ? "No turns yet" :
                                session.state == "unknown" ? "Unknown" : unread ? session.last?.label ?? "Idle" : "Idle")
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
