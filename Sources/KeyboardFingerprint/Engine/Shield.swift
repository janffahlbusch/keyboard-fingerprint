import AppKit
import KFCore
import KFSecurity
import LocalAuthentication
import SwiftUI

/// What the lock screen shows.
final class ShieldModel: ObservableObject {
    enum Mode: Equatable { case touchID, authCode, recovery, newFinger }
    @Published var mode = Mode.touchID
    @Published var typed = ""
    @Published var message = ""
    @Published var newKeyboard: String?                 // name, when an unknown keyboard is the reason
    @Published var isTest = false
    @Published var releasesAt: Date?
    /// Touch ID inside this window: no system dialog on top of the shield.
    @Published var context: LAContext?
    var touchIDAllowed = true
    var check: (Mode, String) -> CodeCheck = { _, _ in .notSetUp }
    var close: () -> Void = {}
    var modeChanged: (Mode) -> Void = { _ in }

    func show(_ m: Mode) { mode = m; typed = ""; message = ""; modeChanged(m) }

    func key(_ e: NSEvent) {
        if e.keyCode == 51 { if !typed.isEmpty { typed.removeLast() }; return }
        guard mode != .touchID else { return }
        // Top row and keypad digits by position, so they work without Shift on every layout.
        let digits: [UInt16: String] = [29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
                                        82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9"]
        if let d = digits[e.keyCode] { type(d) } else if mode == .recovery, let c = e.charactersIgnoringModifiers?.uppercased(), c.count == 1, c.first!.isLetter { type(c) }
    }
    func type(_ c: String) {
        let full = mode == .recovery ? 16 : 6
        guard typed.count < full else { return }
        typed += c; message = ""
        guard typed.count == full else { return }
        switch check(mode, typed) {
        case .accepted: break
        case .wrong(let left): message = "That is not right. \(left) \(left == 1 ? "try" : "tries") left."
        case .wait(let s): message = "Too many tries. Wait \(s < 120 ? "\(s) seconds" : "\(s / 60) minutes")."
        case .reused: message = "This code was already used. Wait for the next one."
        case .notSetUp: message = "This way to unlock is not set up."
        }
        typed = ""
    }
}

/// Covers every screen, above everything, until the owner proves who they are.
final class Shield {
    let model = ShieldModel()
    private(set) var isUp = false
    /// Tests set this: everything runs, but nothing covers the screen.
    var pretend = false
    private var windows: [ShieldWindow] = [], timer: Timer?, observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var captured = false
    private let keys = ShieldKeyFilter()

    func show() {
        guard !isUp else { return }
        isUp = true
        if pretend { return }
        captured = CGCaptureAllDisplays() == .success        // no Spaces, Mission Control or full-screen apps show through
        if !captured { Log.warn("shield", "could not capture the displays, using a normal top window") }
        model.modeChanged = { [weak self] in self?.keys.allowLetters = $0 == .recovery }
        rebuild(); keys.start(); hold()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in if !NSApp.isActive { self?.hold() } }
        func on(_ c: NotificationCenter, _ n: Notification.Name, _ f: @escaping () -> Void) { observers.append((c, c.addObserver(forName: n, object: nil, queue: .main) { _ in f() })) }
        on(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.rebuild(); self?.hold() }
        on(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in self?.hold() }
    }

    func hide() {
        guard isUp else { return }
        isUp = false
        defer { model.context?.invalidate(); model.context = nil; model.typed = ""; model.message = ""; model.newKeyboard = nil; model.isTest = false }
        if pretend { return }
        timer?.invalidate(); keys.stop()
        observers.forEach { $0.0.removeObserver($0.1) }; observers = []
        windows.forEach { $0.orderOut(nil) }; windows = []
        if captured { CGReleaseAllDisplays(); captured = false }
        NSApp.presentationOptions = []
    }

    private func hold() {
        guard isUp else { return }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableForceQuit, .disableSessionTermination, .disableHideApplication]
        windows.forEach { $0.orderFrontRegardless() }
        windows.first?.makeKey()
    }

    private func rebuild() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.enumerated().map { i, screen in
            let w = ShieldWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.setFrame(screen.frame, display: false)
            w.level = captured ? NSWindow.Level(rawValue: Int(CGShieldingWindowLevel())) : .screenSaver
            w.backgroundColor = NSColor(red: 0.07, green: 0.08, blue: 0.1, alpha: 1); w.isOpaque = true; w.hasShadow = false; w.isReleasedWhenClosed = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            w.contentView = NSHostingView(rootView: ShieldView(model: model, main: i == 0))
            w.onKey = { [weak self] in self?.model.key($0) }
            w.orderFrontRegardless()
            return w
        }
    }
}

final class ShieldWindow: NSWindow {
    var onKey: (NSEvent) -> Void = { _ in }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func keyDown(with e: NSEvent) { onKey(e) }
}
