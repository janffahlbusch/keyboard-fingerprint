import Foundation
import KFCore
import Testing
@testable import KFSecurity

final class MemoryVault: VaultStore {
    var data: Data?, broken = false
    struct Broken: Error {}
    init(_ d: Data? = nil) { data = d }
    func load() throws -> Data? { if broken { throw Broken() }; return data }
    func save(_ d: Data) throws { if broken { throw Broken() }; data = d }
    func delete() throws { data = nil }
}
func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("kf-sec-\(UUID().uuidString)") }

@Suite struct Codes {
    @Test func totpMatchesTheStandard() {            // RFC 6238 test values
        let s = Data("12345678901234567890".utf8)
        #expect(TOTP.code(secret: s, at: Date(timeIntervalSince1970: 59)) == "287082")
        #expect(TOTP.code(secret: s, at: Date(timeIntervalSince1970: 1_111_111_109)) == "081804")
    }
    @Test func codeWorksOnceAndGuessingIsSlow() {
        let s = TOTP.generateSecret(), t = Date(timeIntervalSince1970: 1_700_000_000)
        var l = CodeLimiter()
        let good = TOTP.code(secret: s, at: t)
        #expect(l.check(totp: good, secret: s, now: t) == .accepted)
        #expect(l.check(totp: good, secret: s, now: t) == .reused)
        let bad = good == "000000" ? "000001" : "000000"
        var later = t.addingTimeInterval(300)
        for left in [4, 3, 2, 1] { #expect(l.check(totp: bad, secret: s, now: later) == .wrong(left: left)) }
        #expect(l.check(totp: bad, secret: s, now: later) == .wait(seconds: 60))
        #expect(l.check(totp: TOTP.code(secret: s, at: later), secret: s, now: later) == .wait(seconds: 60))
        later = later.addingTimeInterval(61)
        for _ in 0..<4 { _ = l.check(totp: bad, secret: s, now: later) }
        #expect(l.check(totp: bad, secret: s, now: later) == .wait(seconds: 120))
    }
    @Test func recoveryCode() {
        let (text, stored) = RecoveryCode.make()
        #expect(text.count == 19 && stored.matches(text) && stored.matches(text.lowercased().replacingOccurrences(of: "-", with: " ")))
        #expect(!stored.matches(RecoveryCode.make().text) && !stored.matches(""))
    }
    @Test func countsFingers() {
        #expect(TouchID.parseCount("Operation performed successfully.\nUser 501:\t2 biometric template(s)\n", uid: 501) == 2)
        #expect(TouchID.parseCount("nothing", uid: 501) == nil)
    }
}

@Suite struct Sealed {
    @Test func onlyTheRightKeyAndNameOpen() throws {
        let v = Vault(), a = FileSeal(key: v.key), secret = Data("hello".utf8), box = try a.seal(secret, name: "x")
        #expect(try a.open(box, name: "x") == secret && box.range(of: secret) == nil)
        #expect(throws: (any Error).self) { try a.open(box, name: "y") }
        #expect(throws: (any Error).self) { try FileSeal(key: Vault().key).open(box, name: "x") }
        var broken = box; broken[broken.count - 1] ^= 1
        #expect(throws: (any Error).self) { try a.open(broken, name: "x") }
    }
}

@Suite struct Installing {
    @Test func movesToTheGuardOnce() {
        let dir = folder(), local = MemoryVault(), g = MemoryVault(); defer { try? FileManager.default.removeItem(at: dir) }
        let first = Installation(root: dir, local: local) { nil }
        first.update { $0.setupDone = true; $0.settings.line = 6 }
        #expect(local.data != nil && !first.usesGuard)
        let second = Installation(root: dir, local: local) { g }
        #expect(second.usesGuard && second.vault == first.vault && local.data == nil && g.data != nil)
    }
    @Test func removedVaultIsNotANewInstall() throws {
        let dir = folder(), local = MemoryVault(); defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!Installation(root: dir, local: local) { nil }.vaultWasRemoved)
        Installation(root: dir, local: local) { nil }.update { $0.setupDone = true }
        local.data = nil
        let after = Installation(root: dir, local: local) { nil }
        #expect(after.vaultWasRemoved && !after.update { $0.setupDone = true })
        try after.startOver()
        #expect(!after.vaultWasRemoved && !after.vault.setupDone)
    }
    @Test func silentGuardIsNotARemovedVault() {
        let dir = folder(), g = MemoryVault(); defer { try? FileManager.default.removeItem(at: dir) }
        Installation(root: dir, local: MemoryVault()) { g }.update { $0.setupDone = true }
        g.broken = true
        let i = Installation(root: dir, local: MemoryVault()) { g }
        #expect(i.problem != nil && !i.vaultWasRemoved)
    }
    @Test func unreadableVaultChangesNothing() {
        let dir = folder(), local = MemoryVault(); local.broken = true
        let i = Installation(root: dir, local: local) { nil }
        #expect(i.problem != nil && !i.update { $0.setupDone = true })
    }
}
