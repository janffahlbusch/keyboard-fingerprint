import Foundation
import KFBrain
import KFCore

/// SwiftUI has a `Settings` too.
typealias Settings = KFCore.Settings

/// Everything the screens show, as plain data. The engine fills it, the previews fill it with examples.
struct Snapshot {
    enum Problem: Equatable { case inputMonitoring, accessibility, capture, vaultRemoved, vaultUnreadable }
    enum State: Equatable { case learning, protected, paused(until: Date?), problem(Problem) }
    enum DeviceKind { case keyboard, trackpad, mouse }
    struct Device: Identifiable, Equatable {
        var id: String, name: String, kind: DeviceKind
        var hours = 0.0, trainedHours: Double?
        var isTrained: Bool { trainedHours != nil }
    }
    struct Day: Identifiable { var id: String, label: String, hours: Double }

    var state = State.learning
    var devices: [Device] = []
    var typingHours = 0.0, movementHours = 0.0, days = 0
    var newTypingHours = 0.0, newMovementHours = 0.0
    var lastTraining: Date?
    var week: [Day] = []
    var activity: [ActivityEntry] = []
    var settings = Settings()
    var recentApps: [String] = []                       // bundle ids
    var rhythm: [Double] = []                           // how long the last keys were held, 0 = pause
    var path: [Explanation.Point] = []
    var fingerCount: Int?, fingersChecked: Date?, fingersChanged = false, touchIDAvailable = true
    var totpAdded: Date?, recoveryMade: Date?
    var usesGuard = false, guardNeedsApproval = false
    var inputMonitoring = false, accessibility = false
    var hasBackup = false
    var connected: [Device] = []                        // plugged in now, not yet the owner's
    var recordedDays: [String] = []

    var goalReached: Bool { typingHours >= Goals.typingHours && movementHours >= Goals.movementHours && days >= Goals.days }
    var isProtecting: Bool { settings.mode == .protecting }
    var canTrain: Bool { isProtecting ? newTypingHours >= Goals.retrainHours : goalReached }
}

struct ActivityEntry: Codable, Identifiable {
    enum Kind: String, Codable { case locked, lookedDifferent, unlocked, paused, protecting, trained, settings, fingers, keyboard, problem }
    enum Answer: String, Codable { case owner, someoneElse }
    var id = UUID()
    var date = Date()
    var kind: Kind, title: String, detail: String
    var from: Double?, to: Double?, app: String?, keyboard: String?
    var explanation: Explanation?
    var answer: Answer?
}

enum Page: Hashable { case home, training, activity, settings }
enum SettingsTab: String, CaseIterable { case protection = "Protection", unlock = "Ways to unlock", devices = "Devices", data = "Data" }
enum TrainingStep {
    case ready, review([TypingSession]), running(phase: Brain.Phase, done: Double), result([Brain.Comparison])
}
enum SetupStep: Int, CaseIterable {
    case install, permissions, fingers, authApp, recovery, test
    var title: String { ["Install", "Permissions", "Fingers", "Auth app", "Recovery", "Test"][rawValue] }
}
/// Questions that cover the whole window until they are answered.
enum Question: Equatable { case wasThatYou(UUID), someoneElse, newFinger, newKeyboard(id: String, name: String) }

func hoursText(_ h: Double) -> String {
    let m = Int((h * 60).rounded())
    return m < 60 ? "\(m)m" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(String(format: "%02d", m % 60))m"
}
func dayText(_ d: Date) -> String {
    if Calendar.current.isDateInToday(d) { return "Today" }
    if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
    return d.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "en_GB")))
}
func dateText(_ d: Date) -> String { d.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "en_GB"))) }
func timeText(_ d: Date) -> String { 
    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
    return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
 }
