import Foundation

struct PendingCommand: Codable {
    let taskId: String
    let cmd: String
    let name: String
    let startedAt: String
    let carId: String
}

enum ControlPendingStore {
    private static let key = "carkeeper_pending_control_task"

    static func save(_ p: PendingCommand) {
        if let data = try? JSONEncoder().encode(p) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func load() -> PendingCommand? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PendingCommand.self, from: data)
    }
}
