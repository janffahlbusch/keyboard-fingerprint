import CryptoKit
import Foundation
import KFCore
import Security

/// The few things an intruder must not read or change: the key of the recordings, the settings, the ways to
/// unlock, and whether the Mac is locked. Everything else is a file encrypted with `key`.
public struct Vault: Codable, Equatable {
    public struct Lock: Codable, Equatable {
        public enum Why: String, Codable { case someoneElse, unknownKeyboard }
        public var since: Date, why: Why, keyboard: String?
        public init(since: Date, why: Why, keyboard: String? = nil) { self.since = since; self.why = why; self.keyboard = keyboard }
    }
    public var key = randomBytes(32)
    public var settings = Settings()
    public var setupDone = false
    public var totpSecret: Data?, totpAdded: Date?
    public var recovery: RecoveryCode?
    /// Which fingerprints were enrolled when the owner last confirmed them.
    public var fingers: Data?, fingersChecked: Date?
    public var limiter = CodeLimiter()
    public var lock: Lock?
    public init() {}
}

/// AES-256-GCM. The file's name is part of the seal, so files cannot be swapped.
public struct FileSeal: Sealing {
    private let key: SymmetricKey
    public init(key: Data) { self.key = SymmetricKey(data: key) }
    public func seal(_ data: Data, name: String) throws -> Data { try AES.GCM.seal(data, using: key, authenticating: Data(name.utf8)).combined! }
    public func open(_ data: Data, name: String) throws -> Data { try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: Data(name.utf8)) }
}

public protocol VaultStore: AnyObject {
    /// nil = there is none yet. Throws if it is there but cannot be read.
    func load() throws -> Data?
    func save(_ data: Data) throws
    func delete() throws
}

/// Without the guard: the login keychain. macOS gives the item only to this signed app, but someone who knows the
/// Mac password can delete it. `Installation` notices that.
public final class KeychainVault: VaultStore {
    private let service: String
    public init(service: String = AppInfo.bundleID + ".vault") { self.service = service }
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "vault"] }
    public struct Failure: Error { public let status: OSStatus }

    public func load() throws -> Data? {
        var q = query, out: CFTypeRef?
        q[kSecReturnData as String] = true
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess else { throw Failure(status: s) }
        return out as? Data
    }
    public func save(_ data: Data) throws {
        var s = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if s == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            q[kSecAttrLabel as String] = AppInfo.name
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            s = SecItemAdd(q as CFDictionary, nil)
        }
        guard s == errSecSuccess else { throw Failure(status: s) }
    }
    public func delete() throws { SecItemDelete(query as CFDictionary) }
}

/// Tests and previews (KF_HOME): a plain file. The app never uses it for a real installation.
public final class FileVault: VaultStore {
    private let url: URL
    public init(url: URL) { self.url = url }
    public func load() throws -> Data? { FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil }
    public func save(_ data: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
    public func delete() throws { try? FileManager.default.removeItem(at: url) }
}
