import Foundation
import KFCore

/// Finds the vault, moves it to the guard once there is one, and notices when someone removed it.
/// Main thread only.
public final class Installation {
    public private(set) var vault: Vault
    public private(set) var usesGuard = false
    /// The recordings are there but their key is gone: someone deleted it. Never treat that as a new install.
    public private(set) var vaultWasRemoved = false
    /// The vault is there but cannot be read right now.
    public private(set) var problem: String?
    private var store: VaultStore
    private let marker: URL

    public init(root: URL = Paths.root, local: VaultStore, connectGuard: () -> VaultStore?) {
        marker = root.appendingPathComponent("installed")
        store = local
        vault = Vault()
        do {
            var data = try local.load()
            if let g = connectGuard() {
                do {
                    let held = try g.load()
                    if held == nil, let d = data { try g.save(d) }                    // first time with the guard: move it
                    data = held ?? data; store = g; usesGuard = true
                    try? local.delete()
                } catch { Log.warn("vault", "guard not usable: \(error)") }
            }
            let mark = try? String(contentsOf: marker, encoding: .utf8)
            if let data { vault = try JSONDecoder().decode(Vault.self, from: data); note() }
            else if mark == "guard", !usesGuard { problem = "The background service does not answer." }
            else if mark != nil { vaultWasRemoved = true }
        } catch { problem = "\(error)"; Log.error("vault", "cannot read the vault: \(error)") }
    }

    /// Change the vault and save it at once. Returns false if it could not be saved (then nothing changed).
    @discardableResult
    public func update(_ change: (inout Vault) -> Void) -> Bool {
        guard problem == nil, !vaultWasRemoved else { return false }
        var v = vault
        change(&v)
        guard v != vault else { return true }
        do {
            try store.save(JSONEncoder().encode(v))
            vault = v
            note()
            return true
        } catch { Log.error("vault", "cannot save the vault: \(error)"); return false }
    }

    /// Remember next to the recordings that there is a vault, and who holds it.
    private func note() {
        guard vault.setupDone else { return }
        let text = usesGuard ? "guard" : "keychain"
        guard (try? String(contentsOf: marker, encoding: .utf8)) != text else { return }
        try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: marker, atomically: true, encoding: .utf8)
    }

    /// Start again after the vault was removed: the old recordings cannot be opened any more.
    public func startOver() throws {
        guard vaultWasRemoved else { return }
        try? FileManager.default.removeItem(at: marker)
        vaultWasRemoved = false
        vault = Vault()
        try store.save(JSONEncoder().encode(vault))
    }

    /// Switch to the guard as soon as the owner approved it, without a restart.
    public func adopt(guard g: VaultStore) {
        guard !usesGuard, problem == nil, !vaultWasRemoved else { return }
        do {
            guard try g.load() == nil else { return }
            try g.save(JSONEncoder().encode(vault))
            try? store.delete(); store = g; usesGuard = true; note()
            Log.info("vault", "moved to the guard")
        } catch { Log.warn("vault", "guard not usable: \(error)") }
    }
    public func alive(keepRunning: Bool) { (store as? GuardClient)?.alive(keepRunning: keepRunning) }
}
