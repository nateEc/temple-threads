import Foundation

struct Turn: Decodable, Equatable {
    let id: String
    let status: String
    let duration: Int?
    let started, completed: TimeInterval?

    var label: String {
        switch status {
        case "completed": return "Completed"
        case "interrupted": return "Interrupted"
        case "failed": return "Failed"
        default: return "Idle"
        }
    }
}

struct Session: Decodable, Identifiable, Equatable {
    let id, title, parent, group, state: String
    let started: Double?
    let last: Turn?
    let empty: Bool?
    var previousHistoryTurnID: String? = nil
    var ancestors: [ThreadRef]? = nil
    var chat: SideChat {
        SideChat(id: id, title: title, parent: parent, group: group, ancestors: ancestors)
    }
}

enum ServiceIssue: String, Error {
    case starting, disconnected, wrongService, incompatible
    case watchList = "watch_list"
    case newerList
    case historyMissing = "history_missing"
    case historyBusy = "history_busy"
    case historySchema = "history_schema"
    case historyUnavailable = "history_unavailable"

    var message: String {
        switch self {
        case .starting: return "Checking your side chats…"
        case .disconnected: return "Can’t reach the local dashboard on port 8764. Retrying automatically."
        case .wrongService: return "Port 8764 returned an unexpected response. Check the dashboard service."
        case .incompatible: return "The dashboard and app versions differ. Reinstall Temple Threads."
        case .watchList: return "Can’t read the saved watch list. Check tracked.json or restore a backup."
        case .newerList: return "This watch list requires a newer version of Temple Threads."
        case .historyMissing: return "No local turn history found. Open Codex and start a conversation."
        case .historyBusy: return "Codex history is busy. Retrying automatically."
        case .historySchema: return "Codex history has an unsupported format. Check for an app update."
        case .historyUnavailable: return "Can’t read local Codex history. Check file access."
        }
    }
}

struct Snapshot: Decodable {
    let threads: [Session]

    static func decode(_ data: Data, status: Int, version: String) throws -> Self {
        struct Header: Decodable {
            let service, version: String
            let error: String?
        }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.service == "temple-threads"
        else { throw ServiceIssue.wrongService }
        guard header.version == version else { throw ServiceIssue.incompatible }
        if let error = header.error { throw ServiceIssue(rawValue: error) ?? .wrongService }
        guard status == 200, let snapshot = try? decoder.decode(Self.self, from: data) else {
            throw ServiceIssue.wrongService
        }
        return snapshot
    }
}
