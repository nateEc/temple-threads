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
        print("Auto Watch migration, discovery, selection merge, modes, recovery and catalog passed")
    }

    enum TestError: Error { case overwroteNewerVersion, missedFirstChat }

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
        add("Nested", 110000, first)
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
        guard list.chats.map(\.id) == [first], list.modes == [main: .new], list.firstEligible[first] == 100
        else { throw TestError.missedFirstChat }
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
    }
}
