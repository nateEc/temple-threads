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
        print("Unread state tests passed")
    }
}
