import AppKit
import KFBrain
import KFCore
import KFSecurity
import SwiftUI

/// Draws every screen with made-up data into PNG files: `KeyboardFingerprint --render <folder>`. Used to check the
/// screens and for the download page. Nothing is recorded, read or locked.
@MainActor func renderScreens(to folder: URL) {
    _ = NSApplication.shared
    NSApp.appearance = NSAppearance(named: .aqua)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    func shot<V: View>(_ name: String, _ w: CGFloat = 860, _ h: CGFloat = 700, _ v: V) {
        let host = NSHostingView(rootView: v.frame(width: w, height: h)); host.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host; win.setFrameOrigin(NSPoint(x: -20000, y: -20000)); host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
    }
    func engine(_ f: (Engine) -> Void) -> Engine { let e = Engine(); e.now = example(); f(e); return e }
    func screen(_ name: String, _ h: CGFloat = 700, _ f: (Engine) -> Void) { shot(name, 860, h, RootView(e: engine(f))) }

    for s in SetupStep.allCases { screen("setup-\(s.rawValue + 1)") { $0.setup = s; $0.now.guardNeedsApproval = true; $0.now.inputMonitoring = true; $0.newRecovery = "K7QM-2XRD-9HFT-W4PC"; $0.newSecret = Data(repeating: 7, count: 20) } }
    screen("home-protected", 960) { _ in }
    screen("home-learning") { $0.now.state = .learning; $0.now.settings.mode = .learning; $0.now.typingHours = 6.67; $0.now.movementHours = 3.08; $0.now.days = 3 }
    screen("home-paused", 860) { $0.now.settings.pausedUntil = Date().addingTimeInterval(2520); $0.now.state = .paused(until: $0.now.settings.pausedUntil) }
    screen("home-problem") { $0.now.state = .problem(.inputMonitoring) }
    screen("home-removed") { $0.now.state = .problem(.vaultRemoved) }
    screen("training-ready", 860) { $0.page = .training }
    let t = Date().timeIntervalSince1970
    screen("training-review", 760) { $0.page = .training; $0.training = .review([TypingSession(start: t - 90000, end: t - 88700, app: "Safari", keyboard: "built-in", seconds: 900, windows: 90, maxDoubt: 4, confirmed: false), TypingSession(start: t - 7000, end: t - 6500, app: "Mail", keyboard: "built-in", seconds: 400, windows: 40, maxDoubt: 5, confirmed: true)]) }
    screen("training-running") { $0.page = .training; $0.training = .running(phase: .typing, done: 0.7) }
    var a = ModelInfo(), b = ModelInfo(); a.caught = 88; a.wrongAlarms = 5; b.caught = 96; b.wrongAlarms = 3
    screen("training-better", 860) { $0.page = .training; $0.training = .result([.init(device: "built-in", isTyping: true, old: a, new: b, better: true), .init(device: "trackpad", isTyping: false, old: a, new: b, better: true)]) }
    screen("training-first", 760) { $0.page = .training; $0.training = .result([.init(device: "built-in", isTyping: true, old: nil, new: { var x = b; x.wrongAlarms = 0; return x }(), better: true)]) }
    screen("activity", 760) { $0.page = .activity }
    screen("activity-why", 1120) { $0.page = .activity; $0.openEntry = $0.now.activity[1].id }
    for x in SettingsTab.allCases { screen("settings-\(x.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))", 800) { $0.page = .settings; $0.settingsTab = x } }
    screen("question-was-that-you") { $0.question = .wasThatYou($0.now.activity[1].id) }
    screen("question-someone-else") { $0.question = .someoneElse }
    screen("question-new-finger") { $0.question = .newFinger }
    screen("question-new-keyboard") { $0.question = .newKeyboard(id: "x", name: "Keychron K3") }
    shot("sheet-add-device", 460, 420, AddDevice(e: engine { $0.now.connected = [.init(id: "k", name: "Keychron K3", kind: .keyboard)] }, close: {}))
    let ask = engine { _ in }; shot("sheet-code", 420, 300, AskCode(e: ask, q: .init(why: "Confirm that all fingers are yours", done: { _ in })))
    for (n, m, k) in [("shield", ShieldModel.Mode.touchID, nil), ("shield-keyboard", .touchID, "Keychron K3"), ("shield-code", .authCode, nil), ("shield-recovery", .recovery, nil), ("shield-new-finger", .newFinger, nil)] as [(String, ShieldModel.Mode, String?)] {
        let s = ShieldModel(); s.mode = m; s.newKeyboard = k; s.typed = m == .authCode ? "507" : m == .recovery ? "K7QM2X" : ""
        shot(n, 1100, 700, ShieldView(model: s))
    }
    shot("icon", 1024, 1024, AppIcon())
}

@MainActor private func example() -> Snapshot {
    var s = Snapshot()
    s.state = .protected; s.settings.mode = .protecting; s.settings.ignoredApps = ["com.apple.calculator": "Calculator"]; s.settings.keyboards["ext"] = "Magic Keyboard"
    s.devices = [.init(id: "built-in", name: "MacBook keyboard", kind: .keyboard, hours: 34, trainedHours: 24), .init(id: "ext", name: "Magic Keyboard", kind: .keyboard, hours: 1.17), .init(id: "trackpad", name: "Trackpad", kind: .trackpad, hours: 14, trainedHours: 9)]
    s.typingHours = 34; s.movementHours = 14; s.days = 12; s.newTypingHours = 10.33; s.newMovementHours = 4.75; s.lastTraining = Date().addingTimeInterval(-13 * 86400)
    s.week = zip(["Fri", "Sat", "Sun", "Mon", "Tue", "Wed", "Thu"], [1.58, 2.33, 1, 2.83, 2, 0, 0.58]).map { .init(id: $0, label: $0, hours: $1) }
    s.recentApps = ["com.apple.mail", "com.apple.Safari", "com.apple.Notes", "com.apple.MobileSMS", "com.apple.TextEdit"]
    s.rhythm = Wave.example; s.path = Trail.example
    s.fingerCount = 2; s.fingersChecked = Date(); s.totpAdded = Date().addingTimeInterval(-27 * 86400); s.recoveryMade = s.totpAdded
    s.usesGuard = true; s.inputMonitoring = true; s.accessibility = true; s.recordedDays = ["2026-12-30"]
    var e = Explanation()
    e.usual = (0..<32).map { (i: Int) -> Explanation.Key in
        let x = Double(i), g: Double = i % 7 == 6 ? 0.28 : 0.13 + 0.03 * sin(x), h: Double = 0.095 + 0.02 * cos(x * 1.7)
        return Explanation.Key(gap: g, hold: h, odd: false)
    }
    e.typed = e.usual.enumerated().map { (i, k) -> Explanation.Key in
        let g: Double = i % 3 == 0 ? 2.3 : 1.5, h: Double = i % 4 == 1 ? 1.9 : 1.4
        return Explanation.Key(gap: k.gap * g, hold: k.hold * h, odd: i % 3 == 0 || i % 4 == 1)
    }
    e.hold = 0.15; e.holdRange = .init(low: 0.08, high: 0.12); e.gap = 0.30; e.gapRange = .init(low: 0.09, high: 0.18)
    let xy: [(Double, Double)] = [(0, 0), (60, -50), (70, 10), (130, -40), (150, 5), (220, -45)]
    e.path = xy.map { Explanation.Point(x: $0.0, y: $0.1) }; e.usualPath = Trail.example; e.movedLikeOwner = false
    e.doubt = [0.4, 0.9, 1.1, 1.8, 2.2, 2.9, 3.1, 3.8, 4.4, 5.2]; e.line = 5
    let now = Date()
    s.activity = [
        ActivityEntry(date: now.addingTimeInterval(-600), kind: .unlocked, title: "Unlocked with Touch ID", detail: "After 40 seconds"),
        ActivityEntry(date: now.addingTimeInterval(-660), kind: .locked, title: "Screen locked", detail: "Keys held longer and longer waits, in Mail", from: now.timeIntervalSince1970 - 760, to: now.timeIntervalSince1970 - 660, app: "Mail", keyboard: "built-in", explanation: e),
        ActivityEntry(date: now.addingTimeInterval(-5000), kind: .lookedDifferent, title: "Looked different for a moment", detail: "Longer waits between keys, in Slack", explanation: e, answer: .owner),
        ActivityEntry(date: now.addingTimeInterval(-90000), kind: .paused, title: "Paused for 15 minutes", detail: "Confirmed by you"),
        ActivityEntry(date: now.addingTimeInterval(-180000), kind: .trained, title: "New model in use", detail: "Trained on 24h of typing"),
    ]
    return s
}

/// The app icon: the typing wave on a white key.
struct AppIcon: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 186, style: .continuous).fill(LinearGradient(colors: [.white, Color(hex: 0xE6ECFA)], startPoint: .top, endPoint: .bottom)).shadow(color: .black.opacity(0.25), radius: 14, y: 10)
            HStack(spacing: 34) { ForEach(Array([0.22, 0.5, 0.86, 0.62, 1, 0.7, 0.34].enumerated()), id: \.offset) { i, h in Capsule().fill(i == 4 ? Tone.blue.ink : i % 2 == 0 ? Tone.blue.soft : Color(hex: 0x5C82D8)).frame(width: 50, height: 440 * h) } }
        }.frame(width: 824, height: 824).frame(width: 1024, height: 1024)
    }
}
