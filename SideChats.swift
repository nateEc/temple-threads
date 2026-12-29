import Foundation
import SQLite3
import SwiftUI

struct SideChat: Codable, Identifiable, Equatable {
    let id, title, parent, group: String

    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Temple Threads/tracked.json")

    static func load() throws -> [SideChat] {
        try JSONDecoder().decode([SideChat].self, from: Data(contentsOf: file))
    }

    static func save(_ selection: [SideChat]) throws {
        try JSONEncoder().encode(selection).write(to: file, options: .atomic)
    }
}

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

    static func catalog() throws -> [Candidate] {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/state_5.sqlite").path
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadNoPermission)
        }
        sqlite3_busy_timeout(db, 1200)
        let sql = """
            SELECT t.id, COALESCE(NULLIF(t.name,''), substr(t.title,1,90), ''),
                   t.attached_thread_parent_id, COALESCE(NULLIF(p.name,''), substr(p.title,1,90), ''),
                   COALESCE(NULLIF(t.recency_at,0), t.created_at), t.created_at
            FROM threads t LEFT JOIN threads p ON p.id = t.attached_thread_parent_id
            WHERE t.attached_thread_parent_id IS NOT NULL AND t.thread_source = 'user'
            ORDER BY 5 DESC, t.id
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { sqlite3_finalize(statement) }
        func text(_ column: Int32) -> String {
            String(cString: sqlite3_column_text(statement, column))
        }
        var entries: [Candidate] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return entries }
            guard result == SQLITE_ROW else { throw CocoaError(.fileReadUnknown) }
            let id = text(0).lowercased()
            let parent = text(2).lowercased()
            guard UUID(uuidString: id) != nil, UUID(uuidString: parent) != nil else { continue }
            let chat = SideChat(id: id, title: text(1).isEmpty ? id : text(1),
                                parent: parent, group: text(3).isEmpty ? parent : text(3))
            func date(_ column: Int32) -> Date? {
                let seconds = sqlite3_column_double(statement, column)
                return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
            }
            entries.append(Candidate(chat: chat, date: date(4), createdAt: date(5)))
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
    let onSave: ([SideChat], [SideChat]) -> Void
    let close: () -> Void
    @State private var choices: [Candidate] = []
    @State private var groups: [ChatGroup] = []
    @State private var matchingGroups: [ChatGroup] = []
    @State private var expanded = Set<String>()
    @State private var collapsedMatches = Set<String>()
    @State private var term = ""
    @State private var original: [SideChat] = []
    @State private var selected = Set<String>()
    @State private var search = ""
    @State private var trackedOnly = false
    @State private var position = ScrollPosition(edge: .top)
    @State private var message: String?
    @State private var ready = false
    @FocusState private var typing: Bool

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
            let tracked = try SideChat.load()
            let (entries, sections) = try await Task.detached(priority: .userInitiated) {
                var catalog = try Candidate.catalog()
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
            original = tracked
            selected = Set(tracked.map(\.id))
            ready = true
            typing = true
        } catch {
            message = "Could not load local side chats. \(error.localizedDescription)"
        }
    }

    private func save() {
        do {
            guard try SideChat.load() == original else {
                message = "The selection changed. Reopen this window to load it."
                return
            }
            let previous = Set(original.map(\.id))
            let added = choices.map(\.chat).filter { selected.contains($0.id) && !previous.contains($0.id) }
            let next = original.filter { selected.contains($0.id) } + added
            try SideChat.save(next)
            onSave(original, next)
            close()
        } catch {
            message = "Could not save changes. \(error.localizedDescription)"
        }
    }

    private var originalIDs: Set<String> { Set(original.map(\.id)) }

    private var header: some View {
        HStack(spacing: 12) {
            ThreadMark()
            Text("Side chats")
                .font(PickerStyle.title).foregroundStyle(PickerStyle.strong)
                .fixedSize().accessibilityAddTraits(.isHeader)
            Spacer(minLength: 10)
            searchField.frame(maxWidth: 352)
        }
        .padding(.top, 6).padding(.bottom, 12)
        .padding(.horizontal, PickerStyle.gutter)
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Button { typing = true } label: {
                Image(systemName: "magnifyingglass").font(PickerStyle.symbol)
                    .foregroundStyle(typing ? templeInk : PickerStyle.muted)
            }
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityLabel("Focus search")
            .help("Search by main thread, side chat, date, link or ID (⌘F)")
            TextField("Search side chats and main threads", text: $search,
                      prompt: Text("Search by title, link or ID").foregroundColor(PickerStyle.muted))
                .textFieldStyle(.plain).font(PickerStyle.body).foregroundStyle(PickerStyle.strong)
                .focused($typing).focusEffectDisabled()
                .onChange(of: search) { _, value in filter(value) }
                .onSubmit { typing = false }
                .onExitCommand {
                    if search.isEmpty { close() } else { clearSearch() }
                }
            if search.isEmpty {
                Text("⌘F").font(PickerStyle.caption)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(PickerStyle.line))
                    .fixedSize().accessibilityHidden(true)
            } else {
                Button { clearSearch() } label: {
                    Image(systemName: "xmark.circle.fill").font(PickerStyle.symbol)
                        .frame(width: 24, height: 34).contentShape(Rectangle())
                }
                .accessibilityLabel("Clear search").help("Clear search (Esc)")
                .keyboardShortcut(.cancelAction)
            }
        }
        .buttonStyle(.plain).foregroundStyle(PickerStyle.muted)
        .padding(.leading, 13).padding(.trailing, 10)
        .frame(height: 38)
        .background(PickerStyle.search, in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(typing ? PickerStyle.focus : PickerStyle.line, lineWidth: 1)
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
                Text(title).font(PickerStyle.tab)
                Text(count, format: .number)
                    .font(PickerStyle.counter).monospacedDigit()
                    .frame(minWidth: 10).padding(.horizontal, 6).frame(height: 19)
                    .background((active ? templeAccent : templeInk).opacity(active ? 0.13 : 0.09),
                                in: Capsule())
            }
            .foregroundStyle(active ? templeAccent : PickerStyle.muted)
            .frame(height: 44).contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                Capsule().fill(templeAccent).frame(height: 2).opacity(active ? 1 : 0)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut(selectedOnly ? "2" : "1", modifiers: .command)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(selectedOnly ? "Show selected side chats (⌘2)" : "Browse main threads (⌘1)")
    }

    private var tabs: some View {
        HStack(spacing: 24) {
            tab("All threads", count: groups.count, selectedOnly: false)
            tab("Selected", count: selected.count, selectedOnly: true)
            Spacer(minLength: 0)
            if !term.isEmpty {
                let count = trackedOnly ? filteredSelection.count : matchingGroups.reduce(0) { $0 + $1.chats.count }
                Text(count == 1 ? "1 match" : "\(count) matches")
            }
            HStack(spacing: 5) {
                Image(systemName: "clock").accessibilityHidden(true)
                Text("Last active")
            }.help("Sorted by recent side chat activity")
        }
        .font(PickerStyle.caption).foregroundStyle(PickerStyle.muted)
        .padding(.horizontal, PickerStyle.gutter)
        .background(alignment: .bottom) { PickerRule() }
    }

    private var filteredSelection: [Candidate] {
        choices.filter { selected.contains($0.id) && (term.isEmpty || $0.matches(term)) }
    }

    private func choiceRow(_ item: Candidate, showParent: Bool, last: Bool = false) -> some View {
        let checked = selected.contains(item.id)
        let binding = Binding<Bool>(get: { selected.contains(item.id) }, set: { value in
            if value { selected.insert(item.id) }
            else { selected.remove(item.id) }
        })
        return Button { binding.wrappedValue.toggle() } label: {
            HStack(spacing: 0) {
                if !showParent {
                    BranchLine(last: last, checked: checked)
                        .frame(width: 32).padding(.leading, 26)
                        .accessibilityHidden(true)
                }
                HStack(spacing: 12) {
                    CheckBox(checked: checked)
                    VStack(alignment: .leading, spacing: 4) {
                        MatchTitle(text: item.chat.title, term: term)
                            .font(PickerStyle.body)
                            .foregroundStyle(checked ? PickerStyle.strong : templeInk)
                            .lineLimit(1)
                        if showParent {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.turn.down.right")
                                MatchTitle(text: item.chat.group, term: term).lineLimit(1)
                            }.font(PickerStyle.caption).foregroundStyle(PickerStyle.muted)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        if !item.created.isEmpty {
                            Text("Created \(item.created)").fixedSize()
                        }
                        Text(item.activity).frame(width: 110, alignment: .trailing)
                    }
                    .font(PickerStyle.caption).monospacedDigit().foregroundStyle(PickerStyle.muted)
                }
                .padding(.horizontal, 12)
                .frame(height: showParent ? 61 : 44)
                .background {
                    if checked && !showParent {
                        RoundedRectangle(cornerRadius: 9).fill(templeAccent.opacity(0.072)).padding(.vertical, 2)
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
            Toggle(isOn: binding) { Text(item.details) }
        }
        .help(item.details)
    }

    private func groupHeader(_ group: ChatGroup, isOpen: Bool) -> some View {
        let count = group.chats.count
        let marked = group.chats.count { selected.contains($0.id) }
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
                DisclosureArrow(expanded: isOpen).frame(width: 12)
                Image(systemName: isOpen ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                    .font(PickerStyle.symbol)
                    .foregroundStyle(isOpen ? templeAccent : PickerStyle.muted)
                    .frame(width: 20).padding(.leading, 12).padding(.trailing, 11)
                MatchTitle(text: group.title, term: term)
                    .font(PickerStyle.thread).foregroundStyle(PickerStyle.strong).lineLimit(1)
                Spacer(minLength: 10)
                if marked > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark").font(PickerStyle.tick)
                        Text("\(marked) selected")
                    }
                    .foregroundStyle(templeAccent)
                    .padding(.trailing, 16).fixedSize()
                }
                Text(quantity).frame(width: 68, alignment: .trailing)
                Text(activity).frame(width: 110, alignment: .trailing)
            }
            .font(PickerStyle.caption).monospacedDigit().foregroundStyle(PickerStyle.muted)
            .frame(height: 49).padding(.horizontal, 12)
            .background(templeInk.opacity(isOpen ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 10))
            .overlay(alignment: .bottom) {
                if !isOpen { PickerRule().padding(.leading, 67).padding(.trailing, 12) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PickerRowStyle())
        .accessibilityLabel("\(group.title), \(quantity), \(marked) selected, last active \(activity)")
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
        .help(group.title + "\n" + group.id)
    }

    private var emptyState: some View {
        let searching = !term.isEmpty
        return VStack(spacing: 10) {
            Image(systemName: searching ? "magnifyingglass" : "bubble.left.and.bubble.right")
                .font(PickerStyle.title).foregroundStyle(PickerStyle.muted)
            Text(searching ? "No matching side chats" : (trackedOnly ? "No side chats selected" : "No side chats yet"))
                .font(PickerStyle.thread)
            if searching {
                Button("Clear search", action: clearSearch)
            } else if trackedOnly {
                Button("Browse all threads") { trackedOnly = false }
            } else {
                Text("Side chats you create in Codex will appear here.").foregroundStyle(PickerStyle.muted)
            }
        }
        .buttonStyle(.plain).tint(templeAccent)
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
                .padding(.horizontal, PickerStyle.gutter - 12).padding(.vertical, 6)
            }
            .id(trackedOnly)
            .scrollPosition($position)
            .onChange(of: term) { position.scrollTo(edge: .top) }
        }
    }

    private var footer: some View {
        let previous = originalIDs
        let additions = selected.subtracting(previous).count
        let removals = previous.subtracting(selected).count
        let dirty = additions + removals > 0
        let count = groups.count { group in group.chats.contains { selected.contains($0.id) } }
        let chats = selected.count == 1 ? "1 chat" : "\(selected.count) chats"
        let threads = count == 1 ? "1 thread" : "\(count) threads"
        let changes = [additions > 0 ? "\(additions) added" : nil,
                       removals > 0 ? "\(removals) removed" : nil].compactMap { $0 }
        return HStack(spacing: 10) {
            if ready {
                Image(systemName: selected.isEmpty ? "bell.slash" : "bell.badge")
                    .font(PickerStyle.symbol).foregroundStyle(dirty ? templeAccent : templeInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text(selected.isEmpty ? "No chats selected" : "\(chats) in \(threads)")
                        .font(PickerStyle.tab)
                    if dirty {
                        Text(changes.joined(separator: ", "))
                            .font(PickerStyle.caption).foregroundStyle(PickerStyle.muted)
                    }
                }.monospacedDigit()
            }
            Spacer(minLength: 6)
            Button("Cancel", action: close)
                .keyboardShortcut(search.isEmpty ? .cancelAction : nil)
                .buttonStyle(PickerActionStyle())
            Button(action: save) {
                HStack(spacing: 10) {
                    Text("Save changes")
                    Text("⌘S").font(PickerStyle.counter).opacity(0.72).accessibilityHidden(true)
                }
            }
            .keyboardShortcut("s", modifiers: .command)
            .buttonStyle(PickerActionStyle(primary: true))
            .disabled(!ready || !dirty)
        }
        .padding(.horizontal, PickerStyle.gutter).frame(height: 70)
        .background(PickerStyle.dock).overlay(alignment: .top) { PickerRule() }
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
                .foregroundStyle(PickerStyle.warning).padding(.horizontal, PickerStyle.gutter).padding(.vertical, 8)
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
                .foregroundStyle(PickerStyle.line).padding(.horizontal, PickerStyle.gutter)
                .accessibilityElement(children: .ignore).accessibilityLabel("Loading side chats")
            } else {
                Spacer()
            }
            footer
        }
        .frame(minWidth: 520, minHeight: 370)
        .foregroundStyle(templeInk).tint(templeAccent).background(templeBackground)
        .environment(\.colorScheme, .dark)
        .task { await load() }
    }
}

// Hallmark · app redesign · Temple · the branch connects a side chat to its parent.
// Hierarchy comes from the tree, indentation and type.
private enum PickerStyle {
    static let strong = Color(red: 228/255, green: 246/255, blue: 238/255)
    static let muted = Color(red: 157/255, green: 190/255, blue: 176/255)
    static let search = templeInk.opacity(0.055)
    static let line = templeInk.opacity(0.16)
    static let focus = templeInk.opacity(0.55)
    static let dock = Color.black.opacity(0.095)
    static let warning = Color(red: 255/255, green: 189/255, blue: 133/255)
    static let title = Font.system(size: 25, weight: .semibold)
    static let tab = Font.system(size: 13, weight: .semibold)
    static let thread = Font.system(size: 14, weight: .semibold)
    static let body = Font.system(size: 13.5, weight: .regular)
    static let caption = Font.system(size: 12, weight: .regular)
    static let counter = Font.system(size: 11.5, weight: .semibold)
    static let symbol = Font.system(size: 15, weight: .medium)
    static let tick = Font.system(size: 10, weight: .bold)
    static let gutter: CGFloat = 24
}

private struct PickerRule: View {
    var body: some View { Rectangle().fill(PickerStyle.line).frame(height: 0.5) }
}

private struct ThreadMark: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: 5, y: 7))
                path.addLine(to: CGPoint(x: 5, y: 21))
                path.addQuadCurve(to: CGPoint(x: 11, y: 27), control: CGPoint(x: 5, y: 27))
                path.addLine(to: CGPoint(x: 16, y: 27))
                path.move(to: CGPoint(x: 5, y: 9))
                path.addLine(to: CGPoint(x: 14, y: 9))
            }.stroke(templeInk, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            Circle().fill(templeBackground).overlay(Circle().stroke(templeInk, lineWidth: 2.1))
                .frame(width: 7, height: 7).offset(x: 1.5, y: 3.5)
            Image(systemName: "bubble.left.fill").resizable().scaledToFit()
                .foregroundStyle(templeInk).frame(width: 20, height: 18).offset(x: 13, y: 1)
            Circle().fill(templeAccent).frame(width: 16, height: 16)
                .overlay(Image(systemName: "checkmark").font(PickerStyle.tick).foregroundStyle(templeBackground))
                .offset(x: 15, y: 19)
        }
        .frame(width: 34, height: 36).accessibilityHidden(true)
    }
}

private struct MatchTitle: View {
    let text: String
    let term: String
    var body: some View {
        if !term.isEmpty, let range = text.range(of: term, options: .caseInsensitive) {
            let match = Text(String(text[range])).foregroundColor(templeAccent).bold()
            Text("\(text[..<range.lowerBound])\(match)\(text[range.upperBound...])")
        } else {
            Text(verbatim: text)
        }
    }
}

private struct BranchLine: View {
    let last, checked: Bool

    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 20, y: 0))
            p.addLine(to: CGPoint(x: 20, y: last ? 13 : 44))
            p.move(to: CGPoint(x: 20, y: 13))
            p.addQuadCurve(to: CGPoint(x: 29, y: 22), control: CGPoint(x: 20, y: 22))
            p.addLine(to: CGPoint(x: 32, y: 22))
        }
        .stroke(templeInk.opacity(0.27), lineWidth: 1.15)
        .overlay(alignment: .trailing) {
            Capsule().fill(checked ? templeAccent : PickerStyle.muted)
                .frame(width: 4, height: 4).offset(x: 2)
        }
    }
}

private struct DisclosureArrow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let expanded: Bool

    var body: some View {
        Image(systemName: "chevron.right").font(PickerStyle.counter)
            .foregroundStyle(expanded ? templeInk : PickerStyle.muted)
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.12), value: expanded)
    }
}

private struct CheckBox: View {
    let checked: Bool

    var body: some View {
        let box = RoundedRectangle(cornerRadius: 4.5)
        box.fill(templeAccent.opacity(checked ? 1 : 0))
            .overlay {
                if checked {
                    Image(systemName: "checkmark").font(PickerStyle.tick).foregroundStyle(templeBackground)
                } else {
                    box.strokeBorder(PickerStyle.muted.opacity(0.75), lineWidth: 1.2)
                }
            }.frame(width: 16, height: 16)
    }
}

private struct PickerRowStyle: ButtonStyle {
    var leading: CGFloat = 0
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 9)
                    .fill(templeInk.opacity(configuration.isPressed ? 0.13 : (hover ? 0.065 : 0)))
                    .padding(.vertical, leading > 0 ? 2 : 0)
                    .padding(.leading, leading)
            }
            .onHover { hover = $0 }
    }
}

private struct PickerActionStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let surface = primary && enabled ? templeAccent : templeInk.opacity(hover && enabled ? 0.12 : 0.065)
        let ink = enabled ? (primary ? templeBackground : templeInk) : PickerStyle.muted
        return configuration.label
            .font(PickerStyle.tab).foregroundStyle(ink)
            .padding(.horizontal, 16).frame(height: 35)
            .background(surface, in: RoundedRectangle(cornerRadius: 10))
            .brightness(primary && hover && enabled ? 0.07 : 0)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}
