import Foundation
import SQLite3

@main
struct WatchListTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("tracked.json")
        let group = UUID().uuidString.lowercased(), other = UUID().uuidString.lowercased()
        func chat(_ title: String, parent: String? = nil) -> SideChat {
            SideChat(id: UUID().uuidString.lowercased(), title: title, parent: parent ?? group, group: "Project")
        }
        let a = chat("Original"), b = chat("Old"), c = chat("Fresh"), d = chat("Other", parent: other)
        let renamed = SideChat(id: a.id, title: "Renamed", parent: group, group: "Updated")
        let raw = try JSONEncoder().encode([a])
        try raw.write(to: file)
        var list = try WatchList.load(from: file, now: 100.5)
        precondition(list.modes == [group: .new] && list.chats == [a])
        let previous = try Data(contentsOf: WatchList.backup(for: file))
        precondition(previous == raw)
        let entries = [
            CatalogEntry(chat: renamed, created: 95, active: 150),
            CatalogEntry(chat: b, created: 100.2, active: 165),
            CatalogEntry(chat: c, created: 100.7, active: 120),
            CatalogEntry(chat: d, created: 101, active: 120)
        ]
        let original = list
        // New uses creation time, even after a restart. Old chat activity cannot pull it in.
        list = try WatchList.load(from: file, now: 160)
        list.reconcile(entries)
        precondition(list.chats == [renamed, c] && list.firstEligible[c.id] == 100)
        try list.save(to: file)
        let restarted = try WatchList.load(from: file, now: 170)
        precondition(restarted == list)
        list.reconcile(entries)
        precondition(list == restarted)
        // Save an older picker draft while background discovery has added c.
        try list.apply(original: original, selected: [a.id, b.id], modes: original.modes,
                       choices: [a, b, d], now: 171)
        precondition(list.chats == [renamed, c, b])
        try list.apply(original: list, selected: [a.id, b.id], modes: list.modes,
                       choices: list.chats, now: 180)
        try list.save(to: file)
        list = try WatchList.load(from: file, now: 181)
        list.reconcile(entries)
        precondition(list.chats == [renamed, b])
        try list.apply(original: list, selected: [a.id, b.id, c.id], modes: [group: .all],
                       choices: [renamed, b, c, d], now: 190)
        precondition(list.chats == [renamed, b, c] && list.modes[group] == .all)
        try list.apply(original: list, selected: [a.id, c.id], modes: list.modes,
                       choices: [renamed, b, c, d], now: 191)
        list.reconcile(entries)
        precondition(list.chats == [renamed, c])
        try list.apply(original: list, selected: [a.id, c.id], modes: [group: .manual],
                       choices: list.chats, now: 192)
        let next = chat("After pause")
        list.reconcile([CatalogEntry(chat: next, created: 200, active: 200)])
        precondition(list.modes == [group: .manual] && list.chats == [renamed, c])
        try list.apply(original: list, selected: [a.id, c.id], modes: [other: .new],
                       choices: [a,b,c,d], now: 205)
        list.reconcile(entries)
        precondition(list.chats == [renamed, c])
        let later = chat("Later", parent: other)
        list.reconcile([CatalogEntry(chat: later, created: 206, active: 206)])
        precondition(list.chats == [renamed, c, later])
        // A corrupted file must not replace the last readable backup.
        try Data("{".utf8).write(to: file)
        precondition((try? WatchList.load(from: file)) == nil)
        let recovered = try WatchList.restore(from: file)
        precondition(recovered == restarted)
        // The list can change while the confirmation dialog is open.
        let future = Data(#"{"version":4}"#.utf8)
        try future.write(to: file)
        do {
            _ = try WatchList.restore(from: file)
            throw TestError.overwroteNewerVersion
        } catch WatchError.newer {}
        let preserved = try Data(contentsOf: file)
        precondition(preserved == future)
        var bad = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recovered)) as! [String: Any]
        bad["firstEligible"] = [d.id: 123]
        try JSONSerialization.data(withJSONObject: bad).write(to: file)
        precondition((try? WatchList.load(from: file)) == nil)
        try checkCatalog(in: root)
        try checkNewMainThreads(in: root)
        try checkHierarchy(in: root)
        print("Auto Watch migration, nested discovery, selection merge, branch modes, recovery and catalog passed")
    }

    enum TestError: Error { case overwroteNewerVersion }

    static func checkHierarchy(in root: URL) throws {
        let folder = root.appendingPathComponent("hierarchy")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("tracked.json")
        func id() -> String { UUID().uuidString.lowercased() }
        let main = ThreadRef(id: id(), title: "Editor")
        let branch = ThreadRef(id: id(), title: "Search")
        let middle = ThreadRef(id: id(), title: "Rendering")
        func chat(_ path: [ThreadRef], _ title: String, _ identifier: String = id()) -> SideChat {
            SideChat(id: identifier, title: title, parent: path.last!.id, group: path.last!.title,
                     ancestors: path.count > 1 ? path : nil)
        }
        let a = chat([main], branch.title, branch.id)
        let b = chat([main, branch], middle.title, middle.id)
        let leaf = chat([main, branch, middle], "Search")
        let sibling = chat([main], "Sidebar")
        let excluded = chat([main], "Ignore")
        let old = chat([main, branch], "Older")
        let choices = [leaf, sibling, a, b, excluded, old]
        let entries = choices.map { CatalogEntry(chat: $0, created: $0 == old ? 80 : 120, active: 130) }
        // The leaf is active most recently. Neither the order nor identical names
        // should turn its parent into another top-level group.
        let tree = ThreadTree([leaf, sibling, a, leaf])
        let rows = tree.rows()
        precondition(rows.map(\.id) == [main.id, a.id, b.id, leaf.id, sibling.id])
        precondition(rows.map(\.depth) == [0, 1, 2, 3, 1])
        precondition(rows[0].descendants == [leaf.id, sibling.id, a.id])
        precondition(rows[1].descendants == [leaf.id] && rows[2].descendants == [leaf.id])
        precondition(rows[3].path == [main, branch, middle])
        // Continue a rail past a nested branch only when another sibling follows.
        precondition(!rows[1].isLastChild && rows[2].isLastChild && rows[3].isLastChild)
        precondition(rows[1].guideColumns.isEmpty && rows[2].guideColumns == [0])
        precondition(rows[3].guideColumns == [0] && rows[4].guideColumns.isEmpty && rows[4].isLastChild)
        let filtered = ThreadTree([leaf, a]).rows()
        precondition(filtered.dropFirst().allSatisfy { $0.isLastChild && $0.guideColumns.isEmpty })
        let fork = ThreadTree([leaf, old, sibling]).rows()
        precondition(fork.first(where: { $0.id == leaf.id })?.guideColumns == [0, 1])
        precondition(fork.first(where: { $0.id == old.id })?.guideColumns == [0])
        precondition(tree.rows(collapsed: [a.id]).map(\.id) == [main.id, a.id, sibling.id])
        precondition(tree.rows(collapsed: [main.id, a.id]).map(\.id) == [main.id])
        var legacyChild = b
        legacyChild.ancestors = nil
        let partial = ThreadTree([legacyChild, a]).rows()
        precondition(partial.map(\.id) == [main.id, a.id, b.id])
        precondition(partial[0].descendants.count == 2 && partial[1].descendants == [b.id])

        // A 1.3.x snapshot: preserve the original New cutoff and opt-outs, but
        // prevent results completed before the upgrade from generating alerts.
        let raw = Data("""
        {"version":3,"rules":{"\(main.id)":{"mode":"new","since":100,"excluded":["\(excluded.id)"]}},
         "chats":[{"id":"\(a.id)","title":"Search","parent":"\(main.id)","group":"Editor"}],
         "firstEligible":{"\(a.id)":100}}
        """.utf8)
        try raw.write(to: file)
        var list = try WatchList.load(from: file, now: 150)
        list.reconcile(entries, now: 150)
        precondition(list.chats == [a, leaf, sibling, b])
        precondition(list.firstEligible[a.id] == 100 && list.firstEligible[sibling.id] == 100)
        precondition(list.firstEligible[b.id] == 150 && list.firstEligible[leaf.id] == 150)
        try list.save(to: file)
        let backup = try Data(contentsOf: WatchList.backup(for: file))
        precondition(raw == backup)
        list = try WatchList.load(from: file, now: 200)
        let new = chat([main, branch, middle], "New while closed")
        let latest = CatalogEntry(chat: new, created: 160, active: 190)
        list.reconcile(entries + [latest], now: 200)
        precondition(list.ids.contains(new.id) && list.firstEligible[new.id] == 100)

        // A branch override applies to descendants only. Its unchecked child
        // stays excluded even after going back to inheritance.
        let branchModes: [String: WatchMode] = [main.id: .new, a.id: .manual]
        try list.apply(original: list, selected: list.ids, modes: branchModes, choices: choices, now: 201)
        let blocked = chat([main, branch], "Blocked")
        let missing = CatalogEntry(chat: blocked, created: 204, active: 206)
        list.reconcile([missing], now: 205)
        precondition(!list.ids.contains(blocked.id) && list.modes[a.id] == .manual)
        let overrides: [String: WatchMode] = [main.id: .new, a.id: .manual, b.id: .all]
        try list.apply(original: list, selected: list.ids.subtracting([leaf.id]), modes: overrides,
                       choices: choices + [new], now: 206)
        let descendant = chat([main, branch, middle], "Under All")
        let after = CatalogEntry(chat: descendant, created: 207, active: 207)
        list.reconcile(entries + [missing, after], now: 208)
        precondition(list.ids.contains(descendant.id) && !list.ids.contains(leaf.id) && !list.ids.contains(blocked.id))
        try list.apply(original: list, selected: list.ids, modes: [main.id: .new],
                       choices: choices + [blocked, descendant, new], now: 209)
        list.reconcile(entries + [missing, after], now: 210)
        precondition(list.ids.contains(blocked.id) && !list.ids.contains(leaf.id))
        precondition(list.modes == [main.id: .new] && list.excludedIDs == [leaf.id, excluded.id])
        try list.apply(original: list, selected: list.ids.union([leaf.id]).subtracting([a.id]),
                       modes: list.modes, choices: choices, now: 211)
        list.reconcile(entries, now: 212)
        precondition(!list.ids.contains(a.id) && list.ids.contains(leaf.id) && !list.excludedIDs.contains(leaf.id))
        precondition(ThreadTree(list.chats).rows().first?.descendants.count == list.chats.count)
        // Removing an override can bring old chats into scope: establish a safe
        // baseline rather than surfacing a result from the manual interval.
        precondition(list.firstEligible[blocked.id]! >= 209)
    }

    static func checkNewMainThreads(in root: URL) throws {
        let folder = root.appendingPathComponent("new-mains")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("tracked.json")
        let path = folder.appendingPathComponent("state.sqlite").path
        let prior = Data(#"{"version":2,"chats":[],"rules":{},"firstEligible":{}}"#.utf8)
        try prior.write(to: file)
        let draft = try WatchList.load(from: file, now: 100.5)
        precondition(draft.watchNewThreads && draft.watchingForNewChats)
        let backup = try Data(contentsOf: WatchList.backup(for: file))
        precondition(backup == prior)
        var db: OpaquePointer?
        precondition(sqlite3_open(path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func exec(_ sql: String) {
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        exec("""
        CREATE TABLE threads (id TEXT, name TEXT, title TEXT, attached_thread_parent_id TEXT,
                              recency_at INTEGER, created_at INTEGER, created_at_ms INTEGER, thread_source TEXT)
        """)
        @discardableResult
        func add(_ title: String, _ millis: Int, _ parent: String? = nil, source: String = "user") -> String {
            let id = UUID().uuidString.lowercased()
            let link = parent.map { "'\($0)'" } ?? "NULL"
            exec("INSERT INTO threads VALUES ('\(id)', '\(title)', '', \(link), 500, \(millis / 1000), \(millis), '\(source)')")
            return id
        }
        let old = add("Existing", 100499)
        let main = add("New", 100501)
        let first = add("First", 100510, main)
        add("Older chat moved here", 99000, main)
        add("First chat under old main", 101000, old)
        let nested = add("Nested", 110000, first)
        let deeper = add("Deeper", 111000, nested)
        add("Missing parent", 110000, UUID().uuidString.lowercased())
        add("Agent parent", 110000, add("Agent", 105000, source: "subagent"))
        // Both the new main thread and its first quick turn appeared while the app was closed.
        let reopened = try WatchList.load(from: file, now: 200)
        let catalog = try CatalogEntry.read(path: path)
        // Opening the picker before the next background poll must use the same selection.
        let picker = try reopened.syncing(catalog, to: file)
        var list = try WatchList.load(from: file, now: 201)
        precondition(picker == list)
        list.reconcile(catalog, now: 201)
        guard list.ids == [first, nested, deeper], list.modes == [main: .new],
              list.firstEligible[first] == 100, list.firstEligible[deeper] == 100
        else {
            print("New must discover all three levels even if the app was closed. Found \(list.chats.count) chats.")
            exit(1)
        }
        let unchanged = list
        try list.apply(original: draft, selected: [], modes: [:], choices: [], now: 201)
        precondition(list == unchanged)
        try list.apply(original: list, selected: [], modes: list.modes, choices: list.chats, now: 202)
        try list.save(to: file)
        let next = add("Next", 203000, main)
        list = try WatchList.load(from: file, now: 204)
        list.reconcile(try CatalogEntry.read(path: path), now: 204)
        precondition(list.chats.map(\.id) == [next])
        try list.apply(original: list, selected: [], modes: [main: .manual], choices: list.chats, now: 205)
        try list.save(to: file)
        add("Manual", 206000, main)
        list = try WatchList.load(from: file, now: 207)
        list.reconcile(try CatalogEntry.read(path: path), now: 207)
        precondition(list.chats.isEmpty && list.modes[main] == .manual)
        try list.apply(original: list, selected: [], modes: list.modes, choices: [], watchNewThreads: false, now: 208)
        try list.save(to: file)
        let off = add("While off", 209000)
        add("Off", 209100, off)
        list = try WatchList.load(from: file, now: 210)
        precondition(!list.watchingForNewChats)
        list.reconcile(try CatalogEntry.read(path: path))
        precondition(list.chats.isEmpty)
        try list.apply(original: list, selected: [], modes: list.modes, choices: [], watchNewThreads: true, now: 211)
        add("Still off", 212000, off)
        let after = add("After reactivation", 213000)
        let latest = add("After", 213500, after)
        list.reconcile(try CatalogEntry.read(path: path))
        precondition(list.chats.map(\.id) == [latest] && list.modes[after] == .new)
        try list.apply(original: list, selected: list.ids, modes: list.modes, choices: list.chats,
                       watchNewThreads: false, now: 214)
        let sibling = add("Still watching", 215000, after)
        list.reconcile(try CatalogEntry.read(path: path))
        precondition(list.chats.map(\.id) == [latest, sibling] && list.watchingForNewChats)
    }

    static func checkCatalog(in root: URL) throws {
        let path = root.appendingPathComponent("state.sqlite").path
        var db: OpaquePointer?
        precondition(sqlite3_open(path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let group = UUID().uuidString.lowercased()
        let child = UUID().uuidString.lowercased()
        let sql = """
        CREATE TABLE threads (id TEXT, name TEXT, title TEXT, attached_thread_parent_id TEXT,
                              recency_at INTEGER, created_at INTEGER, thread_source TEXT);
        INSERT INTO threads VALUES ('\(group)', 'Main', '', NULL, 1, 1, 'user');
        INSERT INTO threads VALUES ('\(child)', '', 'Child', '\(group)', 14, 13, 'user');
        INSERT INTO threads VALUES ('\(UUID().uuidString)', 'Agent', '', '\(group)', 15, 14, 'agent');
        """
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        let legacy = try CatalogEntry.read(path: path)
        precondition(legacy.count == 1 && legacy[0].chat.group == "Main" && legacy[0].created == 13)
        precondition(legacy[0].mainCreated == 1)
        precondition(sqlite3_exec(db, "ALTER TABLE threads ADD created_at_ms INTEGER; UPDATE threads SET created_at_ms=13789", nil,nil,nil) == SQLITE_OK)
        let accurate = try CatalogEntry.read(path: path)
        precondition(accurate.count == 1 && accurate[0].created == 13.789)
        // A corrupt cycle elsewhere in the catalog must never hang a poll or
        // disrupt valid descendants. Exercise paths deeper than the UI indent cap.
        let x = UUID().uuidString.lowercased(), y = UUID().uuidString.lowercased()
        var insert = """
        INSERT INTO threads VALUES ('\(x)', 'X', '', '\(y)', 1, 1, 'user', 0);
        INSERT INTO threads VALUES ('\(y)', 'Y', '', '\(x)', 1, 1, 'user', 0);
        """
        var parent = child
        for depth in 2...120 {
            let next = UUID().uuidString.lowercased()
            insert += "INSERT INTO threads VALUES ('\(next)', 'Chat', '', '\(parent)', \(depth), 1, 'user', 0);"
            parent = next
        }
        precondition(sqlite3_exec(db, insert, nil, nil, nil) == SQLITE_OK)
        let deep = try CatalogEntry.read(path: path)
        precondition(deep.count == 120)
        let leaf = deep.first { $0.chat.id == parent }!
        precondition(leaf.chat.path.count == 120 && leaf.chat.root.id == group && leaf.mainCreated == 13.789)
        let tree = ThreadTree(deep.map(\.chat))
        precondition(tree.rows().last?.id == parent && tree.rows().first?.descendants.count == 120)
        precondition(tree.rows(collapsed: [child]).map(\.id) == [group, child])
    }
}
