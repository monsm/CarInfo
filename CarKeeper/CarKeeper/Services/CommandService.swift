import Foundation

struct CommandReceipt {
    let taskId: String
}

enum CommandService {
    static func submit(cmd: String, carId: String, pin: String,
                       temperature: Int = 17) async throws -> CommandReceipt {
        let data = try await APIClient.shared.sendControlCommand(
            cmd: cmd, carId: carId, pin: pin, temperature: temperature)
        let taskId = data.flatMap { ciString($0, ["TaskId", "taskId"]) } ?? ""
        return CommandReceipt(taskId: taskId)
    }
}
