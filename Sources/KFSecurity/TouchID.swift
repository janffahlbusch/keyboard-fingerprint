import Foundation
import KFCore
import LocalAuthentication

/// Touch ID only. The Mac password is never accepted: the whole app is about someone who knows it.
public enum TouchID {
    public enum Answer: Equatable { case yes, cancelled, lockedOut, unavailable(String), no(String) }
    private static let policy = LAPolicy.deviceOwnerAuthenticationWithBiometrics

    public static func context() -> LAContext {
        let c = LAContext()
        c.localizedFallbackTitle = ""                    // no password button
        return c
    }
    public static var isAvailable: Bool { LAContext().canEvaluatePolicy(policy, error: nil) }

    /// Changes whenever a fingerprint is added or removed. Says nothing about the fingerprints themselves.
    public static func fingers() -> Data? {
        let c = LAContext()
        guard c.canEvaluatePolicy(policy, error: nil) else { return nil }
        if #available(macOS 15, *) { return c.domainState.biometry.stateHash }
        return c.evaluatedPolicyDomainState
    }

    /// How many fingerprints this user has, if macOS tells.
    public static func fingerCount() -> Int? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/bioutil"); p.arguments = ["-c"]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return parseCount(text, uid: getuid())
    }
    static func parseCount(_ text: String, uid: uid_t) -> Int? {
        for line in text.split(separator: "\n") where line.contains("\(uid):") {
            return line.split(separator: ":").last.flatMap { $0.split(whereSeparator: { !$0.isNumber }).first }.flatMap { Int($0) }
        }
        return nil
    }

    /// Answers on the main thread. Pass a context that is shown in the app's own window to avoid the system dialog.
    public static func ask(_ reason: String, context: LAContext = context(), done: @escaping (Answer) -> Void) {
        var why: NSError?
        guard context.canEvaluatePolicy(policy, error: &why) else {
            let a: Answer = why?.code == LAError.biometryLockout.rawValue ? .lockedOut : .unavailable(why?.localizedDescription ?? "Touch ID is not set up")
            DispatchQueue.main.async { done(a) }
            return
        }
        context.evaluatePolicy(policy, localizedReason: reason) { ok, error in
            let a: Answer
            if ok { a = .yes } else {
                switch (error as? LAError)?.code {
                case .userCancel, .appCancel, .systemCancel, .userFallback: a = .cancelled
                case .biometryLockout: a = .lockedOut
                case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet: a = .unavailable(error?.localizedDescription ?? "")
                default: a = .no(error?.localizedDescription ?? "")
                }
            }
            DispatchQueue.main.async { _ = context; done(a) }
        }
    }
}
