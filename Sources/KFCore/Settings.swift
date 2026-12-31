import Foundation

/// Turns readable data into something only this app on this Mac can read, and back. `name` is bound to the
/// content, so one file cannot be swapped for another.
public protocol Sealing {
    func seal(_ data: Data, name: String) throws -> Data
    func open(_ data: Data, name: String) throws -> Data
}

public enum Sensitivity: String, Codable, CaseIterable, Sendable {
    case early, balanced, late
    /// How much evidence against the owner it takes to lock.
    public var line: Double { switch self { case .early: 4; case .balanced: 5; case .late: 6.5 } }
}

/// How much data the first training needs. One place, because the screens and the logic both use it.
public enum Goals {
    public static let typingHours = 10.0, movementHours = 5.0, days = 5
    /// Show "Train with your new typing" after this much new typing.
    public static let retrainHours = 5.0
    /// Below this the models cannot be trained at all, whatever the hours say (about 2,000 keys, 5 minutes of movement).
    public static let minTypingWindows = 200, minPointerWindows = 100
}

/// Everything that decides how the app protects. Kept in the vault, never in a plain file.
public struct Settings: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case learning, protecting }
    public var mode: Mode = .learning
    public var sensitivity: Sensitivity = .balanced
    /// The line moves by itself: up after a wrong alarm, slowly down while there are none.
    public var line = Sensitivity.balanced.line
    public var windowsSinceLineMoved = 0
    /// Movement only counts when this is on. Off until tests on real Macs show it helps without wrong alarms.
    public var movementCounts = false
    public var ignoredApps: [String: String] = [:]                 // bundle id -> name
    public var keyboards: [String: String] = ["built-in": "MacBook keyboard"]   // the owner's keyboards: id -> name
    public var pausedUntil: Date?
    public var pausedUntilLock = false

    public init() {}
    public func isPaused(at now: Date = Date()) -> Bool { pausedUntilLock || (pausedUntil.map { $0 > now } ?? false) }

    public init(from decoder: Decoder) throws {        // missing keys keep their default, so old vaults still open
        let c = try decoder.container(keyedBy: CodingKeys.self), d = Settings()
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? d.mode
        sensitivity = try c.decodeIfPresent(Sensitivity.self, forKey: .sensitivity) ?? d.sensitivity
        line = try c.decodeIfPresent(Double.self, forKey: .line) ?? d.line
        windowsSinceLineMoved = try c.decodeIfPresent(Int.self, forKey: .windowsSinceLineMoved) ?? 0
        movementCounts = try c.decodeIfPresent(Bool.self, forKey: .movementCounts) ?? false
        ignoredApps = try c.decodeIfPresent([String: String].self, forKey: .ignoredApps) ?? [:]
        keyboards = try c.decodeIfPresent([String: String].self, forKey: .keyboards) ?? d.keyboards
        pausedUntil = try c.decodeIfPresent(Date.self, forKey: .pausedUntil)
        pausedUntilLock = try c.decodeIfPresent(Bool.self, forKey: .pausedUntilLock) ?? false
    }

    // The line learns within these limits.
    public static let lineMin = 4.0, lineMax = 8.0
    public mutating func wrongAlarm() { line = min(Self.lineMax, line + 0.5); windowsSinceLineMoved = 0 }
    public mutating func countWindow() {
        windowsSinceLineMoved += 1
        if windowsSinceLineMoved >= 1000 { windowsSinceLineMoved = 0; line = max(min(line, sensitivity.line), line - 0.25) }
    }
}
