import Foundation
import SwiftUI

struct Candidate: Identifiable {
    let chat: SideChat
    let activity: String
    let created: String
    let createdAt: Date?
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
        self.createdAt = createdAt
        var info = [chat.title, chat.path.map(\.title).joined(separator: " › ")]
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
        let ancestry = chat.path.flatMap { [$0.title, $0.id] }
        searchText = ([chat.title, chat.id, createdAt?.formatted(Self.day) ?? ""] + ancestry)
            .joined(separator: "\n").lowercased()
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

/// Search and Selected keep the ancestors for context without treating them as matches.
struct PickerTree {
    let tree: ThreadTree
    let items: [String: Candidate]
    let activity: [String: String]
    let branches: Set<String>

    init(_ choices: [Candidate], term: String = "", selected: Set<String>? = nil) {
        let matches = choices.filter {
            (selected?.contains($0.id) ?? true) && (term.isEmpty || $0.matches(term))
        }
        items = Dictionary(matches.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        tree = ThreadTree(matches.map(\.chat))
        let rows = tree.rows()
        branches = Set(rows.lazy.filter(\.hasChildren).map(\.id))
        // Catalog order is most recently active first, including nested results.
        var latest: [String: String] = [:]
        for item in matches where latest[item.chat.root.id] == nil {
            latest[item.chat.root.id] = item.activity
        }
        activity = latest
    }
}

/// Apply to the full catalog, including rows hidden by a search or collapsed parent.
/// A closer branch override continues to own its descendants.
struct PickerDraft {
    private(set) var selected: Set<String>
    private(set) var modes: [String: WatchMode]
    private var implicitNew = Set<String>()
    private let newCutoffs: [String: TimeInterval]
    private(set) var excluded: Set<String>

    init(_ list: WatchList = WatchList()) {
        newCutoffs = list.newCutoffs
        selected = list.ids
        modes = list.modes
        excluded = list.excludedIDs
    }

    mutating func select(_ item: Candidate, checked: Bool, original: WatchList, choices: [Candidate]) {
        let root = item.chat.root.id
        if checked {
            selected.insert(item.id)
            excluded.remove(item.id)
            if item.chat.ruleOwner(in: modes) == nil && !original.chats.contains(where: { $0.root.id == root }) {
                modes[root] = .new
                implicitNew.insert(root)
            }
        } else {
            selected.remove(item.id)
            excluded.insert(item.id)
            if implicitNew.contains(root),
               !choices.contains(where: { $0.chat.root.id == root && selected.contains($0.id) }) {
                modes.removeValue(forKey: root)
                implicitNew.remove(root)
            }
        }
    }

    mutating func setMode(_ mode: WatchMode?, for parent: String, choices: [Candidate]) {
        implicitNew.remove(parent)
        let previous = modes
        modes[parent] = mode
        guard mode == .all || mode == nil else { return }
        // Restoring inheritance only affects chats previously owned by this branch.
        let scope = mode == nil ? previous : modes
        for item in choices {
            guard item.chat.ruleOwner(in: scope) == parent else { continue }
            if mode == nil {
                guard !excluded.contains(item.id), let owner = item.chat.ruleOwner(in: modes) else { continue }
                // Preview the same catch-up as the next poll, while the user
                // can still uncheck individual chats before saving.
                if modes[owner] != .all {
                    guard modes[owner] == .new, let cutoff = newCutoffs[owner],
                          let created = item.createdAt, created.timeIntervalSince1970 > cutoff else { continue }
                }
            }
            selected.insert(item.id)
            excluded.remove(item.id)
        }
    }
}

struct SideChatPicker: View {
    @Environment(\.threadTheme) private var theme
    @Environment(UnreadState.self) private var unread
    let onLoad: ([CatalogEntry]) throws -> WatchList
    let onSave: (WatchList, Set<String>, [String: WatchMode], [Candidate], Bool, Set<String>) throws -> Void
    let onRead: (String) -> Void
    let close: () -> Void
    @State private var choices: [Candidate] = []
    @State private var catalog = PickerTree([])
    @State private var expanded = Set(UserDefaults.standard.stringArray(forKey: "pickerExpanded") ?? [])
    @State private var collapsedSelection = Set(UserDefaults.standard.stringArray(forKey: "pickerCollapsedSelection") ?? [])
    @State private var collapsedMatches = Set<String>()
    @State private var term = ""
    @State private var original = WatchList()
    @State private var draft = PickerDraft()
    @State private var watchNewThreads = true
    @State private var search = ""
    @State private var trackedOnly = false
    @State private var position = ScrollPosition(edge: .top)
    @State private var message: String?
    @State private var ready = false
    @State private var compact = false
    @FocusState private var typing: Bool

    private var activityWidth: CGFloat { compact ? 104 : theme.metaWidth }
    private var selected: Set<String> { draft.selected }
    private var modes: [String: WatchMode] { draft.modes }

    private func filter(_ value: String) {
        let query = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // A pasted link can point at any level of the tree.
        let normalized = query.firstMatch(of: #/[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}/#)
            .map { String($0.0) } ?? query
        guard normalized != term else { return }
        term = normalized
        collapsedMatches.removeAll()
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
                return (catalog, PickerTree(catalog))
            }.value
            choices = entries
            catalog = sections
            term = ""
            filter(search)
            original = watchList
            draft = PickerDraft(watchList)
            watchNewThreads = watchList.watchNewThreads
            ready = true
            typing = true
        } catch {
            message = "Could not load local side chats. \(error.localizedDescription)"
        }
    }

    private func save() {
        do {
            try onSave(original, selected, modes, choices, watchNewThreads, draft.excluded.subtracting(original.excludedIDs))
            close()
        } catch {
            message = "Could not save changes. \(error.localizedDescription)"
        }
    }

    private func toggle(_ id: String, open: Bool) {
        if !term.isEmpty {
            if open { collapsedMatches.insert(id) } else { collapsedMatches.remove(id) }
        } else if trackedOnly {
            if open { collapsedSelection.insert(id) } else { collapsedSelection.remove(id) }
            UserDefaults.standard.set(collapsedSelection.sorted(), forKey: "pickerCollapsedSelection")
        } else {
            if open { expanded.remove(id) } else { expanded.insert(id) }
            UserDefaults.standard.set(expanded.sorted(), forKey: "pickerExpanded")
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

    private func tabs(matches count: Int) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: compact ? 12 : 20) {
                tab("All threads", count: catalog.activity.count, selectedOnly: false)
                tab("Selected", count: selected.count, selectedOnly: true)
            }
            Spacer(minLength: 0)
            if !term.isEmpty && (!compact || trackedOnly) {
                Text(count == 1 ? "1 match" : "\(count) matches")
                    .lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 8)
            }
            if !trackedOnly {
                Text("Auto Watch")
                    .lineLimit(1).minimumScaleFactor(0.8).frame(width: theme.watchWidth)
                    .help("Choose which side chats to watch under each thread or branch")
            }
            HStack(spacing: 5) {
                if compact && !trackedOnly && !term.isEmpty {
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

    private func watchControl(_ row: ThreadRow) -> some View {
        let ancestor = row.path.last { modes[$0.id] != nil }
        let inherited = ancestor.flatMap { modes[$0.id] } ?? .manual
        let rule = row.isRoot ? (modes[row.id] ?? .manual) : modes[row.id]
        return WatchControl(group: row.title, mode: rule, inherited: row.isRoot ? nil : inherited) {
            draft.setMode($0, for: row.id, choices: choices)
        }
    }

    @ViewBuilder private func branch(_ row: ThreadRow, open: Bool) -> some View {
        if row.hasChildren {
            Button { toggle(row.id, open: open) } label: {
                DisclosureArrow(expanded: open)
                    .frame(width: ThreadGuides.controlWidth, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PickerRowStyle())
            .accessibilityLabel("\(open ? "Collapse" : "Expand") \(row.title)")
            .accessibilityValue(row.descendants.count == 1 ? "1 nested side chat" : "\(row.descendants.count) nested side chats")
            .help(open ? "Collapse branch" : "Expand branch")
        } else {
            Color.clear.frame(width: ThreadGuides.controlWidth, height: 1)
        }
    }

    private func choiceRow(_ row: ThreadRow, item: Candidate?, open: Bool) -> some View {
        let checked = selected.contains(row.id)
        let isUnread = unread.ids.contains(row.id)
        let hiddenUnread = !open && row.descendants.contains { unread.ids.contains($0) }
        let path = row.path.map(\.title).joined(separator: " › ")
        let details = (isUnread ? "Unread\n" : "") + (item?.details ?? "\(row.title)\n\(path)\n\(row.id)")
        let showRule = !trackedOnly && catalog.branches.contains(row.id)
        let guides = ThreadGuides(row: row, open: open, step: compact ? 18 : 25)
        let height: CGFloat = showRule || guides.compressed ? max(48, 43 * theme.textScale) : (row.depth > 1 ? 40 : 44)
        return HStack(spacing: 0) {
            branch(row, open: open)
            Button {
                if let item {
                    draft.select(item, checked: !checked, original: original, choices: choices)
                } else {
                    toggle(row.id, open: open)
                }
            } label: {
                HStack(spacing: 10) {
                    if item != nil {
                        CheckBox(checked: checked)
                    } else {
                        Image(systemName: "arrow.turn.down.right").font(theme.caption)
                            .foregroundStyle(theme.muted).frame(width: 16)
                    }
                    if isUnread { Color.clear.frame(width: 8, height: 8) }
                    VStack(alignment: .leading, spacing: 2) {
                        MatchTitle(text: row.title, term: term)
                            .font(theme.threadTitle(depth: row.depth))
                            .foregroundStyle(item == nil ? theme.muted : row.depth > 1 ?
                                             (checked ? theme.ink : theme.muted) : (checked ? theme.strong : theme.ink))
                            .lineLimit(1)
                        if guides.compressed {
                            Text(path).font(theme.caption).foregroundStyle(theme.muted)
                                .lineLimit(1).truncationMode(.head)
                        } else if showRule, let item, !item.created.isEmpty {
                            Text("Created \(item.created)").font(theme.caption)
                                .foregroundStyle(theme.muted).lineLimit(1)
                        }
                    }
                    if row.hasChildren {
                        Text(row.descendants.count, format: .number)
                            .font(theme.counter).foregroundStyle(theme.muted).monospacedDigit()
                            .padding(.horizontal, 6).frame(height: 18)
                            .background(theme.ink.opacity(0.08), in: Capsule())
                            .fixedSize()
                        if hiddenUnread { UnreadDot() }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        if showRule {
                            Color.clear.frame(width: theme.watchWidth, height: 1)
                        } else if let item, !item.created.isEmpty, !compact || row.depth < 3 {
                            Text(compact ? item.created : "Created \(item.created)")
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        activityLabel(item?.activity ?? "—")
                    }
                    .font(theme.caption).monospacedDigit().foregroundStyle(theme.muted).layoutPriority(1)
                }
                .padding(.horizontal, 12)
                .frame(height: height)
                .background {
                    if checked && row.depth == 1 {
                        RoundedRectangle(cornerRadius: 8).fill(theme.accent.opacity(0.06)).padding(.vertical, 2)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PickerRowStyle())
            .accessibilityLabel(details)
            .accessibilityValue((item == nil ? "Parent" : checked ? "Selected" : "Not selected")
                + (hiddenUnread ? ", unread nested side chats" : ""))
            .accessibilityAddTraits(checked ? .isSelected : [])
            .help(details)
            .overlay(alignment: .leading) {
                // A descendant's unread marker is informational. Only clear this row's own result.
                if isUnread {
                    Button { onRead(row.id) } label: {
                        UnreadDot().frame(width: 26, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 29)
                    .accessibilityLabel("Mark \(row.title) as read")
                    .help("Mark as read")
                }
            }
            .overlay(alignment: .trailing) {
                if showRule {
                    watchControl(row).padding(.trailing, activityWidth + 12)
                }
            }
        }
        .padding(.leading, guides.indent)
        .background(guides)
    }

    private func activityLabel(_ value: String) -> some View {
        Text(value).font(theme.code()).lineLimit(1).minimumScaleFactor(0.45)
            .frame(width: activityWidth - 10, alignment: .trailing).padding(.leading, 10)
    }

    private func groupHeader(_ group: ThreadRow, isOpen: Bool, activity: String) -> some View {
        let count = group.descendants.count
        let marked = group.descendants.count { selected.contains($0) }
        let hasUnread = !isOpen && group.descendants.contains { unread.ids.contains($0) }
        let quantity = term.isEmpty
            ? (count == 1 ? "1 chat" : "\(count) chats")
            : (count == 1 ? "1 match" : "\(count) matches")
        return Button { toggle(group.id, open: isOpen) } label: {
            HStack(spacing: 0) {
                DisclosureArrow(expanded: isOpen).frame(width: ThreadGuides.controlWidth)
                if !compact {
                    Image(systemName: isOpen ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                        .font(theme.symbol)
                        .foregroundStyle(isOpen ? theme.accent : theme.muted)
                        .frame(width: 20).padding(.trailing, 11)
                }
                MatchTitle(text: group.title, term: term)
                    .font(theme.threadTitle(depth: 0)).foregroundStyle(theme.strong).lineLimit(1)
                if hasUnread { UnreadDot().padding(.leading, 6) }
                Spacer(minLength: 10)
                HStack(spacing: 4) {
                    if marked > 0 && !trackedOnly {
                        Image(systemName: "checkmark").font(theme.tick)
                        Text("\(marked) / \(count)")
                    } else {
                        Text(quantity)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(marked > 0 ? theme.accent : theme.muted)
                .frame(width: compact ? 60 : 70, alignment: .trailing)
                .padding(.trailing, (compact ? 6 : 12) + (trackedOnly ? 0 : theme.watchWidth))
                activityLabel(activity)
            }
            .font(theme.caption).monospacedDigit().foregroundStyle(theme.muted)
            .frame(height: 51).padding(.trailing, 12)
            .background(theme.ink.opacity(isOpen ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 10))
            .background(ThreadGuides(row: group, open: isOpen))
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
            if !trackedOnly {
                watchControl(group).padding(.trailing, activityWidth + 12)
            }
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

    @ViewBuilder private func chatList(_ view: PickerTree) -> some View {
        let collapsed = !term.isEmpty ? collapsedMatches
            : trackedOnly ? collapsedSelection : view.branches.subtracting(expanded)
        if view.items.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(view.tree.rows(collapsed: collapsed)) { row in
                        let open = !collapsed.contains(row.id)
                        if row.isRoot {
                            groupHeader(row, isOpen: open, activity: view.activity[row.id] ?? "—")
                        } else {
                            choiceRow(row, item: view.items[row.id], open: open)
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
                    Text("Includes nested side chats").font(theme.caption).foregroundStyle(theme.muted)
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
        let changed = watchNewThreads != original.watchNewThreads || modes != original.modes
        let dirty = additions + removals > 0 || changed
        let count = Set(choices.lazy.filter { selected.contains($0.id) }.map { $0.chat.root.id }).count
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
        let view = !trackedOnly && term.isEmpty ? catalog :
            PickerTree(choices, term: term, selected: trackedOnly ? selected : nil)
        VStack(alignment: .leading, spacing: 0) {
            header
            tabs(matches: view.items.count)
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
                chatList(view)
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
    let mode: WatchMode?
    let inherited: WatchMode?
    let choose: (WatchMode?) -> Void
    @State private var open = false

    private var effective: WatchMode { mode ?? inherited ?? .manual }

    private func label(_ value: WatchMode) -> String {
        switch value {
        case .manual: return "Manual"
        case .new: return "New"
        case .all: return "All"
        }
    }

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 5) {
                if mode == nil {
                    Image(systemName: "arrow.turn.down.right").font(theme.tick)
                } else if mode != .manual {
                    Image(systemName: "bolt.fill").font(theme.tick)
                }
                Text(label(effective)).lineLimit(1).minimumScaleFactor(0.78)
                    .font(effective == .manual ? theme.caption : theme.counter)
                Image(systemName: "chevron.down").font(theme.tick)
            }
            .foregroundStyle(effective == .manual ? theme.muted : theme.accent)
            .frame(width: theme.watchWidth - 12, height: 27)
            .background((effective == .manual ? theme.ink.opacity(0.055) : theme.accent.opacity(mode == nil ? 0.05 : 0.11)),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
        .frame(width: theme.watchWidth)
        .accessibilityLabel("Auto Watch for \(group)")
        .accessibilityValue((mode == nil ? "Inherited " : "") + label(effective))
        .help("Auto Watch for \(group)" + (mode == nil ? " · Inherited from parent" : ""))
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Auto Watch").font(theme.thread).foregroundStyle(theme.strong)
                    .padding(.horizontal, 10).padding(.top, 6)
                Text(group).font(theme.caption).foregroundStyle(theme.muted)
                    .lineLimit(1).padding(.horizontal, 10).padding(.bottom, 6)
                PickerRule().padding(.horizontal, 10).padding(.bottom, 3)
                if let inherited {
                    option(nil, "Inherit · \(label(inherited))", "Follow the parent’s Auto Watch setting.")
                }
                option(.manual, "Manual", "Watch only the chats you select.")
                option(.new, "New side chats", "Keep your picks and add future chats.")
                option(.all, "All side chats", "Add existing and future chats at every level.")
                PickerRule().padding(.horizontal, 10).padding(.top, 3)
                Text("Branches with their own settings keep them.")
                    .font(theme.caption).foregroundStyle(theme.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(10)
            }
            .padding(10).frame(width: 320, alignment: .leading)
            .background(theme.background)
        }
    }

    private func option(_ value: WatchMode?, _ title: String, _ detail: String) -> some View {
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
    var watchWidth: CGFloat { max(98, 92 * textScale) }
    var metaWidth: CGFloat { min(162, max(110, codePoints * 9.2)) }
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

extension ThreadTheme {
    func threadTitle(depth: Int) -> Font {
        switch depth {
        case 0: return ui(16.5, .bold)
        case 1: return ui(13.75, .semibold)
        default: return ui(12)
        }
    }
}

/// The same columns anchor the chevrons and the rails in both native lists.
/// Draw only the segments for this row, even in the picker's lazy stack.
struct ThreadGuides: View {
    @Environment(\.threadTheme) private var theme
    let row: ThreadRow
    let open: Bool
    var step: CGFloat = 20
    var unreadMarker = false
    static let controlWidth: CGFloat = 30
    static let depthLimit = 4
    var compressed: Bool { row.depth > Self.depthLimit }
    var indent: CGFloat { CGFloat(min(row.depth, Self.depthLimit)) * step }
    // Deeper levels share a rail, so it must also reach any pending ancestor siblings.
    var continues: Bool {
        !row.isLastChild || (row.depth >= Self.depthLimit && open && row.hasChildren) ||
            (row.guideColumns.last ?? -1) >= Self.depthLimit - 1
    }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let mid = height / 2
            let center = Self.controlWidth / 2 + 0.5
            let x = center + indent
            Path { p in
                for column in row.guideColumns where column < Self.depthLimit - 1 {
                    let rail = center + CGFloat(column) * step
                    p.move(to: CGPoint(x: rail, y: 0))
                    p.addLine(to: CGPoint(x: rail, y: height))
                }
                if !row.isRoot {
                    let rail = x - step
                    let end = x + (row.hasChildren || unreadMarker ? -9 : 8)
                    p.move(to: CGPoint(x: rail, y: 0))
                    p.addLine(to: CGPoint(x: rail, y: continues ? height : mid - 6))
                    p.move(to: CGPoint(x: rail, y: mid - 6))
                    p.addQuadCurve(to: CGPoint(x: rail + 6, y: mid), control: CGPoint(x: rail, y: mid))
                    p.addLine(to: CGPoint(x: end, y: mid))
                }
                if row.hasChildren && open && row.depth < Self.depthLimit {
                    p.move(to: CGPoint(x: x, y: mid + 10))
                    p.addLine(to: CGPoint(x: x, y: height))
                }
            }
            .stroke(theme.ink.opacity(0.31), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct DisclosureArrow: View {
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
