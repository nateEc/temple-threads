import Foundation
import Observation

@Observable
final class UnreadState {
    private let defaults: UserDefaults
    private let launchSecond: TimeInterval
    private let dashboardFile: URL?
    private(set) var ids: Set<String>

    init(defaults: UserDefaults = .standard, launchedAt: TimeInterval = Date().timeIntervalSince1970,
         dashboardFile: URL? = nil) {
        self.defaults = defaults
        self.dashboardFile = dashboardFile
        launchSecond = floor(launchedAt)
        ids = Set(defaults.stringArray(forKey: "unread") ?? [])
        publish()
    }

    /// Return only this poll's new results. The caller may discard alerts without losing unread dots.
    func ingest(_ sessions: [Session], firstEligible: [String: TimeInterval]) -> [Session] {
        sessions.filter { session in
            guard session.state != "unknown" || session.empty == true else { return false }
            let end = session.last?.completed ?? session.last?.started
            let since = firstEligible[session.id]
            let arrivedSinceActivation = end.map { $0 >= (since ?? .infinity) } ?? false
            // Only a confirmed completion before launch may correct a stale public-history baseline.
            let predatesLaunch = session.last?.completed.map { $0 < launchSecond } ?? false
            return observe(id: session.id, lastTurnID: session.last?.id, includeFirst: arrivedSinceActivation,
                           supersededTurnID: predatesLaunch ? session.previousHistoryTurnID : nil)
        }
    }

    /// A confirmed empty history sets a baseline before the first short turn.
    /// A missing result on a later poll must never erase a known turn.
    func observe(id: String, lastTurnID: String?, includeFirst: Bool = false,
                 supersededTurnID: String? = nil) -> Bool {
        let key = "last." + id
        let previous = defaults.string(forKey: key)
        let current = lastTurnID ?? ""
        guard previous != current, previous == nil || !current.isEmpty else { return false }
        defaults.set(current, forKey: key)
        if let supersededTurnID, supersededTurnID == previous { return false }
        guard previous != nil || (includeFirst && !current.isEmpty) else { return false }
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
        publish()
    }

    // The read-only dashboard needs only the IDs, never the notification baselines.
    private func publish() {
        guard let dashboardFile else { return }
        try? JSONEncoder().encode(ids.sorted()).write(to: dashboardFile, options: .atomic)
    }
}
