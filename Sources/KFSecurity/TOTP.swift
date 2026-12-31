import CryptoKit
import Foundation
import Security

// Authenticator-app codes (RFC 6238 TOTP: HMAC-SHA1, 30 s steps, 6 digits), the backup way
// to remove the shield when Touch ID isn't possible. Works with any authenticator app.

public enum TOTP {
    public static let period: Double = 30
    public static let digits = 6

    /// 20 random bytes (160 bits), as RFC 4226 recommends.
    public static func generateSecret() -> Data {
        var bytes = [UInt8](repeating: 0, count: 20)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "no secure random bytes")
        return Data(bytes)
    }

    public static func step(at time: Date) -> Int64 {
        Int64((time.timeIntervalSince1970 / period).rounded(.down))
    }

    /// The code for one time step.
    public static func code(secret: Data, step: Int64) -> String {
        var counter = UInt64(step).bigEndian
        let message = Data(bytes: &counter, count: 8)
        let mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: SymmetricKey(data: secret)))
        let offset = Int(mac[mac.count - 1] & 0x0f)
        let binary = (UInt32(mac[offset] & 0x7f) << 24) | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8) | UInt32(mac[offset + 3])
        let value = binary % UInt32(pow(10, Double(digits)))
        return String(format: "%0\(digits)u", value)
    }

    public static func code(secret: Data, at time: Date) -> String {
        code(secret: secret, step: step(at: time))
    }

    /// The matching time step if `code` is valid now or one step before/after (clock drift), else nil.
    public static func matchingStep(code input: String, secret: Data, at time: Date, window: Int64 = 1) -> Int64? {
        let digitsOnly = input.filter(\.isNumber)
        guard digitsOnly.count == digits else { return nil }
        let now = step(at: time)
        for s in (now - window)...(now + window) where constantTimeEqual(code(secret: secret, step: s), digitsOnly) {
            return s
        }
        return nil
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    /// otpauth:// URI for authenticator apps (shown as a QR code at setup).
    public static func provisioningURI(secret: Data, account: String, issuer: String = "Keyboard Fingerprint") -> String {
        func esc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
        return "otpauth://totp/\(esc(issuer)):\(esc(account))?secret=\(Base32.encode(secret))&issuer=\(esc(issuer))"
            + "&algorithm=SHA1&digits=\(digits)&period=\(Int(period))"
    }
}

public enum Base32 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    public static func encode(_ data: Data) -> String {
        var out = "", buffer = 0, bits = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte); bits += 8
            while bits >= 5 {
                out.append(alphabet[(buffer >> (bits - 5)) & 31]); bits -= 5
            }
        }
        if bits > 0 { out.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return out
    }

    public static func decode(_ text: String) -> Data? {
        var buffer = 0, bits = 0, out = [UInt8]()
        for ch in text.uppercased() where ch != "=" && ch != " " {
            guard let v = alphabet.firstIndex(of: ch) else { return nil }
            buffer = (buffer << 5) | v; bits += 5
            if bits >= 8 { out.append(UInt8((buffer >> (bits - 8)) & 0xff)); bits -= 8 }
        }
        return Data(out)
    }
}
