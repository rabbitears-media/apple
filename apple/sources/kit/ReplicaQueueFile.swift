import Foundation
import GRDB
import Synchronization

extension Replica {
    /// Foreign keys are off on every connection, so an action's touched
    /// keys are deleted with it by hand. `at` is a UTC instant in Unix
    /// milliseconds; key parts keep the type each was stored with.
    static let queueSchema = """
        CREATE TABLE IF NOT EXISTS action (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            uuid TEXT NOT NULL UNIQUE,
            operation_id TEXT NOT NULL,
            method TEXT NOT NULL,
            path TEXT NOT NULL,
            body BLOB,
            profile_id BLOB NOT NULL,
            at INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS action_touch (
            action INTEGER NOT NULL,
            table_name TEXT NOT NULL,
            key1 NOT NULL,
            key2,
            key3
        );
        CREATE INDEX IF NOT EXISTS action_touch_action ON action_touch(action);
        CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value);
        """

    /// Every replica's kept values are written here, in the order kept, off the caller's thread, which a
    /// writer of the replica holding the queue's lock would otherwise stall for seconds.
    static let keeping = DispatchQueue(label: "\(AppIdentifier.base).kept")
    /// Values kept but not yet written, by queue file and key, which `kept` reads first.
    private static let unwritten = Mutex([String: [String: Data]]())

    /// A value kept in the queue's `meta` by key, which outlives every
    /// snapshot, for reading before there is one; nil when none or unreadable.
    public func kept(_ key: String) -> Data? {
        let path = queueFile.path(percentEncoded: false)
        if let value = Self.unwritten.withLock({ $0[path]?[key] }) { return value }
        var configuration = Configuration()
        configuration.readonly = true
        configuration.busyMode = .timeout(2)
        let queue = try? DatabaseQueue(path: path, configuration: configuration)
        return try? queue?.read { try Data.fetchOne($0, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key]) }
    }

    /// Best effort, once opened; `kept` reads it at once.
    public func keep(_ value: Data, as key: String) {
        let path = queueFile.path(percentEncoded: false)
        Self.unwritten.withLock { $0[path, default: [:]][key] = value }
        Self.keeping.async {
            var configuration = Configuration()
            configuration.busyMode = .timeout(2)
            let queue = try? DatabaseQueue(path: path, configuration: configuration)
            try? queue?.write {
                try $0.execute(
                    sql: "INSERT INTO meta VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value",
                    arguments: [key, value])
            }
            // A later value of the key stays until its own write.
            Self.unwritten.withLock { if $0[path]?[key] == value { $0[path]?[key] = nil } }
        }
    }
}
