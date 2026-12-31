import Foundation

public enum AppInfo {
    public static let bundleID = "app.keyboardfingerprint.mac"
    public static let guardLabel = "app.keyboardfingerprint.guard"
    public static let watcherLabel = "app.keyboardfingerprint.watcher"
    public static let name = "Keyboard Fingerprint"
}

public enum Paths {
    /// KF_HOME moves everything to another folder (tests and previews).
    public static var root: URL {
        if let custom = ProcessInfo.processInfo.environment["KF_HOME"], !custom.isEmpty { return URL(fileURLWithPath: custom, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Keyboard Fingerprint", isDirectory: true)
    }
    public static func ensureRoot() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

/// Short messages to the system log. Never log key codes or characters: the log must not become a keylogger.
public enum Log {
    nonisolated(unsafe) public static var verbose = ProcessInfo.processInfo.environment["KF_VERBOSE"] != nil
    public static func info(_ category: String, _ message: @autoclosure () -> String) { write(category, message()) }
    public static func debug(_ category: String, _ message: @autoclosure () -> String) { if verbose { write(category, message()) } }
    public static func warn(_ category: String, _ message: @autoclosure () -> String) { write(category, "WARNING: " + message()) }
    public static func error(_ category: String, _ message: @autoclosure () -> String) { write(category, "ERROR: " + message()) }
    private static func write(_ category: String, _ message: String) { NSLog("[%@] %@", category, message) }
}
