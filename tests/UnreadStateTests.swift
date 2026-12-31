import Foundation

@main
struct UnreadStateTests {
    static func main() {
        let suite = "UnreadStateTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var state = UnreadState(defaults: defaults)
        precondition(!state.observe(id: "a", lastTurnID: "history"))
        precondition(!state.observe(id: "b", lastTurnID: nil))
        precondition(defaults.string(forKey: "last.b") == "")
        precondition(state.ids.isEmpty)

        // A new result can arrive between polls, even while the next turn is running.
        precondition(state.observe(id: "b", lastTurnID: "first"))
        precondition(state.observe(id: "a", lastTurnID: "second"))
        precondition(!state.observe(id: "a", lastTurnID: "second"))
        precondition(!state.observe(id: "a", lastTurnID: nil))
        precondition(defaults.stringArray(forKey: "unread") == ["a", "b"])

        state = UnreadState(defaults: defaults)
        precondition(state.ids == ["a", "b"])
        precondition(!state.observe(id: "a", lastTurnID: "second"))
        precondition(state.observe(id: "b", lastTurnID: "second"))
        precondition(state.ids.count == 2)
        state.markRead("a")
        state.markRead("a")
        precondition(UnreadState(defaults: defaults).ids == ["b"])
        precondition(!state.observe(id: "a", lastTurnID: "second"))
        precondition(state.observe(id: "a", lastTurnID: "third"))

        // Removing a watch also discards its baseline so re-adding it starts clean.
        state.remove(["b"])
        precondition(defaults.string(forKey: "last.b") == nil)
        precondition(UnreadState(defaults: defaults).ids == ["a"])
        precondition(!state.observe(id: "b", lastTurnID: "new history"))
        state.markRead("a")
        precondition(UnreadState(defaults: defaults).ids.isEmpty)
        state.remove(["a", "b"])
        precondition(defaults.string(forKey: "last.a") == nil)
        precondition(defaults.string(forKey: "last.b") == nil)
        func status(_ id: String, _ current: String?, empty: Bool = false, end: Double = 20) -> Session {
            let result = current.map { Turn(id: $0, status: "completed", duration: 200, started: 10, completed: end) }
            return Session(id: id, title: "Side chat", parent: "group", group: "Group",
                           state: current == nil ? "unknown" : "idle", started: nil, last: result, empty: empty)
        }
        let first = status("fresh", "t1")
        precondition(state.ingest([status("fresh", nil, empty: true)], firstEligible: [:]).isEmpty)
        precondition(state.ingest([first], firstEligible: [:]) == [first])
        precondition(state.ids.contains("fresh"))
        // A muted result must never reappear as an alert on the next, authorized poll.
        precondition(state.ingest([first], firstEligible: [:]).isEmpty)
        precondition(state.ingest([status("uncertain", nil)], firstEligible: [:]).isEmpty)
        precondition(state.ingest([status("uncertain", "old")], firstEligible: [:]).isEmpty)
        let caughtUp = status("auto", "t1")
        let historical = status("backfill", "t1", end: 1)
        precondition(state.ingest([caughtUp, historical], firstEligible: ["auto": 20, "backfill": 10]) == [caughtUp])
        precondition(state.ids == ["fresh", "auto"])
        // The storage history can already contain a result that predates this launch.
        state = UnreadState(defaults: defaults, launchedAt: 20.5)
        let correction = try! JSONDecoder().decode(Session.self, from: Data(#"""
        {"id":"push","title":"Push","parent":"main","group":"Group","state":"running",
         "previousHistoryTurnID":"old-public","last":{"id":"old-storage","status":"completed","completed":19}}
        """#.utf8))
        precondition(!state.observe(id: "push", lastTurnID: "old-public"))
        precondition(state.ingest([correction], firstEligible: [:]).isEmpty, "Historical alias correction emitted an alert")
        precondition(defaults.string(forKey: "last.push") == "old-storage")
        precondition(state.ids == ["fresh", "auto"])
        precondition(state.ingest([correction], firstEligible: [:]).isEmpty)
        func resolved(_ id: String, end: TimeInterval?) -> Session {
            let turn = Turn(id: "new-storage", status: "completed", duration: nil, started: 10, completed: end)
            return Session(id: id, title: "Push", parent: "main", group: "Group", state: "idle",
                           started: nil, last: turn, empty: nil, previousHistoryTurnID: "old-public")
        }
        // Only a matching old ID is corrected. Keep existing unread dots and ordinary catch-up.
        precondition(state.observe(id: "fresh", lastTurnID: "old-public"))
        precondition(state.ingest([resolved("fresh", end: 19)], firstEligible: [:]).isEmpty)
        precondition(state.ids.contains("fresh"))
        let catchUp = resolved("push", end: 19)
        precondition(state.ingest([catchUp], firstEligible: [:]) == [catchUp])
        let automatic = resolved("new", end: 19)
        precondition(state.ingest([automatic], firstEligible: ["new": 18]) == [automatic])
        // A turn begun before launch can finish during or after launch. Missing end time is ambiguous.
        for (id, end) in [("during", 20.0 as Double?), ("after", 21), ("unknown-end", nil)] {
            precondition(!state.observe(id: id, lastTurnID: "old-public"))
            let result = resolved(id, end: end)
            precondition(state.ingest([result], firstEligible: [:]) == [result])
            precondition(state.ingest([result], firstEligible: [:]).isEmpty)
        }
        let ok = Data(#"{"service":"temple-threads","version":"1.4.2","threads":[]}"#.utf8)
        let busy = Data(#"{"service":"temple-threads","version":"1.4.2","error":"history_busy"}"#.utf8)
        let alien = Data(#"{"service":"other","version":"1.4.2","threads":[]}"#.utf8)
        precondition((try? Snapshot.decode(ok, status: 200, version: "1.4.2"))?.threads == [])
        do { _ = try Snapshot.decode(busy, status: 503, version: "1.4.2"); preconditionFailure() }
        catch { precondition(error as? ServiceIssue == .historyBusy) }
        precondition((try? Snapshot.decode(alien, status: 200, version: "1.4.2")) == nil)
        precondition((try? Snapshot.decode(ok, status: 200, version: "1.4.1")) == nil)
        let nested = Data(#"""
        {"service":"temple-threads","version":"1.4.2","threads":[
          {"id":"nested","title":"Search","parent":"side","group":"Search","state":"idle",
           "ancestors":[{"id":"main","title":"Shop"},{"id":"side","title":"Search"}],
           "last":{"id":"historical","status":"completed","completed":15}}
        ]}
        """#.utf8)
        let chats = try! Snapshot.decode(nested, status: 200, version: "1.4.2").threads
        precondition(chats[0].chat.path.map(\.id) == ["main", "side"])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        state = UnreadState(defaults: defaults, dashboardFile: file)
        func published() -> Set<String> {
            try! JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: file))
        }
        precondition(published() == state.ids)
        precondition(state.ingest(chats, firstEligible: ["nested": 20]).isEmpty)
        precondition(!published().contains("nested"))
        precondition(state.ingest([status("nested", "fresh-result")], firstEligible: ["nested": 20]).count == 1)
        precondition(published() == state.ids && published().contains("nested"))
        state.markRead("nested")
        precondition(published() == state.ids && !published().contains("nested"))
        print("Unread state, short first turns, catch-up and service identity tests passed")
    }
}
