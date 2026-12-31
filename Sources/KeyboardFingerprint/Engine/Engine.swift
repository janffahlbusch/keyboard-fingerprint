import AppKit
import KFBrain
import KFCapture
import KFCore
import KFFeatures
import KFSecurity
import LocalAuthentication
import ServiceManagement
import SwiftUI

/// Connects everything: input -> decisions -> lock screen, and the screens' buttons -> changes.
/// Main thread only. The models and recordings live on `work`.
final class Engine: ObservableObject {
    // What the screens show
    @Published var now = Snapshot()
    @Published var page = Page.home
    @Published var settingsTab = SettingsTab.protection
    @Published var openEntry: UUID?
    @Published var training = TrainingStep.ready
    @Published var setup: SetupStep?
    @Published var question: Question?
    @Published var askCode: CodeQuestion?
    @Published var note: String?

    /// Asking for a code in the app's own window, when Touch ID cannot be used.
    struct CodeQuestion: Identifiable { let id = UUID(); var why: String; var done: (Bool) -> Void }

    private var install: Installation!
    private var brain: Brain?                                      // only on `work`
    private let work = DispatchQueue(label: "app.keyboardfingerprint.brain", qos: .userInitiated)
    private var seal: FileSeal!
    let shield = Shield()

    private let capture = InputCapture(), frontmost = FrontmostAppMonitor(), session = SessionMonitor()
    private let keyboards = KeyboardDeviceTracker(), pointers = PointerDeviceTracker()
    private let assembler = KeystrokeAssembler(), keyWindows = KeystrokeWindower(), pointerWindows = PointerWindower()
    private var recentKeyboards: [String] = [], recentDevices: [PointerDevice: Int] = [:]
    private var allowedOnce: Set<String> = []
    private var captureFailed = false
    private var flags: [UUID: Brain.Flag] = [:]                     // waiting for "Was that you?"
    private var stopTraining = false
    private var timers: [Timer] = []
    // Tests put their own keyboard, app and finger here.
    var askFinger: (String, LAContext, @escaping (TouchID.Answer) -> Void) -> Void = { TouchID.ask($0, context: $1, done: $2) }
    var currentApp: (() -> FrontmostApp?)?
    var currentKeyboard: (() -> String)?
    private var pretend: Bool { shield.pretend }
    var vault: Vault { install.vault }

    var showWindow: () -> Void = {}
    var menuChanged: () -> Void = {}

    private var activityFile: URL { Paths.root.appendingPathComponent("activity.kfd") }

    // MARK: start

    func start() {
        connect()
        KeyCodeMap.refreshLayout()

        frontmost.onChange = { [weak self] _ in self?.keyWindows.reset(); self?.pointerWindows.reset() }
        session.onEvent = { [weak self] in self?.handle($0) }
        capture.onKey = { [weak self] in self?.handle($0) }
        capture.onPointer = { [weak self] in self?.handle($0) }
        capture.onTapStateChange = { [weak self] s in
            switch s {
            case .running, .reenabledAfterTimeout: self?.captureFailed = false
            case .permissionLost: self?.captureFailed = true; self?.log(.problem, "Permission was taken away", "The app cannot see the keyboard")
            case .failedToStart: self?.captureFailed = true
            }
            self?.refresh()
        }
        frontmost.start(); session.start()
        begin()

        func every(_ s: Double, _ f: @escaping () -> Void) { timers.append(Timer.scheduledTimer(withTimeInterval: s, repeats: true) { _ in f() }) }
        every(5) { [weak self] in self?.tick() }
        every(1) { [weak self] in self?.flushPointer() }
        refresh()
    }

    private func connect() {
        let custom = ProcessInfo.processInfo.environment["KF_HOME"].map { !$0.isEmpty } ?? false
        let local: VaultStore = custom ? FileVault(url: Paths.root.appendingPathComponent("vault")) : KeychainVault()
        install = Installation(local: local) { custom ? nil : Self.guardClient() }
        if install.problem == nil, !install.vaultWasRemoved { openData() }
    }
    private func begin() {
        guard install.problem == nil, !install.vaultWasRemoved else { return showWindow() }
        guard install.vault.setupDone else { setup = .install; return showWindow() }
        startCapture()
        if install.vault.lock != nil { raiseShield() }
        // After a confirmed quit the background parts are off: opening the app turns them on again.
        if Bundle.main.bundlePath.hasPrefix("/Applications/"), Self.agent.status == .notRegistered { installServices() }
    }

    private func openData() {
        seal = FileSeal(key: install.vault.key)
        if let d = try? Data(contentsOf: activityFile), let p = try? seal.open(d, name: "activity"), let a = try? JSONDecoder().decode([ActivityEntry].self, from: p) { now.activity = a }
        let settings = install.vault.settings, seal = self.seal!
        work.async { [weak self] in
            do {
                guard let url = Bundle.main.url(forResource: "models", withExtension: "kfm") ?? Self.devModels else { throw CocoaError(.fileNoSuchFile) }
                let brain = Brain(general: try GeneralModels(data: Data(contentsOf: url, options: .mappedIfSafe)),
                                  store: try OwnerStore(root: Paths.root.appendingPathComponent("data"), seal: seal), settings: settings)
                self?.brain = brain
            } catch { Log.error("engine", "cannot load the models: \(error)") }
            DispatchQueue.main.async { self?.refresh() }
        }
    }
    private static var devModels: URL? {
        #if DEBUG
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../models/models.kfm").standardizedFileURL
        #else
        nil
        #endif
    }

    private func startCapture() {
        guard !capture.isRunning, !pretend else { return }
        keyboards.onChange = { [weak self] in
            guard let self else { return }
            self.allowedOnce.formIntersection(self.keyboards.connected.keys)       // unplugged: it asks again next time
            self.setAllowedOnce()
            self.refresh()
        }
        keyboards.start(); pointers.start()
        captureFailed = !capture.start()
    }

    // MARK: background service

    static let agent = SMAppService.agent(plistName: AppInfo.watcherLabel + ".plist")
    static let daemon = SMAppService.daemon(plistName: AppInfo.guardLabel + ".plist")
    private static func guardClient() -> GuardClient? { daemon.status == .enabled ? GuardClient() : nil }

    /// Install the parts that start with the Mac. Returns what went wrong, in plain words.
    @discardableResult
    func installServices() -> String? {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return "Only the packaged app can start with the Mac." }
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else { return "Move the app to your Applications folder first, then open it from there." }
        do { if Self.agent.status != .enabled { try Self.agent.register() } } catch { Log.error("engine", "agent: \(error)"); return "macOS did not allow it to start with the Mac: \(error.localizedDescription)" }
        guard Signature.ownTeam() != nil else { return nil }
        do { if Self.daemon.status != .enabled { try Self.daemon.register() } } catch { Log.warn("engine", "guard: \(error)") }     // usually: waits for approval
        return nil
    }
    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    // MARK: input

    private var judged: (id: String, name: String)? {
        guard install.vault.setupDone, brainReady, install.vault.lock == nil, !shield.isUp, !install.vault.settings.isPaused(),
              let app = currentApp?() ?? frontmost.current, let id = app.bundleID, id != Bundle.main.bundleIdentifier, !app.isGame,
              !Self.systemApps.contains(id), install.vault.settings.ignoredApps[id] == nil else { return nil }
        return (id, app.name)
    }
    private var brainReady: Bool { seal != nil }
    /// macOS's own password and Touch ID windows.
    private static let systemApps: Set<String> = ["com.apple.loginwindow", "com.apple.SecurityAgent", "com.apple.ScreenSaver.Engine",
                                                  "com.apple.LocalAuthentication.UIAgent", "com.apple.coreautha"]

    func handle(_ e: RawKeyEvent) {
        guard let k = assembler.handle(e), let app = judged else { return }
        let id = currentKeyboard?() ?? keyboards.keyboard(atMs: Clock.nowMs())
        if id != "unknown", install.vault.settings.keyboards[id] == nil, !allowedOnce.contains(id) { return unknownKeyboard(id) }
        recentKeyboards.append(id)
        if recentKeyboards.count > 50 { recentKeyboards.removeFirst(recentKeyboards.count - 50) }
        now.rhythm = Array((now.rhythm + [k.releaseMs - k.pressMs].map { $0 / 1000 }).suffix(44))
        seeApp(app.id)
        guard var w = keyWindows.add(k) else { return }
        w.keyboard = Self.most(recentKeyboards.suffix(w.length).filter { $0 != "unknown" }) ?? "unknown"
        let t = Date().timeIntervalSince1970
        work.async { [weak self] in
            guard let brain = self?.brain else { return }
            let before = brain.settings.line, v = brain.observe(w, app: app.name, at: t), s = brain.settings
            DispatchQueue.main.async {
                guard let self else { return }
                if s.line != before || s.windowsSinceLineMoved % 50 == 0 { self.install.update { $0.settings.line = s.line; $0.settings.windowsSinceLineMoved = s.windowsSinceLineMoved } }
                self.handle(v)
            }
        }
    }
    private static func most(_ v: [String]) -> String? { Dictionary(grouping: v) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key }

    private func handle(_ e: PointerEvent) {
        guard judged != nil else { return }
        recentDevices[pointers.device(atMs: e.timestampMs), default: 0] += 1
        send(pointerWindows.add(e))
    }
    private func flushPointer() { if judged != nil { send(pointerWindows.flush(nowMs: Clock.nowMs())) } }
    private func send(_ ws: [PointerWindow]) {
        guard !ws.isEmpty else { return }
        let device = recentDevices.filter { $0.key != .unknown }.max { $0.value < $1.value }?.key ?? .unknown
        recentDevices = [:]
        let t = Date().timeIntervalSince1970
        now.path = Explanation.path(ws.last!.steps)
        work.async { [weak self] in for var w in ws { w.device = device; self?.brain?.observe(w, at: t) } }
    }
    private func seeApp(_ id: String) {
        guard now.recentApps.first != id else { return }
        now.recentApps = Array(([id] + now.recentApps.filter { $0 != id }).prefix(5))
    }

    private func handle(_ e: SessionEvent) {
        switch e {
        case .screenLocked, .systemWillSleep, .sessionResignedActive:
            if install.vault.settings.pausedUntilLock { resume() }
            work.async { [weak self] in self?.brain?.store.save() }
        case .screenUnlocked, .systemDidWake, .sessionBecameActive:
            keyWindows.reset(); pointerWindows.reset()
            work.async { [weak self] in self?.brain?.reset() }
        }
    }

    private func tick() {
        if install.problem != nil, Self.daemon.status == .enabled {              // the guard was slow to start
            connect()
            if install.problem == nil { begin() }
        }
        install.alive(keepRunning: install.vault.setupDone)
        if !install.usesGuard, install.vault.setupDone || setup != nil, let g = Self.guardClient() { install.adopt(guard: g) }
        if let until = install.vault.settings.pausedUntil, until <= Date() { resume() }
        if install.vault.setupDone, !capture.isRunning, Permissions.hasInputMonitoring() { startCapture() }
        checkFingers()
        refresh()
    }

    // MARK: locking

    private func handle(_ v: Brain.Verdict) {
        switch v {
        case .nothing: break
        case .unknownKeyboard(let id): unknownKeyboard(id)
        case .lookedDifferent(let f):
            guard install.vault.lock == nil else { return }
            log(.lookedDifferent, "Looked different for a moment", "\(f.explanation.headline), in \(f.app)", f)
        case .lock(let f):
            guard install.vault.lock == nil, !install.vault.settings.isPaused() else { return }
            install.update { $0.lock = Vault.Lock(since: Date(), why: .someoneElse) }
            raiseShield()                                                       // first cover the screen, then the rest
            let id = log(.locked, "Screen locked", "\(f.explanation.headline), in \(f.app)", f)
            flags[id] = f
        }
    }

    private func unknownKeyboard(_ id: String) {
        guard install.vault.lock == nil else { return }
        let name = keyboards.connected[id] ?? "new keyboard"
        guard install.vault.settings.mode == .protecting else {
            if question == nil { question = .newKeyboard(id: id, name: name); showWindow() }
            return
        }
        install.update { $0.lock = Vault.Lock(since: Date(), why: .unknownKeyboard, keyboard: id) }
        raiseShield()
        log(.locked, "Screen locked", "Someone typed on a keyboard the app does not know: \(name)")
    }

    private func raiseShield(test: Bool = false) {
        guard !shield.isUp else { return }
        keyWindows.reset(); pointerWindows.reset(); assembler.reset()
        let m = shield.model, lock = install.vault.lock
        m.isTest = test
        m.newKeyboard = lock?.why == .unknownKeyboard ? (lock?.keyboard.flatMap { keyboards.connected[$0] } ?? "new keyboard") : nil
        m.touchIDAllowed = !fingersChanged
        m.check = { [weak self] mode, code in self?.check(mode, code) ?? .notSetUp }
        m.close = { [weak self] in if self?.shield.model.isTest == true { self?.unlocked(with: nil) } }
        m.show(fingersChanged ? .newFinger : TouchID.isAvailable ? .touchID : .authCode)
        m.releasesAt = nil
        #if DEBUG
        if pretend { shield.show(); listenForFinger(); return refresh() }
        m.releasesAt = Date().addingTimeInterval(120)                           // test builds let go by themselves
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in if self?.shield.isUp == true { self?.unlocked(with: "the test build's time limit") } }
        #endif
        shield.show()
        listenForFinger()
        refresh()
    }

    /// Touch ID waits as long as the shield is up.
    private func listenForFinger() {
        guard shield.isUp, !fingersChanged else { return }
        let c = TouchID.context()
        shield.model.context = c
        askFinger("unlock this Mac", c) { [weak self] a in
            guard let self, self.shield.isUp, self.shield.model.context === c else { return }
            if self.checkFingers() { self.shield.model.show(.newFinger); return }
            switch a {
            case .yes: self.unlocked(with: "Touch ID")
            case .lockedOut, .unavailable:
                self.shield.model.context = nil
                if self.shield.model.mode == .touchID { self.shield.model.show(.authCode); self.shield.model.message = "Touch ID does not work right now." }
            case .cancelled, .no: DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.listenForFinger() }
            }
        }
    }

    private func check(_ mode: ShieldModel.Mode, _ code: String) -> CodeCheck {
        let r = checkCode(code, recovery: mode == .recovery)
        if r == .accepted { unlocked(with: mode == .recovery ? "the recovery code" : "the auth app") }
        return r
    }
    private func checkCode(_ code: String, recovery: Bool) -> CodeCheck {
        var r = CodeCheck.notSetUp
        let saved = install.update { v in
            r = recovery ? v.limiter.check(recovery: code, stored: v.recovery) : v.limiter.check(totp: code, secret: v.totpSecret)
            if recovery, r == .accepted { v.recovery = nil }                     // works once
        }
        if !saved { return .wait(seconds: 5) }                                  // never let tries go uncounted
        if case .wait = r { log(.problem, "Too many wrong codes", "Someone tried to unlock with codes") }
        return r
    }

    private func unlocked(with how: String?) {
        let test = shield.model.isTest, lock = install.vault.lock
        guard test || install.update({ $0.lock = nil }) else { return }
        shield.hide()
        work.async { [weak self] in self?.brain?.reset() }
        if test { if setup == .test { finishSetup() }; return }
        if let lock, let how {
            let s = Int(Date().timeIntervalSince(lock.since))
            log(.unlocked, "Unlocked with \(how)", s < 120 ? "After \(s) seconds" : "After \(s / 60) minutes")
            if lock.why == .unknownKeyboard, let id = lock.keyboard {
                allowedOnce.insert(id); setAllowedOnce()                        // until the owner decides
                question = .newKeyboard(id: id, name: keyboards.connected[id] ?? "new keyboard")
            } else if let e = now.activity.first(where: { $0.kind == .locked && $0.answer == nil }), e.explanation != nil { question = .wasThatYou(e.id) }
        }
        if install.vault.recovery == nil, install.vault.setupDone, how == "the recovery code" { note = "Your recovery code works only once. Make a new one in Settings." }
        showWindow(); refresh()
    }

    // MARK: fingerprints

    private var fingersChanged = false
    /// true if a fingerprint was added or removed since the owner last confirmed them.
    @discardableResult private func checkFingers() -> Bool {
        guard install.vault.setupDone, let known = install.vault.fingers, let current = TouchID.fingers() else { return fingersChanged }
        let changed = known != current
        if changed, !fingersChanged {
            fingersChanged = true
            log(.fingers, "Fingerprints changed", "Touch ID is off in this app until you have checked them")
            if !shield.isUp { question = .newFinger; showWindow() }
        }
        fingersChanged = changed
        return changed
    }
    func confirmFingers() {
        code("Confirm that all fingers are yours") { [weak self] ok in
            guard let self, ok else { return }
            self.install.update { $0.fingers = TouchID.fingers(); $0.fingersChecked = Date() }
            self.fingersChanged = false; self.question = nil
            self.log(.fingers, "Fingerprints checked", "Confirmed with a code"); self.refresh()
        }
    }

    // MARK: asking the owner

    /// Touch ID, or a code when Touch ID cannot be used. Needed for everything that makes the Mac less safe.
    func confirm(_ why: String, then: @escaping () -> Void) {
        guard !checkFingers() else { return code(why) { if $0 { then() } } }
        askFinger(why, TouchID.context()) { [weak self] a in
            switch a {
            case .yes: then()
            case .lockedOut, .unavailable: self?.code(why) { if $0 { then() } }
            case .cancelled, .no: break
            }
        }
    }
    private func code(_ why: String, done: @escaping (Bool) -> Void) { askCode = CodeQuestion(why: why, done: done) }
    /// The answer to `askCode`. Returns a message if it was wrong.
    func answerCode(_ text: String) -> String? {
        guard let q = askCode else { return nil }
        let clean = text.filter { $0.isLetter || $0.isNumber }
        switch checkCode(clean, recovery: clean.count != 6) {
        case .accepted: askCode = nil; q.done(true); return nil
        case .wrong(let left): return "That is not right. \(left) \(left == 1 ? "try" : "tries") left."
        case .wait(let s): return "Too many tries. Wait \(s) seconds."
        case .reused: return "This code was already used. Wait for the next one."
        case .notSetUp: return "This way to unlock is not set up."
        }
    }

    // MARK: answers

    /// Right after unlocking the owner has just proven who they are. Later, "it was me" makes the lock slower and needs a finger.
    func answer(_ id: UUID, _ a: ActivityEntry.Answer) {
        if a == .owner, question == nil { confirm("say that this was you") { [weak self] in self?.save(id, a) } } else { save(id, a) }
    }
    private func save(_ id: UUID, _ a: ActivityEntry.Answer) {
        guard let i = now.activity.firstIndex(where: { $0.id == id }), now.activity[i].answer != a else { return }
        let e = now.activity[i], f = flags[id] ?? e.flag
        now.activity[i].answer = a; saveActivity()
        question = a == .someoneElse && e.kind == .locked ? .someoneElse : nil
        guard let f else { return }
        work.async { [weak self] in
            guard let brain = self?.brain else { return }
            a == .owner ? brain.wasOwner(f) : brain.wasNotOwner(f)
            let line = brain.settings.line
            DispatchQueue.main.async { self?.install.update { $0.settings.line = line }; self?.refresh() }
        }
    }

    func addKeyboard(_ id: String, _ name: String) {
        confirm("add the \(name)") { [weak self] in
            self?.change { $0.keyboards[id] = name }
            self?.allowedOnce.remove(id); self?.setAllowedOnce()
            self?.question = nil
            self?.log(.keyboard, "\(name) added", "It learns your typing on it")
        }
    }
    func allowOnce(_ id: String) {
        allowedOnce.insert(id); setAllowedOnce(); question = nil
        log(.keyboard, "\(keyboards.connected[id] ?? "A keyboard") used once", "Nothing typed on it is recorded or checked")
    }
    private func setAllowedOnce() { let a = allowedOnce; work.async { [weak self] in self?.brain?.allowedOnce = a } }

    // MARK: settings

    private func change(_ f: @escaping (inout Settings) -> Void) {
        guard install.update({ f(&$0.settings) }) else { note = "The setting could not be saved."; return }
        work.async { [weak self] in if let b = self?.brain { f(&b.settings) } }
        refresh()
    }
    func setSensitivity(_ s: Sensitivity) {
        let set = { [weak self] in
            guard let self else { return }
            self.change { $0.sensitivity = s; $0.line = s.line }
            self.log(.settings, "Locks \(s == .early ? "early" : s == .late ? "late" : "balanced") now", "Changed in Settings")
        }
        s.line > install.vault.settings.sensitivity.line ? confirm("lock later", then: set) : set()
    }
    func setMovementCounts(_ on: Bool) {
        let set = { [weak self] in self?.change { $0.movementCounts = on } ?? () }
        on ? set() : confirm("lock without the help of movement", then: set)
    }
    func ignore(app url: URL) {
        guard let b = Bundle(url: url), let id = b.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        confirm("ignore \(name)") { [weak self] in
            self?.change { $0.ignoredApps[id] = name }
            self?.log(.settings, "\(name) added to the ignored apps", "Confirmed by you")
        }
    }
    func stopIgnoring(_ id: String) { change { $0.ignoredApps[id] = nil } }

    func pause(_ minutes: Int?) {
        confirm("pause protection") { [weak self] in
            self?.change { $0.pausedUntil = minutes.map { Date().addingTimeInterval(Double($0) * 60) }; $0.pausedUntilLock = minutes == nil }
            self?.log(.paused, minutes.map { $0 == 60 ? "Paused for 1 hour" : "Paused for \($0) minutes" } ?? "Paused until the Mac is locked", "Confirmed by you")
        }
    }
    func pauseLonger() {
        guard let until = install.vault.settings.pausedUntil else { return }
        confirm("pause 15 minutes longer") { [weak self] in self?.change { $0.pausedUntil = until.addingTimeInterval(900) } }
    }
    func resume() {
        change { $0.pausedUntil = nil; $0.pausedUntilLock = false }
        keyWindows.reset(); pointerWindows.reset()
        work.async { [weak self] in self?.brain?.reset() }
        log(.protecting, install.vault.settings.mode == .protecting ? "Protected again" : "Learning again", "The pause is over")
    }

    func delete(day: String) {
        confirm("delete one day") { [weak self] in
            self?.work.async { try? self?.brain?.store.deleteDay(day); DispatchQueue.main.async { self?.refresh() } }
            self?.log(.settings, "One day deleted", "Recordings of \(day)")
        }
    }
    func deleteEverything() {
        confirm("delete everything the app learned") { [weak self] in
            guard let self else { return }
            self.change { $0.mode = .learning; $0.line = $0.sensitivity.line; $0.windowsSinceLineMoved = 0 }
            self.now.activity = []; self.flags = [:]
            self.log(.settings, "Everything deleted", "Learning starts again")
            self.work.async { try? self.brain?.store.deleteEverything(); self.brain?.loadModels(); self.brain?.reset(); DispatchQueue.main.async { self.refresh() } }
        }
    }

    // MARK: ways to unlock

    @Published var newSecret: Data?
    @Published var newRecovery: String?
    func makeSecret() { newSecret = TOTP.generateSecret() }
    /// Save the new auth app once it shows the right code.
    func finishAuthApp(_ code: String) -> Bool {
        guard let s = newSecret, TOTP.matchingStep(code: code, secret: s, at: Date()) != nil else { return false }
        return install.update { $0.totpSecret = s; $0.totpAdded = Date(); $0.limiter = CodeLimiter() }
    }
    func replaceAuthApp() {
        confirm("replace the auth app") { [weak self] in self?.code("Type a code from the old auth app, or your recovery code") { if $0 { self?.makeSecret() } } }
    }
    func makeRecovery() {
        let (text, stored) = RecoveryCode.make()
        if install.update({ $0.recovery = stored }) { newRecovery = text; refresh() } else { note = "The code could not be saved." }
    }
    func replaceRecovery() { confirm("make a new recovery code") { [weak self] in self?.makeRecovery() } }

    // MARK: setup

    func askInputMonitoring() { Permissions.requestInputMonitoring(); open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") }
    func askAccessibility() { ShieldKeyFilter.requestAccessibility(); open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") }
    func open(_ url: String) { URL(string: url).map { _ = NSWorkspace.shared.open($0) } }

    func confirmSetupFingers() {
        TouchID.ask("confirm that these fingers are yours") { [weak self] a in
            guard case .yes = a else { return }
            self?.install.update { $0.fingers = TouchID.fingers(); $0.fingersChecked = Date() }
            self?.setup = .authApp
        }
    }
    func testShield() { raiseShield(test: true) }
    func finishSetup() {
        guard install.update({ $0.setupDone = true }) else { note = "The setup could not be saved."; return }
        setup = nil; newSecret = nil; newRecovery = nil; page = .home
        log(.protecting, "Learning started", "Nothing locks yet")
        startCapture()
        // Input Monitoring often only works after a restart of the app.
        if captureFailed, Permissions.hasInputMonitoring() { restart() }
        refresh()
    }
    func startOver() { try? install.startOver(); try? FileManager.default.removeItem(at: activityFile); try? FileManager.default.removeItem(at: Paths.root.appendingPathComponent("data")); openData(); setup = .install; refresh() }
    func restart() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$1\"", "sh", Bundle.main.bundlePath]
        try? p.run(); exit(0)
    }

    func quit() {
        guard install.vault.setupDone else { exit(0) }
        confirm("quit and stop the protection") { [weak self] in
            guard let self else { return }
            self.log(.paused, "The app was quit", "Not protected until it is opened again")
            self.work.sync { self.brain?.store.save() }                         // first: turning the agent off may stop this process
            self.install.alive(keepRunning: false)
            try? Self.agent.unregister()
            exit(0)
        }
    }

    // MARK: training

    func review() {
        work.async { [weak self] in
            guard let brain = self?.brain else { return }
            let since = brain.store.keyboards.compactMap { brain.typingInfo($0)?.trainedAt.timeIntervalSince1970 }.max() ?? 0
            let odd = brain.store.keyboards.flatMap { brain.store.sessions($0, since: since) }.filter(\.looksDifferent).sorted { $0.start < $1.start }
            DispatchQueue.main.async { self?.training = .review(odd) }
        }
    }
    func train(leavingOut: Set<Double>) {
        confirm("train with your new typing") { [weak self] in
            guard let self else { return }
            self.stopTraining = false; self.training = .running(phase: .typing, done: 0)
            self.work.async {
                guard let brain = self.brain else { return }
                let input = brain.trainingInput(leftOut: leavingOut), general = brain.general
                DispatchQueue.global(qos: .utility).async {                     // the old models keep watching meanwhile
                    let r = input.isEmpty ? nil : Brain.train(general, input) { phase, done in
                        DispatchQueue.main.async { if case .running = self.training { self.training = .running(phase: phase, done: done) } }
                        return !self.stopTraining
                    }
                    self.work.async {
                        if let r { do { try brain.use(r) } catch { Log.error("engine", "could not save the models: \(error)") } }
                        let mode = brain.settings.mode
                        DispatchQueue.main.async {
                            guard let r, !r.comparisons.isEmpty else {
                                self.training = .ready
                                if !self.stopTraining { self.note = "There is not enough typing for a training yet." }
                                return
                            }
                            self.change { $0.mode = mode }
                            self.training = .result(r.comparisons); self.page = .training
                            let better = r.comparisons.contains { $0.better && $0.isTyping }
                            self.log(.trained, better ? "New model in use" : "The old model stays", "Trained on \(hoursText(input.typingHours)) of typing")
                        }
                    }
                }
            }
        }
    }
    func cancelTraining() { stopTraining = true; training = .ready }
    func goBack(_ c: [Brain.Comparison]) {
        confirm("go back to the old models") { [weak self] in
            self?.work.async {
                try? self?.brain?.goBack(c.filter(\.better).map(\.device))
                let mode = self?.brain?.settings.mode ?? .learning
                DispatchQueue.main.async { self?.change { $0.mode = mode }; self?.training = .ready; self?.log(.trained, "Back to the old models", "Confirmed by you") }
            }
        }
    }

    // MARK: activity and what the screens show

    @discardableResult
    private func log(_ kind: ActivityEntry.Kind, _ title: String, _ detail: String, _ f: Brain.Flag? = nil) -> UUID {
        var e = ActivityEntry(kind: kind, title: title, detail: detail)
        if let f { e.from = f.from; e.to = f.to; e.app = f.app; e.keyboard = f.keyboard; e.explanation = f.explanation }
        now.activity = Array(([e] + now.activity).prefix(500))
        saveActivity(); refresh()
        return e.id
    }
    private func saveActivity() {
        guard seal != nil else { return }
        do {
            try Paths.ensureRoot()
            try seal.seal(JSONEncoder().encode(now.activity), name: "activity").write(to: activityFile, options: .atomic)
        } catch { Log.error("engine", "activity not saved: \(error)") }
    }

    func refresh() {
        let v = install.vault, s = v.settings
        now.settings = s
        now.inputMonitoring = Permissions.hasInputMonitoring(); now.accessibility = ShieldKeyFilter.hasAccessibility
        now.fingersChanged = fingersChanged; now.fingersChecked = v.fingersChecked; now.touchIDAvailable = TouchID.isAvailable
        now.totpAdded = v.totpAdded; now.recoveryMade = v.recovery?.made
        now.usesGuard = install.usesGuard; now.guardNeedsApproval = Self.daemon.status == .requiresApproval
        if install.vaultWasRemoved { now.state = .problem(.vaultRemoved) }
        else if install.problem != nil { now.state = .problem(.vaultUnreadable) }
        else if s.isPaused() { now.state = .paused(until: s.pausedUntil) }
        else if !now.inputMonitoring { now.state = .problem(.inputMonitoring) }
        else if v.setupDone, captureFailed { now.state = .problem(.capture) }
        else if !now.accessibility { now.state = .problem(.accessibility) }
        else { now.state = s.mode == .protecting ? .protected : .learning }
        now.connected = keyboards.connected.filter { s.keyboards[$0.key] == nil && $0.key != "unknown" }.map { Snapshot.Device(id: $0.key, name: $0.value, kind: .keyboard) }.sorted { $0.name < $1.name }
        if now.fingerCount == nil { DispatchQueue.global().async { let n = TouchID.fingerCount(); DispatchQueue.main.async { self.now.fingerCount = n } } }
        menuChanged()
        work.async { [weak self] in
            guard let brain = self?.brain else { return }
            let st = brain.store
            var d: [Snapshot.Device] = s.keyboards.sorted { a, b in a.key == "built-in" || (b.key != "built-in" && a.value < b.value) }.map {
                Snapshot.Device(id: $0.key, name: $0.value, kind: .keyboard, hours: st.seconds($0.key) / 3600, trainedHours: brain.typingInfo($0.key)?.hours)
            }
            for (id, name, kind) in [("trackpad", "Trackpad", Snapshot.DeviceKind.trackpad), ("mouse", "Mouse", .mouse)] where id == "trackpad" || st.windows(id) > 0 {
                d.append(Snapshot.Device(id: id, name: name, kind: kind, hours: st.seconds(id) / 3600, trainedHours: brain.pointerInfo(id)?.hours))
            }
            let cal = Calendar.current, today = Date()
            let week = (0..<7).reversed().map { back -> Snapshot.Day in
                let day = cal.date(byAdding: .day, value: -back, to: today)!, key = OwnerStore.dayName(day.timeIntervalSince1970)
                let sec = st.keyboards.reduce(0.0) { $0 + (st.totals[$1]?[key]?.seconds ?? 0) }
                return .init(id: key, label: day.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "en_GB"))), hours: sec / 3600)
            }
            let recorded = Array(Set(st.totals.values.flatMap(\.keys))).sorted().reversed(), days = st.days().count
            let last = s.keyboards.keys.compactMap { brain.typingInfo($0)?.trainedAt }.max()
            DispatchQueue.main.async {
                guard let self else { return }
                let keys = d.filter { $0.kind == .keyboard }, moves = d.filter { $0.kind != .keyboard }
                self.now.devices = d; self.now.week = week; self.now.days = days; self.now.recordedDays = Array(recorded); self.now.lastTraining = last
                self.now.typingHours = keys.map(\.hours).max() ?? 0; self.now.movementHours = moves.map(\.hours).max() ?? 0
                self.now.newTypingHours = keys.reduce(0) { $0 + max(0, $1.hours - ($1.trainedHours ?? 0)) }
                self.now.newMovementHours = moves.reduce(0) { $0 + max(0, $1.hours - ($1.trainedHours ?? 0)) }
                self.menuChanged()
            }
        }
    }
}

private extension ActivityEntry {
    /// Enough to mark the typing even after a restart.
    var flag: Brain.Flag? {
        guard let from, let to, let app, let keyboard, let explanation else { return nil }
        return Brain.Flag(from: from, to: to, app: app, keyboard: keyboard, explanation: explanation)
    }
}
