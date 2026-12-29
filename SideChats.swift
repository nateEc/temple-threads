import Foundation
import SwiftUI

struct Candidate: Identifiable {
    let chat: SideChat
    let activity: String
    let created: String
    let details: String
    private let searchText: String
    var id: String { chat.id }

    private static let day = Date.FormatStyle(date: .abbreviated, time: .omitted)
        .locale(Locale(identifier: "en_US"))
    private static let shortDay = Date.FormatStyle().month(.abbreviated).day()
        .locale(Locale(identifier: "en_US"))
    private static let clock = Date.VerbatimFormatStyle(
        format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
        timeZone: .current, calendar: .current)

    init(chat: SideChat, date: Date?, createdAt: Date? = nil) {
        self.chat = chat
        var info = [chat.title, chat.group]
        if let date {
            let day = date.formatted(Self.day)
            let time = date.formatted(Self.clock)
            if Calendar.current.isDateInToday(date) { activity = "Today, \(time)" }
            else if Calendar.current.isDateInYesterday(date) { activity = "Yesterday" }
            else { activity = day }
            info.append("Last active \(day) at \(time)")
        } else { activity = "—" }
        if let createdAt {
            let thisYear = Calendar.current.isDate(createdAt, equalTo: .now, toGranularity: .year)
            created = createdAt.formatted(thisYear ? Self.shortDay : Self.day)
            info.append("Created \(createdAt.formatted(Self.day)) at \(createdAt.formatted(Self.clock))")
        } else { created = "" }
        details = (info + [chat.id]).joined(separator: "\n")
        searchText = [chat.title, chat.group, chat.id, chat.parent,
                      createdAt?.formatted(Self.day) ?? ""].joined(separator: "\n").lowercased()
    }

    func matches(_ term: String) -> Bool {
        searchText.contains(term)
    }

    static func catalog(_ entries: [CatalogEntry]) -> [Candidate] {
        entries.map { entry in
            Candidate(chat: entry.chat,
                      date: entry.active > 0 ? Date(timeIntervalSince1970: entry.active) : nil,
                      createdAt: entry.created > 0 ? Date(timeIntervalSince1970: entry.created) : nil)
        }
    }
}

struct ChatGroup: Identifiable {
    let id: String
    let title: String
    let chats: [Candidate]

    static func grouped(_ entries: [Candidate]) -> [ChatGroup] {
        // The query returns newest first. Keep that order for both levels.
        let children = Dictionary(grouping: entries, by: { $0.chat.parent })
        var seen = Set<String>()
        return entries.compactMap { entry in
            let parent = entry.chat.parent
            guard seen.insert(parent).inserted, let items = children[parent] else { return nil }
            return ChatGroup(id: parent, title: entry.chat.group, chats: items)
        }
    }

}

struct SideChatPicker: View {
    @Environment(\.threadTheme) private var theme
    @Environment(UnreadState.self) private var unread
    let onLoad: ([CatalogEntry]) throws -> WatchList
    let onSave: (WatchList, Set<String>, [String: WatchMode], [Candidate], Bool) throws -> Void
    let onRead: (String) -> Void
    let close: () -> Void
    @State private var choices: [Candidate] = []
    @State private var groups: [ChatGroup] = []
    @State private var matchingGroups: [ChatGroup] = []
    @State private var expanded = Set<String>()
    @State private var collapsedMatches = Set<String>()
    @State private var term = ""
    @State private var original = WatchList()
    @State private var modes: [String: WatchMode] = [:]
    @State private var watchNewThreads = true
    @State private var implicitNew = Set<String>()
    @State private var selected = Set<String>()
    @State private var search = ""
    @State private var trackedOnly = false
    @State private var position = ScrollPosition(edge: .top)
    @State private var message: String?
    @State private var ready = false
    @State private var compact = false
    @FocusState private var typing: Bool

    private var activityWidth: CGFloat { compact ? 104 : theme.metaWidth }

    private func filter(_ value: String) {
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // A pasted link can point at either level of the tree.
        let normalized = query.firstMatch(of: #/[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}/#)
            .map { String($0.0) } ?? query
        guard normalized != term else { return }
        term = normalized
        collapsedMatches.removeAll()
        // Rebuild in activity order using only the children that actually matched.
        matchingGroups = term.isEmpty ? [] : ChatGroup.grouped(choices.filter { $0.matches(normalized) })
    }

    private func load() async {
        ready = false
        message = nil
        do {
            let raw = try await Task.detached(priority: .userInitiated) { try CatalogEntry.read() }.value
            let watchList = try onLoad(raw)
            let tracked = watchList.chats
            let (entries, sections) = await Task.detached(priority: .userInitiated) {
                var catalog = Candidate.catalog(raw)
                let available = Set(catalog.map(\.id))
                for chat in tracked where !available.contains(chat.id) {
                    catalog.append(Candidate(chat: chat, date: nil))
                }
                return (catalog, ChatGroup.grouped(catalog))
            }.value
            choices = entries
            groups = sections
            term = ""
            filter(search)
            original = watchList
            modes = watchList.modes
            watchNewThreads = watchList.watchNewThreads
            implicitNew.removeAll()
            selected = Set(tracked.map(\.id))
            ready = true
            typing = true
        } catch {
            message = "Could not load local side chats. \(error.localizedDescription)"
        }
    }

    private func save() {
        do {
            try onSave(original, selected, modes, choices, watchNewThreads)
            close()
        } catch {
            message = "Could not save changes. \(error.localizedDescription)"
        }
    }

    private func select(_ item: Candidate, checked: Bool) {
        let parent = item.chat.parent
        if checked {
            selected.insert(item.id)
            // Picking the first chat starts watching future siblings. Preserve a
            // previous manual choice, including one made before this edit.
            if modes[parent] == nil && !original.chats.contains(where: { $0.parent == parent }) {
                modes[parent] = .new
                implicitNew.insert(parent)
            }
        } else {
            selected.remove(item.id)
            // Undo an incidental default, but never disable an explicit rule.
            if implicitNew.contains(parent),
               !choices.contains(where: { $0.chat.parent == parent && selected.contains($0.id) }) {
                modes.removeValue(forKey: parent)
                implicitNew.remove(parent)
            }
        }
    }

    private func setMode(_ mode: WatchMode, for parent: String) {
        implicitNew.remove(parent)
        modes[parent] = mode
        if mode == .all {
            // A search narrows the displayed rows, not the scope of the rule.
            selected.formUnion(choices.lazy.filter { $0.chat.parent == parent }.map(\.id))
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ThreadMark()
            Text("Side chats")
                .font(theme.title).foregroundStyle(theme.strong)
                .fixedSize().accessibilityAddTraits(.isHeader)
            Spacer(minLength: 10)
            searchField.frame(maxWidth: 352)
        }
        .padding(.top, 6).padding(.bottom, 12)
        .padding(.horizontal, theme.gutter)
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Button { typing = true } label: {
                Image(systemName: "magnifyingglass").font(theme.symbol)
                    .foregroundStyle(typing ? theme.ink : theme.muted)
            }
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityLabel("Focus search")
            .help("Search by main thread, side chat, date, link or ID (⌘F)")
            TextField("Search side chats and main threads", text: $search,
                      prompt: Text("Search by title, link or ID").foregroundColor(theme.muted))
                .textFieldStyle(.plain).font(theme.body).foregroundStyle(theme.strong)
                .focused($typing).focusEffectDisabled()
                .onChange(of: search) { _, value in filter(value) }
                .onSubmit { typing = false }
                .onExitCommand {
                    if search.isEmpty { close() } else { clearSearch() }
                }
            if search.isEmpty {
                Text("⌘F").font(theme.caption)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.line))
                    .fixedSize().accessibilityHidden(true)
            } else {
                Button { clearSearch() } label: {
                    Image(systemName: "xmark.circle.fill").font(theme.symbol)
                        .frame(width: 24, height: 34).contentShape(Rectangle())
                }
                .accessibilityLabel("Clear search").help("Clear search (Esc)")
                .keyboardShortcut(.cancelAction)
            }
        }
        .buttonStyle(.plain).foregroundStyle(theme.muted)
        .padding(.leading, 13).padding(.trailing, 10)
        .frame(height: 38)
        .background(theme.search, in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(typing ? theme.focus : theme.line, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle()).onTapGesture { typing = true }
    }

    private func clearSearch() {
        search = ""
        typing = true
    }

    private func tab(_ title: String, count: Int, selectedOnly: Bool) -> some View {
        let active = trackedOnly == selectedOnly
        return Button {
            trackedOnly = selectedOnly
        } label: {
            HStack(spacing: 7) {
                Text(title).font(theme.tab).lineLimit(1).minimumScaleFactor(0.8)
                Text(count, format: .number)
                    .font(theme.counter).monospacedDigit()
                    .frame(minWidth: 10).padding(.horizontal, 6).frame(height: 19)
                    .background((active ? theme.accent : theme.ink).opacity(active ? 0.13 : 0.09),
                                in: Capsule())
            }
            .foregroundStyle(active ? theme.accent : theme.muted)
            .frame(height: 44).contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                Capsule().fill(theme.accent).frame(height: 2).opacity(active ? 1 : 0)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(selectedOnly ? "2" : "1", modifiers: .command)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(selectedOnly ? "Show selected side chats (⌘2)" : "Browse main threads (⌘1)")
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            HStack(spacing: compact ? 12 : 20) {
                tab("All threads", count: groups.count, selectedOnly: false)
                tab("Selected", count: selected.count, selectedOnly: true)
            }
            Spacer(minLength: 0)
            if !term.isEmpty && (!compact || trackedOnly) {
                let count = trackedOnly ? filteredSelection.count : matchingGroups.reduce(0) { $0 + $1.chats.count }
                Text(count == 1 ? "1 match" : "\(count) matches")
                    .lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 8)
            }
            if !trackedOnly {
                Text("Auto Watch")
                    .lineLimit(1).minimumScaleFactor(0.8).frame(width: theme.watchWidth)
                    .help("Choose which side chats to watch in each main thread")
            }
            HStack(spacing: 5) {
                if compact && !trackedOnly && !term.isEmpty {
                    let count = matchingGroups.reduce(0) { $0 + $1.chats.count }
                    Text(count == 1 ? "1 match" : "\(count) matches")
                } else {
                    Image(systemName: "clock").accessibilityHidden(true)
                    Text("Last active")
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: activityWidth, alignment: .trailing)
            .help("Sorted by recent side chat activity")
        }
        .font(theme.caption).foregroundStyle(theme.muted)
        .padding(.horizontal, theme.gutter)
        .background(alignment: .bottom) { PickerRule() }
    }

    private var filteredSelection: [Candidate] {
        choices.filter { selected.contains($0.id) && (term.isEmpty || $0.matches(term)) }
    }

    private func choiceRow(_ item: Candidate, showParent: Bool, last: Bool = false) -> some View {
        let checked = selected.contains(item.id)
        let isUnread = unread.ids.contains(item.id)
        let details = isUnread ? "Unread\n" + item.details : item.details
        let binding = Binding<Bool>(get: { selected.contains(item.id) }, set: { select(item, checked: $0) })
        return Button { binding.wrappedValue.toggle() } label: {
            HStack(spacing: 0) {
                if !showParent {
                    BranchLine(last: last, checked: checked)
                        .frame(width: 32).padding(.leading, 26)
                        .accessibilityHidden(true)
                }
                HStack(spacing: 12) {
                    CheckBox(checked: checked)
                    if isUnread { Color.clear.frame(width: 8, height: 8) }
                    VStack(alignment: .leading, spacing: 4) {
                        MatchTitle(text: item.chat.title, term: term)
                            .font(theme.body)
                            .foregroundStyle(checked ? theme.strong : theme.ink)
                            .lineLimit(1)
                        if showParent {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.turn.down.right")
                                MatchTitle(text: item.chat.group, term: term).lineLimit(1)
                            }.font(theme.caption).foregroundStyle(theme.muted)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        if !item.created.isEmpty {
                            Text(compact ? item.created : "Created \(item.created)")
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        activityLabel(item.activity)
                    }
                    .font(theme.caption).monospacedDigit().foregroundStyle(theme.muted).layoutPriority(1)
                }
                .padding(.horizontal, 12)
                .frame(height: showParent ? 61 : 44)
                .background {
                    if checked && !showParent {
                        RoundedRectangle(cornerRadius: 9).fill(theme.accent.opacity(0.072)).padding(.vertical, 2)
                    }
                }
                .overlay(alignment: .bottom) {
                    if showParent { PickerRule().padding(.leading, 41).padding(.trailing, 12) }
                }
            }
            .frame(height: showParent ? 61 : 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle(leading: showParent ? 0 : 58))
        .accessibilityRepresentation {
            Toggle(isOn: binding) { Text(details) }
        }
        .help(details)
        .overlay(alignment: .leading) {
            // Keep the dot's hit target separate from the selection toggle.
            if isUnread {
                Button { onRead(item.id) } label: {
                    UnreadDot().frame(width: 28, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, (showParent ? 0 : 58) + 30)
                .accessibilityLabel("Mark \(item.chat.title) as read")
                .help("Mark as read")
            }
        }
    }

    private func activityLabel(_ value: String) -> some View {
        Text(value).font(theme.code()).lineLimit(1).minimumScaleFactor(0.45)
            .frame(width: activityWidth - 10, alignment: .trailing).padding(.leading, 10)
    }

    private func groupHeader(_ group: ChatGroup, isOpen: Bool) -> some View {
        let count = group.chats.count
        let marked = group.chats.count { selected.contains($0.id) }
        let hasUnread = !isOpen && !unread.ids.isEmpty && group.chats.contains { unread.ids.contains($0.id) }
        let quantity = term.isEmpty
            ? (count == 1 ? "1 chat" : "\(count) chats")
            : (count == 1 ? "1 match" : "\(count) matches")
        let activity = group.chats.first?.activity ?? "—"
        return Button {
            if term.isEmpty {
                if isOpen { expanded.remove(group.id) } else { expanded.insert(group.id) }
            } else {
                if isOpen { collapsedMatches.insert(group.id) } else { collapsedMatches.remove(group.id) }
            }
        } label: {
            HStack(spacing: 0) {
                DisclosureArrow(expanded: isOpen).frame(width: 12).padding(.trailing, 12)
                if !compact {
                    Image(systemName: isOpen ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                        .font(theme.symbol)
                        .foregroundStyle(isOpen ? theme.accent : theme.muted)
                        .frame(width: 20).padding(.trailing, 11)
                }
                MatchTitle(text: group.title, term: term)
                    .font(theme.thread).foregroundStyle(theme.strong).lineLimit(1)
                if hasUnread { UnreadDot().padding(.leading, 6) }
                Spacer(minLength: 10)
                HStack(spacing: 4) {
                    if marked > 0 {
                        Image(systemName: "checkmark").font(theme.tick)
                        Text("\(marked) / \(count)")
                    } else {
                        Text(quantity)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(marked > 0 ? theme.accent : theme.muted)
                .frame(width: compact ? 60 : 70, alignment: .trailing)
                .padding(.trailing, (compact ? 6 : 12) + theme.watchWidth)
                activityLabel(activity)
            }
            .font(theme.caption).monospacedDigit().foregroundStyle(theme.muted)
            .frame(height: 49).padding(.horizontal, 12)
            .background(theme.ink.opacity(isOpen ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .bottom) {
                if !isOpen { PickerRule().padding(.leading, compact ? 36 : 67).padding(.trailing, 12) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
        .accessibilityLabel("\(group.title), \(quantity), \(marked) selected, last active \(activity)")
        .accessibilityValue(isOpen ? "Expanded" : (hasUnread ? "Collapsed, unread side chats" : "Collapsed"))
        .help(group.title + "\n" + group.id)
        .overlay(alignment: .trailing) {
            WatchControl(
                group: group.title,
                count: term.isEmpty ? count : groups.first { $0.id == group.id }?.chats.count ?? count,
                mode: modes[group.id] ?? .manual,
                choose: { setMode($0, for: group.id) }
            )
            .padding(.trailing, activityWidth + 12)
        }
    }

    private var emptyState: some View {
        let searching = !term.isEmpty
        return VStack(spacing: 10) {
            Image(systemName: searching ? "magnifyingglass" : "bubble.left.and.bubble.right")
                .font(theme.title).foregroundStyle(theme.muted)
            Text(searching ? "No matching side chats" : (trackedOnly ? "No side chats selected" : "No side chats yet"))
                .font(theme.thread)
            if searching {
                Button("Clear search", action: clearSearch)
            } else if trackedOnly {
                Button("Browse all threads") { trackedOnly = false }
            } else {
                Text("Side chats you create in Codex will appear here.").foregroundStyle(theme.muted)
            }
        }
        .buttonStyle(.plain).tint(theme.accent)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var chatList: some View {
        let sections = term.isEmpty ? groups : matchingGroups
        let tracked = trackedOnly ? filteredSelection : []
        if trackedOnly ? tracked.isEmpty : sections.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if trackedOnly {
                        ForEach(tracked) { item in
                            choiceRow(item, showParent: true)
                        }
                    } else {
                        ForEach(sections) { group in
                            let isOpen = term.isEmpty ? expanded.contains(group.id) : !collapsedMatches.contains(group.id)
                            groupHeader(group, isOpen: isOpen)
                            if isOpen {
                                ForEach(group.chats) { item in
                                    let last = item.id == group.chats.last?.id
                                    choiceRow(item, showParent: false, last: last)
                                        .padding(.bottom, last ? 8 : 0)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, theme.gutter - 12).padding(.vertical, 6)
            }
            .id(trackedOnly)
            .scrollPosition($position)
            .onChange(of: term) { position.scrollTo(edge: .top) }
        }
    }

    private var newThreadDefault: some View {
        Toggle(isOn: $watchNewThreads) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill").font(theme.symbol)
                    .foregroundStyle(watchNewThreads ? theme.accent : theme.muted)
                Text("Auto-watch new main threads").font(theme.tab)
                if !compact {
                    Text("Includes the first side chat").font(theme.caption).foregroundStyle(theme.muted)
                }
                Spacer(minLength: 4)
            }.lineLimit(1).minimumScaleFactor(0.8)
        }
        .toggleStyle(.switch).controlSize(.small)
        .accessibilityLabel("Auto-watch new main threads")
        .help("Watch every side chat under newly created main threads. Existing groups keep their settings.")
        .padding(.horizontal, theme.gutter).frame(height: 40)
        .background(theme.dock).overlay(alignment: .top) { PickerRule() }
    }

    private var footer: some View {
        let previous = Set(original.chats.map(\.id))
        let additions = selected.subtracting(previous).count
        let removals = previous.subtracting(selected).count
        let initialModes = original.modes
        let changed = watchNewThreads != original.watchNewThreads ||
            modes.contains { id, mode in (initialModes[id] ?? .manual) != mode }
        let dirty = additions + removals > 0 || changed
        let count = groups.count { group in group.chats.contains { selected.contains($0.id) } }
        let chats = selected.count == 1 ? "1 chat" : "\(selected.count) chats"
        let threads = count == 1 ? "1 thread" : "\(count) threads"
        let changes = [additions > 0 ? "\(additions) added" : nil,
                       removals > 0 ? "\(removals) removed" : nil,
                       changed ? "Auto Watch updated" : nil].compactMap { $0 }
        return HStack(spacing: 10) {
            if ready {
                Image(systemName: selected.isEmpty ? "bell.slash" : "bell.badge")
                    .font(theme.symbol).foregroundStyle(dirty ? theme.accent : theme.ink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(selected.isEmpty ? "No chats selected" : "\(chats) in \(threads)")
                        .font(theme.tab)
                    if dirty {
                        Text(changes.joined(separator: ", "))
                            .font(theme.caption).foregroundStyle(theme.muted)
                    }
                }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 6)
            Button("Cancel", action: close)
                .keyboardShortcut(search.isEmpty ? .cancelAction : nil)
                .buttonStyle(PickerActionStyle())
            Button(action: save) {
                HStack(spacing: 10) {
                    Text("Save changes")
                    Text("⌘S").font(theme.counter).opacity(0.72).accessibilityHidden(true)
                }
            }
            .keyboardShortcut("s", modifiers: .command)
            .buttonStyle(PickerActionStyle(primary: true))
            .disabled(!ready || !dirty)
        }
        .padding(.horizontal, theme.gutter).frame(height: 70)
        .background(theme.dock).overlay(alignment: .top) { PickerRule() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            tabs
            if let message {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(message)
                    if !ready {
                        Button("Retry") { Task { await load() } }.buttonStyle(PickerActionStyle())
                    }
                }
                .foregroundStyle(theme.warningColor).padding(.horizontal, theme.gutter).padding(.vertical, 8)
            }
            if ready {
                chatList
            } else if message == nil {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach([0.54, 0.68, 0.43, 0.6], id: \.self) { fraction in
                        HStack(spacing: 14) {
                            Circle().frame(width: 16, height: 16)
                            Capsule().frame(width: 320 * fraction, height: 11)
                            Spacer()
                            Capsule().frame(width: 64, height: 10)
                        }.frame(height: 49)
                    }
                    Spacer()
                }
                .foregroundStyle(theme.line).padding(.horizontal, theme.gutter)
                .accessibilityElement(children: .ignore).accessibilityLabel("Loading side chats")
            } else {
                Spacer()
            }
            if ready { newThreadDefault }
            footer
        }
        .frame(minWidth: 520, minHeight: 370)
        .onGeometryChange(for: Bool.self) { $0.size.width < 620 } action: { compact = $0 }
        .foregroundStyle(theme.ink).tint(theme.accent).background(theme.background)
        .task { await load() }
    }
}

private struct WatchControl: View {
    @Environment(\.threadTheme) private var theme
    let group: String
    let count: Int
    let mode: WatchMode
    let choose: (WatchMode) -> Void
    @State private var open = false

    private var compactLabel: String {
        switch mode {
        case .manual: return "Manual"
        case .new: return "New"
        case .all: return "All"
        }
    }

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 5) {
                if mode != .manual {
                    Image(systemName: "bolt.fill").font(theme.tick)
                }
                Text(compactLabel).lineLimit(1).minimumScaleFactor(0.78)
                    .font(mode == .manual ? theme.caption : theme.counter)
                Image(systemName: "chevron.down").font(theme.tick)
            }
            .foregroundStyle(mode == .manual ? theme.muted : theme.accent)
            .frame(width: theme.watchWidth - 12, height: 27)
            .background((mode == .manual ? theme.ink.opacity(0.055) : theme.accent.opacity(0.11)),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
        .frame(width: theme.watchWidth)
        .accessibilityLabel("Auto Watch for \(group)")
        .accessibilityValue(compactLabel)
        .help("Auto Watch for \(group)")
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Auto Watch").font(theme.thread).foregroundStyle(theme.strong)
                    .padding(.horizontal, 10).padding(.top, 6)
                Text(group).font(theme.caption).foregroundStyle(theme.muted)
                    .lineLimit(1).padding(.horizontal, 10).padding(.bottom, 6)
                PickerRule().padding(.horizontal, 10).padding(.bottom, 3)
                option(.manual, "Manual", "Watch only the chats you select.")
                option(.new, "New side chats", "Keep your picks and add future chats.")
                option(.all, "All side chats", count == 1
                    ? "Add this chat and all future chats."
                    : "Add all \(count) chats and all future chats.")
            }
            .padding(10).frame(width: 320, alignment: .leading)
            .background(theme.background)
        }
    }

    private func option(_ value: WatchMode, _ title: String, _ detail: String) -> some View {
        Button {
            choose(value)
            open = false
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(theme.tab).foregroundStyle(value == mode ? theme.accent : theme.strong)
                    Text(detail).font(theme.caption).foregroundStyle(theme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if value == mode {
                    Image(systemName: "checkmark").font(theme.tab).foregroundStyle(theme.accent)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(theme.accent.opacity(mode == value ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
        .accessibilityAddTraits(value == mode ? .isSelected : [])
    }
}

private extension ThreadTheme {
    var search: Color { ink.opacity(0.055) }
    var line: Color { ink.opacity(0.16) }
    var focus: Color { ink.opacity(0.55) }
    var dock: Color { dark ? Color.black.opacity(0.095) : ink.opacity(0.035) }
    var warningColor: Color { dark ? Color(red: 1, green: 0.74, blue: 0.52) : Color(red: 0.64, green: 0.24, blue: 0.05) }
    var title: Font { ui(25, .semibold) }
    var tab: Font { ui(13, .semibold) }
    var thread: Font { ui(14, .semibold) }
    var body: Font { ui(13.5) }
    var caption: Font { ui(12) }
    var counter: Font { ui(11.5, .semibold) }
    var symbol: Font { .system(size: 15, weight: .medium) }
    var tick: Font { .system(size: 10, weight: .bold) }
    var gutter: CGFloat { 24 }
    var watchWidth: CGFloat { 98 }
    var metaWidth: CGFloat { min(162, max(110, CGFloat(values.codeSize) * 9.2)) }
}

private struct PickerRule: View {
    @Environment(\.threadTheme) private var theme
    var body: some View { Rectangle().fill(theme.line).frame(height: 0.5) }
}

private struct ThreadMark: View {
    @Environment(\.threadTheme) private var theme
    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: 5, y: 7))
                path.addLine(to: CGPoint(x: 5, y: 21))
                path.addQuadCurve(to: CGPoint(x: 11, y: 27), control: CGPoint(x: 5, y: 27))
                path.addLine(to: CGPoint(x: 16, y: 27))
                path.move(to: CGPoint(x: 5, y: 9))
                path.addLine(to: CGPoint(x: 14, y: 9))
            }.stroke(theme.ink, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            Circle().fill(theme.background).overlay(Circle().stroke(theme.ink, lineWidth: 2.1))
                .frame(width: 7, height: 7).offset(x: 1.5, y: 3.5)
            Image(systemName: "bubble.left.fill").resizable().scaledToFit()
                .foregroundStyle(theme.ink).frame(width: 20, height: 18).offset(x: 13, y: 1)
            Circle().fill(theme.fill).frame(width: 16, height: 16)
                .overlay(Image(systemName: "checkmark").font(theme.tick).foregroundStyle(theme.onFill))
                .offset(x: 15, y: 19)
        }
        .frame(width: 34, height: 36).accessibilityHidden(true)
    }
}

private struct MatchTitle: View {
    @Environment(\.threadTheme) private var theme
    let text: String
    let term: String
    var body: some View {
        if !term.isEmpty, let range = text.range(of: term, options: .caseInsensitive) {
            let match = Text(String(text[range])).foregroundColor(theme.accent).bold()
            Text("\(text[..<range.lowerBound])\(match)\(text[range.upperBound...])")
        } else {
            Text(verbatim: text)
        }
    }
}

private struct BranchLine: View {
    @Environment(\.threadTheme) private var theme
    let last, checked: Bool

    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 20, y: 0))
            p.addLine(to: CGPoint(x: 20, y: last ? 13 : 44))
            p.move(to: CGPoint(x: 20, y: 13))
            p.addQuadCurve(to: CGPoint(x: 29, y: 22), control: CGPoint(x: 20, y: 22))
            p.addLine(to: CGPoint(x: 32, y: 22))
        }
        .stroke(theme.ink.opacity(0.27), lineWidth: 1.15)
        .overlay(alignment: .trailing) {
            Capsule().fill(checked ? theme.accent : theme.muted)
                .frame(width: 4, height: 4).offset(x: 2)
        }
    }
}

private struct DisclosureArrow: View {
    @Environment(\.threadTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let expanded: Bool

    var body: some View {
        Image(systemName: "chevron.right").font(theme.counter)
            .foregroundStyle(expanded ? theme.ink : theme.muted)
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: expanded)
    }
}

private struct CheckBox: View {
    @Environment(\.threadTheme) private var theme
    let checked: Bool

    var body: some View {
        let box = RoundedRectangle(cornerRadius: 4.5)
        box.fill(theme.fill.opacity(checked ? 1 : 0))
            .overlay {
                if checked {
                    Image(systemName: "checkmark").font(theme.tick).foregroundStyle(theme.onFill)
                } else {
                    box.strokeBorder(theme.muted.opacity(0.75), lineWidth: 1.2)
                }
            }.frame(width: 16, height: 16)
    }
}

struct PickerRowStyle: ButtonStyle {
    @Environment(\.threadTheme) private var theme
    var leading: CGFloat = 0
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 9)
                    .fill(theme.ink.opacity(configuration.isPressed ? 0.13 : (hover ? 0.065 : 0)))
                    .padding(.vertical, leading > 0 ? 2 : 0)
                    .padding(.leading, leading)
            }
            .onHover { hover = $0 }
    }
}

struct PickerActionStyle: ButtonStyle {
    @Environment(\.threadTheme) private var theme
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let surface = primary && enabled ? theme.fill : theme.ink.opacity(hover && enabled ? 0.12 : 0.065)
        let ink = enabled ? (primary ? theme.onFill : theme.ink) : theme.muted
        return configuration.label
            .font(theme.tab).foregroundStyle(ink)
            .padding(.horizontal, 16).frame(height: 35)
            .background(surface, in: RoundedRectangle(cornerRadius: 10))
            .brightness(primary && hover && enabled ? 0.07 : 0)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}
