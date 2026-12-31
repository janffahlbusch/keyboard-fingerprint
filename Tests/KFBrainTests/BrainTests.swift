import Foundation
import KFCore
import Testing
@testable import KFBrain

/// Tests must not need a vault: this only flips the bytes, so a file on disk is not readable by accident.
struct FakeSeal: Sealing {
    func seal(_ d: Data, name: String) throws -> Data { Data(name.utf8.count.words + d.map { $0 ^ 0x5a }) }
    func open(_ d: Data, name: String) throws -> Data { Data(d.dropFirst(8).map { $0 ^ 0x5a }) }
}
private extension Int { var words: [UInt8] { withUnsafeBytes(of: self) { Array($0) } } }

/// A made-up typist: every person has their own hold time, speed and rhythm per key pair. No real data.
struct Typist {
    var hold: Double, gap: Double, seed: UInt64
    func windows(_ n: Int, session: UInt64) -> [KeystrokeWindow] {
        var rng = SeededRandom(seed &* 31 &+ session)
        let letters = [6, 10, 15, 16, 19, 20, 21, 5, 9].map { $0 + 61 } + [33, 33]
        var keys: [(k: Int, h: Double, g: Double)] = []
        for _ in 0..<(n * 10 + 50) {
            let k = letters.randomElement(using: &rng)!, b = keys.last?.k ?? 0
            let own = Double((k * 7919 + b * 104729 + Int(seed) * 1299709) % 1000) / 1000 - 0.5
            keys.append((k, hold * exp(0.35 * own + 0.12 * Double.random(in: -1...1, using: &rng)), gap * exp(0.7 * own + 0.25 * Double.random(in: -1...1, using: &rng))))
        }
        return (0..<n).map { w in
            let s = Array(keys[(w * 10)..<(w * 10 + 50)])
            var t = [Float](repeating: 0, count: 200)
            for i in 0..<50 {
                t[i * 4] = Float(s[i].h)
                if i < 49 { t[i * 4 + 1] = Float(s[i + 1].g); t[i * 4 + 2] = Float(s[i + 1].g - s[i].h); t[i * 4 + 3] = Float(s[i + 1].g - s[i].h + s[i + 1].h) }
            }
            return KeystrokeWindow(times: t, keys: s.map(\.k), length: 50, createdAtMs: 0, keyboard: "built-in")
        }
    }
}

func moves(_ n: Int, bend: Float, speed: Float, seed: UInt64) -> [PointerWindow] {
    var rng = SeededRandom(seed)
    return (0..<n).map { _ in
        var a = Float.random(in: -3...3, using: &rng), s = [Float]()
        for i in 0..<150 { a += bend * Float.random(in: -0.2...1, using: &rng); let v = speed * (1 + sinf(Float(i) / 9)); s += [v * cosf(a), v * sinf(a), 0, i == 90 ? 1 : 0, i == 0 ? 1 : 0] }
        return PointerWindow(steps: s, createdAtMs: 0, device: .trackpad)
    }
}

func freshBrain() throws -> (Brain, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kf-test-\(UUID().uuidString)")
    return (Brain(general: general, store: try OwnerStore(root: dir, seal: FakeSeal()), settings: Settings()), dir)
}

@Suite struct EvidenceTests {
    @Test func movementNeverLocksAlone() {
        var e = Evidence()
        for _ in 0..<100 { e.add(movement: -3) }
        #expect(e.movement == 4 && !e.shouldLock(line: 4))
        e.add(typing: -3.2, at: 0)
        #expect(e.shouldLock(line: 5))                 // 3.2 typing + 4 movement: two signals
    }
    @Test func doubtFadesAndOwnerTypingRemovesIt() {
        var e = Evidence(); e.fade(to: 0); e.add(typing: -4, at: 0); e.fade(to: 120)
        #expect(abs(e.typing - 3) < 1e-9)
        e.add(typing: 5, at: 121)
        #expect(e.typing == 0 && e.surelyOwner)
    }
    @Test func lineLearnsWithinItsLimits() {
        var s = Settings()
        for _ in 0..<20 { s.wrongAlarm() }
        #expect(s.line == 8)
        for _ in 0..<100_000 { s.countWindow() }
        #expect(s.line == s.sensitivity.line)
    }
}

@Suite(.serialized) struct WholeBrain {
    @Test func learnsLocksAndExplains() throws {
        let (brain, dir) = try freshBrain(); defer { try? FileManager.default.removeItem(at: dir) }
        let me = Typist(hold: 0.10, gap: 0.16, seed: 3)
        var t = Date().timeIntervalSince1970 - 3 * 86400
        for (i, w) in me.windows(600, session: 1).enumerated() { t += i % 200 == 199 ? 86000 / 1.2 : 3; if case .nothing = brain.observe(w, app: "Notes", at: t) {} else { Issue.record("must not judge while learning") } }
        for w in moves(200, bend: 0.05, speed: 6, seed: 1) { brain.observe(w, at: t) }
        #expect(brain.store.windows("built-in") == 600 && brain.store.days().count >= 3)

        let start = Date()
        let r = try #require(Brain.train(general, brain.trainingInput(leftOut: [])) { _, _ in true })
        print(String(format: "training took %.1f s", Date().timeIntervalSince(start)), r.comparisons.map { "\($0.device): spots \($0.new.caught), wrong alarms \($0.new.wrongAlarms ?? -1)" })
        try brain.use(r)
        #expect(brain.settings.mode == .protecting)

        var locks = 0
        for w in me.windows(300, session: 9) { t += 3; if case .lock = brain.observe(w, app: "Notes", at: t) { locks += 1 } }
        #expect(locks == 0)

        var caught = 0, keys: [Int] = []
        for p in 0..<10 {
            brain.reset()
            let stranger = Typist(hold: 0.07 + 0.012 * Double(p), gap: 0.12 + 0.02 * Double(p), seed: UInt64(50 + p))
            for (i, w) in stranger.windows(40, session: 2).enumerated() {
                t += 3
                if case .lock(let f) = brain.observe(w, app: "Mail", at: t) {
                    caught += 1; keys.append(i * 10 + 50)
                    #expect(f.explanation.typed.count == 32 && !f.explanation.doubt.isEmpty && f.app == "Mail")
                    break
                }
            }
        }
        print("made-up strangers caught: \(caught) of 10, after \(keys) keys")
        #expect(caught >= 8)

        // The same models after a restart.
        brain.store.save()
        let again = Brain(general: general, store: try OwnerStore(root: dir, seal: FakeSeal()), settings: brain.settings)
        let probe = TypingBatch(me.windows(3, session: 5))
        #expect(again.typingInfo("built-in") == brain.typingInfo("built-in"))
        #expect(again.store.windows("built-in") == brain.store.windows("built-in"))
        let m = try PersonalTyping(data: try #require(again.store.loadModel("built-in")))
        #expect(m.evidence(general, probe).allSatisfy { $0 > 0 })
    }

    @Test func unknownKeyboardAndDeletedDay() throws {
        let (brain, dir) = try freshBrain(); defer { try? FileManager.default.removeItem(at: dir) }
        var w = Typist(hold: 0.1, gap: 0.15, seed: 1).windows(1, session: 1)[0]
        let now = Date().timeIntervalSince1970
        _ = brain.observe(w, app: "Notes", at: now); brain.store.save()
        w.keyboard = "ext-05ac-0001"
        brain.settings.mode = .protecting
        guard case .unknownKeyboard("ext-05ac-0001") = brain.observe(w, app: "Notes", at: now) else { Issue.record("should ask about the keyboard"); return }
        brain.allowedOnce = ["ext-05ac-0001"]
        guard case .nothing = brain.observe(w, app: "Notes", at: now) else { Issue.record("allowed once"); return }
        #expect(brain.store.windows("ext-05ac-0001") == 0)
        try brain.store.deleteDay(OwnerStore.dayName(now))
        #expect(brain.store.windows("built-in") == 0)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("built-in/\(OwnerStore.dayName(now)).kfd").path))
    }
}
