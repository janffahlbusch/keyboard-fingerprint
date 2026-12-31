import CoreGraphics
import Carbon

/// Input Monitoring is the one permission capture needs (listen-only event tap).
public enum Permissions {
    /// True if this process may listen to keyboard and pointer events system-wide.
    public static func hasInputMonitoring() -> Bool {
        CGPreflightListenEventAccess()
    }

    /// Shows the system prompt (first time only) and returns the current state.
    /// macOS usually needs the process restarted after the user grants access.
    @discardableResult
    public static func requestInputMonitoring() -> Bool {
        CGRequestListenEventAccess()
    }
}

extension InputCapture {
    /// True while a password field (or another app) holds secure input: no key events arrive then.
    public static func isSecureInputActive() -> Bool {
        IsSecureEventInputEnabled()
    }
}
