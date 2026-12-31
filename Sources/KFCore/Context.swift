import Foundation

/// The app in front.
public struct FrontmostApp: Sendable, Equatable, Codable {
    public let bundleID: String?
    public let name: String
    public let pid: Int32
    /// The app declares itself a game (LSApplicationCategoryType ...-games). Games are never judged.
    public let isGame: Bool

    public init(bundleID: String?, name: String, pid: Int32, isGame: Bool = false) {
        self.bundleID = bundleID
        self.name = name
        self.pid = pid
        self.isGame = isGame
    }
}

public enum SessionEvent: String, Sendable, Codable {
    case screenLocked, screenUnlocked
    case systemWillSleep, systemDidWake
    case sessionResignedActive, sessionBecameActive   // fast user switching
}
