import Foundation
import SQLite3

struct ThreadRef: Codable, Identifiable, Hashable {
    let id, title: String
}

struct SideChat: Codable, Identifiable, Equatable {
    let id, title, parent, group: String
    // Direct children and older watch lists already describe their entire path.
    var ancestors: [ThreadRef]? = nil
    var path: [ThreadRef] { ancestors ?? [ThreadRef(id: parent, title: group)] }
    var root: ThreadRef { ancestors?.first ?? ThreadRef(id: parent, title: group) }

    func ruleOwner(in modes: [String: WatchMode]) -> String? {
        path.last { modes[$0.id] != nil }?.id
    }

    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Temple Threads/tracked.json")
}

struct ThreadRow: Identifiable {
    let id, title: String
    let path: [ThreadRef]
    let descendants: [String]
    let isLastChild: Bool
    // Columns that pass through this row to a later sibling of an ancestor.
    let guideColumns: [Int]
    var depth: Int { path.count }
    var isRoot: Bool { path.isEmpty }
    var hasChildren: Bool { !descendants.isEmpty }
}

/// Project a flat, ordered selection onto a tree. Missing ancestors are navigation
/// context only. They never add a session to a count, a watch, or a notification.
struct ThreadTree {
    private let ordered: [ThreadRow]

    init(_ chats: [SideChat]) {
        var titles = [String: String](), children = [String: [String]]()
        var descendants = [String: [String]](), roots = [String]()
        let tracked = Dictionary(chats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        for chat in chats where seen.insert(chat.id).inserted {
            var path = chat.path
            // A pre-upgrade watch may be missing from today's catalog. If its
            // apparent root is itself watched, recover the prefix from that row.
            if tracked[chat.root.id] != nil {
                var visited = Set(path.map(\.id) + [chat.id])
                while let top = path.first, let ancestor = tracked[top.id] {
                    guard visited.isDisjoint(with: ancestor.path.map(\.id)) else { break }
                    visited.formUnion(ancestor.path.map(\.id))
                    path = ancestor.path + path
                }
            }
            var previous: String?
            for node in path + [ThreadRef(id: chat.id, title: chat.title)] {
                if titles[node.id] == nil {
                    titles[node.id] = node.title
                    if let previous { children[previous, default: []].append(node.id) }
                    else { roots.append(node.id) }
                }
                previous = node.id
            }
            titles[chat.id] = chat.title
            for ancestor in path { descendants[ancestor.id, default: []].append(chat.id) }
        }
        let ends = Set(children.values.compactMap(\.last))
        var stack: [(String, [ThreadRef])] = roots.reversed().map { ($0, []) }
        var result = [ThreadRow]()
        while let (id, path) = stack.popLast() {
            let title = titles[id] ?? id
            let columns = path.indices.dropFirst().compactMap { ends.contains(path[$0].id) ? nil : $0 - 1 }
            result.append(ThreadRow(id: id, title: title, path: path, descendants: descendants[id] ?? [],
                                    isLastChild: ends.contains(id), guideColumns: columns))
            if let branch = children[id] {
                let next = path + [ThreadRef(id: id, title: title)]
                for child in branch.reversed() { stack.append((child, next)) }
            }
        }
        ordered = result
    }

    func rows(collapsed: Set<String> = []) -> [ThreadRow] {
        if collapsed.isEmpty { return ordered }
        return ordered.filter { row in !row.path.contains { collapsed.contains($0.id) } }
    }
}

/// Raw timestamps let the monitor skip all picker date formatting on its three-second tick.
struct CatalogEntry {
    let chat: SideChat
    let created, active: TimeInterval
    // Nil if the root is missing or is not a user-created main thread.
    var mainCreated: TimeInterval? = nil

    static func read(path: String = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/state_5.sqlite").path) throws -> [Self] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadNoPermission)
        }
        sqlite3_busy_timeout(db, 600)
        // Older versions of Codex only store seconds.
        let hasMillis = sqlite3_table_column_metadata(db, nil, "threads", "created_at_ms",
                                                      nil, nil, nil, nil, nil) == SQLITE_OK
        func created(_ alias: String) -> String {
            hasMillis ? "COALESCE(NULLIF(\(alias).created_at_ms,0)/1000.0,\(alias).created_at)" : "\(alias).created_at"
        }
        let sql = """
            SELECT t.id, COALESCE(NULLIF(t.name,''), substr(t.title,1,90), ''),
                   t.attached_thread_parent_id, COALESCE(NULLIF(p.name,''), substr(p.title,1,90), ''),
                   COALESCE(NULLIF(t.recency_at,0), t.created_at), \(created("t")),
                   CASE WHEN p.thread_source = 'user' AND p.attached_thread_parent_id IS NULL
                        THEN \(created("p")) END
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
            guard let value = sqlite3_column_text(statement, column) else { return "" }
            return String(cString: value)
        }
        var entries: [Self] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw CocoaError(.fileReadUnknown) }
            let id = text(0).lowercased()
            let parent = text(2).lowercased()
            guard UUID(uuidString: id) != nil, UUID(uuidString: parent) != nil else { continue }
            let title = text(1), group = text(3)
            let chat = SideChat(id: id, title: title.isEmpty ? id : title, parent: parent,
                                group: group.isEmpty ? parent : group)
            let main = sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 6)
            entries.append(Self(chat: chat, created: sqlite3_column_double(statement, 5),
                                active: sqlite3_column_double(statement, 4), mainCreated: main))
        }
        // All edges come from the same read. Resolve them in memory, independent
        // of recency order, without issuing a query per chat or walking agent edges.
        let byID = Dictionary(entries.map { ($0.chat.id, $0) }, uniquingKeysWith: { first, _ in first })
        return entries.compactMap { entry in
            var path = entry.chat.path
            var cursor = entry
            var visited: Set<String> = [entry.chat.id]
            while true {
                guard visited.insert(cursor.chat.parent).inserted else { return nil }
                guard let next = byID[cursor.chat.parent] else { break }
                cursor = next
                path.append(contentsOf: next.chat.path)
            }
            guard path.count > 1 else { return entry }
            var chat = entry.chat
            chat.ancestors = path.reversed()
            return Self(chat: chat, created: entry.created, active: entry.active, mainCreated: cursor.mainCreated)
        }
    }
}

enum WatchMode: String, CaseIterable, Codable {
    case manual, new, all
}

private struct WatchRule: Codable, Equatable {
    let mode: WatchMode
    let since: TimeInterval
    var excluded: Set<String> = []
}

enum WatchError: LocalizedError {
    case changed, invalid, newer
    var errorDescription: String? {
        switch self {
        case .changed: return "The watch list changed. Reopen this window to load it."
        case .invalid: return "The watch list is unreadable."
        case .newer: return "This watch list requires a newer version of Temple Threads."
        }
    }
}

struct WatchList: Codable, Equatable {
    private var version = 3
    // Keep this cutoff across restarts. A nil cutoff disables inheritance for future groups.
    private var newThreadsSince: TimeInterval?
    // The first hierarchy-aware sync is a reminder boundary, not a new rule cutoff.
    private var hierarchySince: TimeInterval?
    private var resumedInheritance: [String: TimeInterval]?
    var watchNewThreads: Bool { newThreadsSince != nil }
    var watchingForNewChats: Bool { watchNewThreads || rules.values.contains { $0.mode != .manual } }
    private(set) var chats: [SideChat] = []
    private var rules: [String: WatchRule] = [:]
    // Restoring inheritance must not resurrect individually unchecked chats.
    private var inheritedExclusions: Set<String>?
    var excludedIDs: Set<String> {
        rules.values.reduce(into: inheritedExclusions ?? []) { $0.formUnion($1.excluded) }
    }
    // Preserve the start of monitoring across a restart before a chat's first status poll.
    private(set) var firstEligible: [String: TimeInterval] = [:]
    var modes: [String: WatchMode] { rules.mapValues(\.mode) }
    var newCutoffs: [String: TimeInterval] { rules.compactMapValues { $0.mode == .new ? $0.since : nil } }
    var ids: Set<String> { Set(chats.map(\.id)) }

    /// A missing catalog row never removes an existing watch. Only explicit deselection can do that.
    mutating func reconcile(_ entries: [CatalogEntry], now: TimeInterval = Date().timeIntervalSince1970) {
        let activation = hierarchySince ?? now
        hierarchySince = activation
        let excluded = excludedIDs
        var known = Dictionary(uniqueKeysWithValues: chats.enumerated().map { ($1.id, $0) })
        for entry in entries {
            let chat = entry.chat
            let root = chat.root.id
            if rules[root] == nil, let since = newThreadsSince,
               let mainCreated = entry.mainCreated, mainCreated > since {
                // Inherit the original cutoff so even the first already-finished chat is eligible.
                rules[root] = WatchRule(mode: .new, since: since)
            }
            if let index = known[chat.id] {
                if chats[index] != chat { chats[index] = chat }
                continue
            }
            guard !excluded.contains(chat.id),
                  let owner = chat.path.last(where: { rules[$0.id] != nil }),
                  let rule = rules[owner.id], rule.mode != .manual else { continue }
            let fresh = entry.created > rule.since
            guard rule.mode == .all || fresh else { continue }
            // Catch short turns even across a restart, but never notify for nested
            // history newly brought into scope by the upgrade.
            var baseline = fresh ? floor(rule.since) : now
            if owner.id != chat.parent && entry.created <= activation { baseline = max(baseline, activation) }
            if let resumedInheritance {
                for node in chat.path where node.id != owner.id {
                    if let resumed = resumedInheritance[node.id], entry.created <= resumed { baseline = max(baseline, resumed) }
                }
            }
            firstEligible[chat.id] = baseline
            known[chat.id] = chats.count
            chats.append(chat)
        }
    }

    /// The monitor and picker share one snapshot, even when opened before the next poll.
    func syncing(_ entries: [CatalogEntry], to file: URL = SideChat.file) throws -> Self {
        var updated = self
        updated.reconcile(entries)
        if updated != self { try updated.save(to: file, replacing: self) }
        return updated
    }

    /// Apply a draft as a delta so background discoveries and renames survive a long-open picker.
    mutating func apply(original: Self, selected: Set<String>, modes: [String: WatchMode],
                        choices: [SideChat], watchNewThreads: Bool? = nil, excluding: Set<String> = [],
                        now: TimeInterval = Date().timeIntervalSince1970) throws {
        guard original.newThreadsSince == newThreadsSince, original.ids.isSubset(of: ids),
              original.rules.allSatisfy({ rules[$0.key] == $0.value }) else { throw WatchError.changed }
        if let watchNewThreads, watchNewThreads != self.watchNewThreads {
            newThreadsSince = watchNewThreads ? now : nil
        }
        let removed = original.ids.subtracting(selected)
        let added = selected.subtracting(original.ids)
        let current = ids
        let branches = Set(choices.map(\.id))
        for id in original.rules.keys where modes[id] == nil && branches.contains(id) {
            if resumedInheritance == nil { resumedInheritance = [:] }
            resumedInheritance?[id] = now
            if let removedRule = rules.removeValue(forKey: id), !removedRule.excluded.isEmpty {
                inheritedExclusions = (inheritedExclusions ?? []).union(removedRule.excluded)
            }
        }
        for (parent, mode) in modes where mode != original.rules[parent]?.mode {
            guard rules[parent] == original.rules[parent] else { throw WatchError.changed }
            resumedInheritance?.removeValue(forKey: parent)
            // Manual is an explicit override even if the user removes the group's last chat.
            var rule = WatchRule(mode: mode, since: now, excluded: rules[parent]?.excluded ?? [])
            if mode == .all {
                rule.excluded.formUnion(choices.lazy.filter {
                    $0.ruleOwner(in: modes) == parent && !selected.contains($0.id)
                }.map(\.id))
            }
            rules[parent] = rule
        }
        let activeModes = self.modes
        let unchecked = excluding.subtracting(selected).subtracting(current)
        for chat in choices where unchecked.contains(chat.id) {
            if let owner = chat.ruleOwner(in: activeModes) { rules[owner]?.excluded.insert(chat.id) }
        }
        for chat in chats where removed.contains(chat.id) {
            if let owner = chat.ruleOwner(in: activeModes) { rules[owner]?.excluded.insert(chat.id) }
            firstEligible.removeValue(forKey: chat.id)
        }
        chats.removeAll { removed.contains($0.id) }
        if !added.isEmpty {
            inheritedExclusions?.subtract(added)
            for key in rules.keys { rules[key]?.excluded.subtract(added) }
        }
        for chat in choices where added.contains(chat.id) && !current.contains(chat.id) {
            firstEligible[chat.id] = now
            chats.append(chat)
        }
    }

    static func backup(for file: URL = SideChat.file) -> URL {
        file.deletingLastPathComponent().appendingPathComponent("tracked.previous.json")
    }

    private static func decode(_ data: Data, now: TimeInterval) throws -> (list: Self, migrating: Bool) {
        let decoder = JSONDecoder()
        var list = Self()
        let legacy = try? decoder.decode([SideChat].self, from: data)
        if let legacy {
            var seen = Set<String>()
            list.chats = legacy.filter { seen.insert($0.id).inserted }
            for chat in list.chats {
                list.rules[chat.parent] = WatchRule(mode: .new, since: now)
            }
        } else {
            struct Header: Decodable { let version: Int }
            if let header = try? decoder.decode(Header.self, from: data), header.version > 3 {
                throw WatchError.newer
            }
            guard let decoded = try? decoder.decode(Self.self, from: data), [2, 3].contains(decoded.version)
            else { throw WatchError.invalid }
            list = decoded
        }
        let migrating = legacy != nil || list.version == 2
        if migrating {
            list.version = 3
            list.newThreadsSince = now
            list.hierarchySince = now
        }
        func valid(_ value: String) -> Bool { UUID(uuidString: value)?.uuidString.lowercased() == value }
        func validChat(_ chat: SideChat) -> Bool {
            let path = chat.path.map(\.id)
            return valid(chat.id) && path.last == chat.parent && path.allSatisfy(valid)
                && Set(path).count == path.count && !path.contains(chat.id)
        }
        let ids = list.ids
        guard list.newThreadsSince.map({ $0 > 0 }) ?? true, ids.count == list.chats.count,
              list.hierarchySince.map({ $0 > 0 }) ?? true,
              list.resumedInheritance?.allSatisfy({ valid($0.key) && $0.value > 0 }) ?? true,
              list.inheritedExclusions?.allSatisfy(valid) ?? true,
              list.firstEligible.allSatisfy({ ids.contains($0.key) && $0.value > 0 }),
              list.chats.allSatisfy(validChat),
              list.rules.allSatisfy({ valid($0.key) && $0.value.since > 0 &&
                  $0.value.excluded.allSatisfy(valid) }) else { throw WatchError.invalid }
        return (list, migrating)
    }

    static func load(from file: URL = SideChat.file,
                     now: TimeInterval = Date().timeIntervalSince1970) throws -> Self {
        let data = try Data(contentsOf: file)
        let (list, migrating) = try decode(data, now: now)
        if migrating { try list.save(to: file) }
        return list
    }

    func save(to file: URL = SideChat.file, replacing expected: Self? = nil) throws {
        let data = try JSONEncoder().encode(self)
        if FileManager.default.fileExists(atPath: file.path) {
            let previous = try Data(contentsOf: file)
            let saved = try Self.decode(previous, now: Date().timeIntervalSince1970)
            if let expected, saved.list != expected { throw WatchError.changed }
            try previous.write(to: Self.backup(for: file), options: .atomic)
        } else if expected != nil {
            throw WatchError.changed
        }
        try data.write(to: file, options: .atomic)
    }

    /// Only called after the user opts in. Keep the damaged original for recovery.
    static func restore(from file: URL = SideChat.file) throws -> Self {
        let data = try Data(contentsOf: backup(for: file))
        let restored = try decode(data, now: Date().timeIntervalSince1970).list
        if FileManager.default.fileExists(atPath: file.path) {
            let damaged = try Data(contentsOf: file)
            do {
                _ = try decode(damaged, now: Date().timeIntervalSince1970)
                throw WatchError.changed
            } catch WatchError.invalid {
                let copy = file.deletingLastPathComponent().appendingPathComponent("tracked.damaged-\(UUID()).json")
                try damaged.write(to: copy, options: .withoutOverwriting)
            }
        }
        try JSONEncoder().encode(restored).write(to: file, options: .atomic)
        return restored
    }
}
