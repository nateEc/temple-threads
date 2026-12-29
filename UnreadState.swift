import Foundation
import Observation

@Observable
final class UnreadState {
    private let defaults: UserDefaults
    private(set) var ids: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ids = Set(defaults.stringArray(forKey: "unread") ?? [])
    }

    /// The first poll establishes a baseline, even when no turn has finished yet.
    /// A missing result on a later poll must never erase a known turn.
    func observe(id: String, lastTurnID: String?) -> Bool {
        let key = "last." + id
        let previous = defaults.string(forKey: key)
        let current = lastTurnID ?? ""
        guard previous != current, previous == nil || !current.isEmpty else { return false }
        defaults.set(current, forKey: key)
        guard previous != nil else { return false }
        if !ids.contains(id) {
            ids.insert(id)
            save()
        }
        return true
    }

    func markRead(_ id: String) {
        guard ids.contains(id) else { return }
        ids.remove(id)
        save()
    }

    func remove(_ removed: Set<String>) {
        for id in removed { defaults.removeObject(forKey: "last." + id) }
        guard !ids.isDisjoint(with: removed) else { return }
        ids.subtract(removed)
        save()
    }

    private func save() {
        defaults.set(ids.sorted(), forKey: "unread")
    }
}
