import ApplicationServices
import Carbon

/// Capture needs to listen to events (listen-only event tap): Input Monitoring, or Accessibility, which includes it.
public enum Permissions {
    /// True if this process may listen to keyboard and pointer events system-wide.
    /// The first answer is remembered by macOS until the app restarts, the second one is always current.
    public static func hasInputMonitoring() -> Bool {
        CGPreflightListenEventAccess() || AXIsProcessTrusted()
    }

    /// Shows the system prompt (first time only) and returns the current state.
    /// macOS usually needs the process restarted after the user grants access. While the app is in the Accessibility
    /// list but switched off, macOS refuses at once: no prompt, no entry in the list. So ask for Accessibility first.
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
