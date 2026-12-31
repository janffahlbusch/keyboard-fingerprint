import CryptoKit
import Foundation
import Security

/// The code on paper: 16 letters and digits without look-alikes (80 bits). Only a salted hash is kept.
public struct RecoveryCode: Codable, Equatable {
    public let salt: Data, hash: Data, made: Date
    static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")       // 32 characters, no I, O, 0, 1

    public static func make(now: Date = Date()) -> (text: String, stored: RecoveryCode) {
        let raw = randomBytes(16).map { alphabet[Int($0) & 31] }
        let text = stride(from: 0, to: 16, by: 4).map { String(raw[$0..<($0 + 4)]) }.joined(separator: "-")
        let salt = randomBytes(16)
        return (text, RecoveryCode(salt: salt, hash: digest(text, salt), made: now))
    }
    public func matches(_ typed: String) -> Bool {
        let h = Self.digest(typed, salt)
        return zip(h, hash).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0 && h.count == hash.count
    }
    private static func digest(_ text: String, _ salt: Data) -> Data {
        let clean = text.uppercased().filter { alphabet.contains($0) }
        return Data(SHA256.hash(data: salt + Data(clean.utf8)))
    }
}

func randomBytes(_ n: Int) -> Data {
    var b = [UInt8](repeating: 0, count: n)
    precondition(SecRandomCopyBytes(kSecRandomDefault, n, &b) == errSecSuccess, "no secure random bytes")
    return Data(b)
}

public enum CodeCheck: Equatable { case accepted, wrong(left: Int), wait(seconds: Int), reused, notSetUp }

/// Limits guessing: five tries, then a pause that doubles every time. Kept in the vault, so a restart does not
/// give new tries. No auth-app code works twice.
public struct CodeLimiter: Codable, Equatable {
    static let tries = 5, firstPause = 60.0
    var failures = 0, pauses = 0, waitUntil: Date?, lastStep: Int64?
    public init() {}

    public mutating func check(totp code: String, secret: Data?, now: Date = Date()) -> CodeCheck {
        guard let secret else { return .notSetUp }
        if let w = waiting(now) { return w }
        guard let step = TOTP.matchingStep(code: code, secret: secret, at: now) else { return fail(now) }
        if let last = lastStep, step <= last { return .reused }
        lastStep = step
        return pass()
    }
    public mutating func check(recovery code: String, stored: RecoveryCode?, now: Date = Date()) -> CodeCheck {
        guard let stored else { return .notSetUp }
        if let w = waiting(now) { return w }
        return stored.matches(code) ? pass() : fail(now)
    }
    private func waiting(_ now: Date) -> CodeCheck? { waitUntil.flatMap { $0 > now ? .wait(seconds: Int($0.timeIntervalSince(now).rounded(.up))) : nil } }
    private mutating func pass() -> CodeCheck { failures = 0; pauses = 0; waitUntil = nil; return .accepted }
    private mutating func fail(_ now: Date) -> CodeCheck {
        failures += 1
        guard failures >= Self.tries else { return .wrong(left: Self.tries - failures) }
        let pause = Self.firstPause * pow(2, Double(min(pauses, 10)))
        failures = 0; pauses += 1; waitUntil = now.addingTimeInterval(pause)
        return .wait(seconds: Int(pause))
    }
}
