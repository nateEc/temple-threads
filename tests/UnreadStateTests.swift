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
        let ok = Data(#"{"service":"temple-threads","version":"1.3.1","threads":[]}"#.utf8)
        let busy = Data(#"{"service":"temple-threads","version":"1.3.1","error":"history_busy"}"#.utf8)
        let alien = Data(#"{"service":"other","version":"1.3.1","threads":[]}"#.utf8)
        precondition((try? Snapshot.decode(ok, status: 200, version: "1.3.1"))?.threads == [])
        do { _ = try Snapshot.decode(busy, status: 503, version: "1.3.1"); preconditionFailure() }
        catch { precondition(error as? ServiceIssue == .historyBusy) }
        precondition((try? Snapshot.decode(alien, status: 200, version: "1.3.1")) == nil)
        precondition((try? Snapshot.decode(ok, status: 200, version: "1.3")) == nil)
        print("Unread state, short first turns, catch-up and service identity tests passed")
    }
}
