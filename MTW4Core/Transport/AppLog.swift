import Foundation
import OSLog

public protocol LogTree: AnyObject {
    func log(_ entry: AppLogEntry)
}

public final class SystemLogTree: LogTree {
    private let logger: Logger

    public init(
        subsystem: String = Bundle.main.bundleIdentifier ?? "local.mtw4.macos",
        category: String = "app"
    ) {
        logger = Logger(subsystem: subsystem, category: category)
    }

    public func log(_ entry: AppLogEntry) {
        let line = "\(entry.kind.rawValue) \(entry.message)"
        switch entry.kind {
        case .error:
            logger.error("\(line, privacy: .public)")
        case .info, .tx, .rx:
            logger.notice("\(line, privacy: .public)")
        }
    }
}

public final class CallbackLogTree: LogTree {
    private let handler: (AppLogEntry) -> Void

    public init(handler: @escaping (AppLogEntry) -> Void) {
        self.handler = handler
    }

    public func log(_ entry: AppLogEntry) {
        handler(entry)
    }
}

public enum AppLog {
    private static let lock = NSLock()
    private static var trees: [LogTree] = [SystemLogTree()]

    public static func plant(_ tree: LogTree) {
        lock.lock()
        trees.append(tree)
        lock.unlock()
    }

    public static func uprootAll() {
        lock.lock()
        trees.removeAll()
        lock.unlock()
    }

    public static func info(_ message: String) {
        write(.info, message)
    }

    public static func tx(_ message: String) {
        write(.tx, message)
    }

    public static func rx(_ message: String) {
        write(.rx, message)
    }

    public static func error(_ message: String) {
        write(.error, message)
    }

    public static func sessionNotice(_ message: String) {
        info(message)
    }

    public static func sessionError(_ message: String) {
        error(message)
    }

    private static func write(_ kind: AppLogEntry.Kind, _ message: String) {
        let entry = AppLogEntry(time: Date(), kind: kind, message: message)
        lock.lock()
        let snapshot = trees
        lock.unlock()
        for tree in snapshot {
            tree.log(entry)
        }
    }
}
