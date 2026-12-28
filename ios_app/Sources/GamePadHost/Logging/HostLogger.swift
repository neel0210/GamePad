#if os(macOS)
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
    private var backingEntries: [LogEntry] = []
    private let lock = NSLock()
    private let maxEntries = 300

    private init() {}

    public func log(_ message: String, level: LogLevel = .info) {
        let entry = LogEntry(timestamp: Date(), level: level, message: message)
        lock.lock()
        backingEntries.append(entry)
        if backingEntries.count > maxEntries {
            backingEntries.removeFirst(backingEntries.count - maxEntries)
        }
        let snapshot = backingEntries
        lock.unlock()

        DispatchQueue.main.async {
            self.entries = snapshot
        }
    }

    public func clear() {
        lock.lock()
        backingEntries.removeAll()
        lock.unlock()
        DispatchQueue.main.async {
            self.entries = []
        }
    }
}
#endif
