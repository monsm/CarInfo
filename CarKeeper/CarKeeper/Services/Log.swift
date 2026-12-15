import os

enum Log {
    enum Category {
        case lifecycle
        case network
        case cache
        case messages
    }

    private static let subsystem = "com.you.CarKeeper"
    private static let lifecycleLogger = os.Logger(subsystem: subsystem, category: "lifecycle")
    private static let networkLogger = os.Logger(subsystem: subsystem, category: "network")
    private static let cacheLogger = os.Logger(subsystem: subsystem, category: "cache")
    private static let messagesLogger = os.Logger(subsystem: subsystem, category: "messages")

    private static func logger(_ category: Category) -> os.Logger {
        switch category {
        case .lifecycle: return lifecycleLogger
        case .network: return networkLogger
        case .cache: return cacheLogger
        case .messages: return messagesLogger
        }
    }

    static func debug(_ message: String, _ category: Category = .lifecycle) {
        logger(category).debug("\(message, privacy: .public)")
    }

    static func notice(_ message: String, _ category: Category = .lifecycle) {
        logger(category).notice("\(message, privacy: .public)")
    }

    static func error(_ message: String, _ category: Category = .lifecycle) {
        logger(category).error("\(message, privacy: .private)")
    }
}
