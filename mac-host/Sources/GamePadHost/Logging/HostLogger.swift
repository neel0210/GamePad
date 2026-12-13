import Foundation

public enum LogLevel: String, Sendable {
    case info = "INFO"
    case warn = "WARN"
    case error = "ERROR"
}

public struct LogEntry: Identifiable, Sendable {
    public let id = UUID()
    public let timestamp: Date
    public let level: LogLevel
    public let message: String
}

public final class HostLogger: ObservableObject, @unchecked Sendable {
    public static let shared = HostLogger()

    @Published public private(set) var entries: [LogEntry] = []
    private let lock = NSLock()
    private let maxEntries = 300

    private init() {}

    public func log(_ message: String, level: LogLevel = .info) {
        let entry = LogEntry(timestamp: Date(), level: level, message: message)
        lock.lock()
        var current = entries
        current.append(entry)
        if current.count > maxEntries {
            current.removeFirst(current.count - maxEntries)
        }
        lock.unlock()

        DispatchQueue.main.async {
            self.entries = current
        }
    }

    public func clear() {
        lock.lock()
        lock.unlock()
        DispatchQueue.main.async {
            self.entries = []
        }
    }
}
