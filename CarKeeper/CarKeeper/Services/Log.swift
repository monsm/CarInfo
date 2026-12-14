import os

enum Log {
    private static let lifecycle = os.Logger(subsystem: "com.you.CarKeeper", category: "lifecycle")

    static func notice(_ message: String) {
        lifecycle.notice("\(message, privacy: .public)")
    }

    static func error(_ message: String) {
        lifecycle.error("\(message, privacy: .private)")
    }
}
