import Foundation
import SQLite3

struct SideChat: Codable, Identifiable, Equatable {
    let id, title, parent, group: String

    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Temple Threads/tracked.json")
}

/// Raw timestamps let the monitor skip all picker date formatting on its three-second tick.
struct CatalogEntry {
    let chat: SideChat
    let created, active: TimeInterval
    // Only direct children of user-created main threads inherit the default.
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
            if result == SQLITE_DONE { return entries }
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
    var watchNewThreads: Bool { newThreadsSince != nil }
    var watchingForNewChats: Bool { watchNewThreads || rules.values.contains { $0.mode != .manual } }
    private(set) var chats: [SideChat] = []
    private var rules: [String: WatchRule] = [:]
    // Preserve the start of monitoring across a restart before a chat's first status poll.
    private(set) var firstEligible: [String: TimeInterval] = [:]
    var modes: [String: WatchMode] { rules.mapValues(\.mode) }
    var ids: Set<String> { Set(chats.map(\.id)) }

    /// A missing catalog row never removes an existing watch. Only explicit deselection can do that.
    mutating func reconcile(_ entries: [CatalogEntry], now: TimeInterval = Date().timeIntervalSince1970) {
        var known = Dictionary(uniqueKeysWithValues: chats.enumerated().map { ($1.id, $0) })
        for entry in entries {
            let chat = entry.chat
            if rules[chat.parent] == nil, let since = newThreadsSince,
               let mainCreated = entry.mainCreated, mainCreated > since {
                // Inherit the original cutoff so even the first already-finished chat is eligible.
                rules[chat.parent] = WatchRule(mode: .new, since: since)
            }
            if let index = known[chat.id] {
                if chats[index] != chat { chats[index] = chat }
                continue
            }
            guard let rule = rules[chat.parent], rule.mode != .manual, !rule.excluded.contains(chat.id) else { continue }
            let fresh = entry.created > rule.since
            guard rule.mode == .all || fresh else { continue }
            // New chats can finish before they are discovered. Never backfill historical results in All.
            firstEligible[chat.id] = fresh ? floor(rule.since) : now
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
                        choices: [SideChat], watchNewThreads: Bool? = nil,
                        now: TimeInterval = Date().timeIntervalSince1970) throws {
        guard original.newThreadsSince == newThreadsSince, original.ids.isSubset(of: ids),
              original.rules.allSatisfy({ rules[$0.key] == $0.value }) else { throw WatchError.changed }
        if let watchNewThreads, watchNewThreads != self.watchNewThreads {
            newThreadsSince = watchNewThreads ? now : nil
        }
        let removed = original.ids.subtracting(selected)
        let added = selected.subtracting(original.ids)
        let current = ids
        for (parent, mode) in modes where mode != (original.rules[parent]?.mode ?? .manual) {
            guard rules[parent] == original.rules[parent] else { throw WatchError.changed }
            // Manual is an explicit override even if the user removes the group's last chat.
            var rule = WatchRule(mode: mode, since: now)
            if mode == .all {
                rule.excluded = Set(choices.lazy.filter { $0.parent == parent && !selected.contains($0.id) }.map(\.id))
            }
            rules[parent] = rule
        }
        for chat in chats where removed.contains(chat.id) {
            if rules[chat.parent]?.mode != .manual { rules[chat.parent]?.excluded.insert(chat.id) }
            firstEligible.removeValue(forKey: chat.id)
        }
        chats.removeAll { removed.contains($0.id) }
        for chat in choices where added.contains(chat.id) && !current.contains(chat.id) {
            rules[chat.parent]?.excluded.remove(chat.id)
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
        }
        func valid(_ value: String) -> Bool { UUID(uuidString: value)?.uuidString.lowercased() == value }
        let ids = list.ids
        guard list.newThreadsSince.map({ $0 > 0 }) ?? true, ids.count == list.chats.count,
              list.firstEligible.allSatisfy({ ids.contains($0.key) && $0.value > 0 }),
              list.chats.allSatisfy({ valid($0.id) && valid($0.parent) }),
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
