import Foundation
@testable import KFBrain
import KFCore
import KFSecurity
import Testing
@testable import KeyboardFingerprint

/// The whole app with a made-up typist, a pretend finger and a pretend lock screen. Nothing on the real Mac is
/// recorded or locked.
@MainActor @Suite(.serialized) struct WholeAppTests {
    /// Types like one person: their own hold and wait for every pair of keys.
    final class Hands {
        let hold: Double, gap: Double, seed: Int
        var rng: SeededRandom, t = 0.0, before = 0
        init(hold: Double, gap: Double, seed: Int) { self.hold = hold; self.gap = gap; self.seed = seed; rng = SeededRandom(UInt64(seed)) }
        func type(_ n: Int, into e: Engine) {
            let keys: [UInt16] = [0, 1, 2, 3, 14, 15, 17, 32, 34, 45, 49, 49]
            for _ in 0..<n {
                let k = keys.randomElement(using: &rng)!
                let own: Double = Double((Int(k) * 7919 + before * 104729 + seed * 1299709) % 1000) / 1000 - 0.5
                let wait: Double = exp(0.7 * own + 0.25 * Double.random(in: -1...1, using: &rng))
                let held: Double = exp(0.35 * own + 0.12 * Double.random(in: -1...1, using: &rng))
                t += 1000 * gap * wait
                let h: Double = min(480 * gap, 1000 * hold * held)
                e.handle(RawKeyEvent(macKeyCode: k, phase: .down, timestampMs: t)); e.handle(RawKeyEvent(macKeyCode: k, phase: .up, timestampMs: t + h))
                before = Int(k)
            }
        }
    }
    func until(_ seconds: Double = 40, _ ok: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if ok() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return ok()
    }

    @Test func fromSetupToLockAndBack() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("kf-app-\(UUID().uuidString)")
        setenv("KF_HOME", home.path, 1); defer { try? FileManager.default.removeItem(at: home) }
        var finger = TouchID.Answer.yes, keyboard = "built-in"
        func make() -> Engine {
            let e = Engine()
            e.shield.pretend = true
            e.askFinger = { _, _, done in let a = finger; DispatchQueue.main.async { done(a) } }
            e.currentApp = { FrontmostApp(bundleID: "com.example.notes", name: "Notes", pid: 1) }
            e.currentKeyboard = { keyboard }
            e.start()
            return e
        }
        var e = make()

        // Setup
        #expect(e.setup == .install)
        e.makeSecret()
        let secret = try #require(e.newSecret)
        #expect(!e.finishAuthApp("000000") || TOTP.code(secret: secret, at: Date()) == "000000")
        #expect(e.finishAuthApp(TOTP.code(secret: secret, at: Date())))
        e.makeRecovery()
        let paper = try #require(e.newRecovery)
        e.finishSetup()
        #expect(e.vault.setupDone && e.setup == nil && e.vault.settings.mode == .learning)

        // Learning, then the first training
        let me = Hands(hold: 0.10, gap: 0.19, seed: 3)
        for _ in 0..<12 { me.type(500, into: e); try await Task.sleep(for: .milliseconds(5)) }
        e.review()
        #expect(await until { if case .review = e.training { true } else { false } })
        #expect(!e.shield.isUp)
        e.train(leavingOut: [])
        #expect(await until(60) { if case .result = e.training { true } else { false } })
        #expect(e.vault.settings.mode == .protecting)

        // The owner goes on typing
        for _ in 0..<4 { me.type(500, into: e); try await Task.sleep(for: .milliseconds(100)) }
        #expect(!e.shield.isUp)

        // Someone else
        finger = .cancelled
        let other = Hands(hold: 0.13, gap: 0.33, seed: 77); other.t = me.t
        for _ in 0..<60 where !e.shield.isUp { other.type(10, into: e); try await Task.sleep(for: .milliseconds(20)) }
        #expect(await until(5) { e.shield.isUp })
        #expect(e.vault.lock?.why == .someoneElse)
        #expect(e.now.activity.first { $0.kind == .locked }?.explanation != nil)

        // Killing the app does not help: it is locked again after the start
        e = make()
        #expect(e.shield.isUp)

        // Wrong code, right code
        #expect(e.shield.model.check(.authCode, "12345x") != .accepted && e.shield.isUp)
        let code = TOTP.code(secret: secret, at: Date().addingTimeInterval(30))
        #expect(e.shield.model.check(.authCode, code) == .accepted)
        #expect(!e.shield.isUp && e.vault.lock == nil)
        guard case .wasThatYou(let id)? = e.question else { Issue.record("should ask who it was"); return }
        e.answer(id, .someoneElse)
        #expect(e.question == .someoneElse && e.now.activity.first { $0.id == id }?.answer == .someoneElse)
        e.question = nil

        // A pause needs the finger
        e.pause(15); try await Task.sleep(for: .milliseconds(100))
        #expect(!e.vault.settings.isPaused())
        finger = .yes
        e.pause(15)
        #expect(await until(3) { e.vault.settings.isPaused() })
        e.resume()

        // An unknown keyboard locks at once, the recovery code opens and then is used up
        finger = .cancelled; keyboard = "usb-1"
        other.type(3, into: e)
        #expect(e.shield.isUp && e.vault.lock?.why == .unknownKeyboard)
        #expect(e.shield.model.check(.recovery, paper) == .accepted)
        #expect(e.vault.recovery == nil && !e.shield.isUp)
        #expect(e.question == .newKeyboard(id: "usb-1", name: "new keyboard"))

        // Nothing readable on disk
        let files = try #require(FileManager.default.enumerator(at: home, includingPropertiesForKeys: nil)?.allObjects as? [URL])
        for f in files where !f.hasDirectoryPath && f.lastPathComponent != "vault" {
            let d = (try? Data(contentsOf: f)) ?? Data()
            #expect(d.range(of: Data("Notes".utf8)) == nil, "\(f.lastPathComponent)")
        }
    }
}
