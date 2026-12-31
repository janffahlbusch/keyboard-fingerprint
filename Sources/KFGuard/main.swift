import Foundation
import KFCore
import KFSecurity
import SystemConfiguration

// The guard: a small root service inside the app (Contents/Library/LaunchDaemons). It holds each user's vault in a
// folder only root can open, talks only to the app signed by the same team, and starts the app again if it stops
// without the owner's OK. It has no network code and never sees typing.

let folder = URL(fileURLWithPath: "/Library/Application Support/Keyboard Fingerprint", isDirectory: true)

final class GuardService: NSObject, NSXPCListenerDelegate {
    private var lastSeen: [uid_t: Date] = [:]
    private let lock = NSLock()

    func listener(_ l: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: GuardProtocol.self)
        c.exportedObject = Session(uid: c.effectiveUserIdentifier, service: self)
        c.resume()
        return true
    }
    func seen(_ uid: uid_t) { lock.lock(); lastSeen[uid] = Date(); lock.unlock() }

    /// Every 5 seconds: is the app of the person at the screen still there?
    func check() {
        var uid: uid_t = 0
        guard let name = SCDynamicStoreCopyConsoleUser(nil, &uid, nil) as String?, name != "loginwindow", uid >= 500,
              FileManager.default.fileExists(atPath: Session.runFile(uid).path) else { return }
        lock.lock()
        let last = lastSeen[uid]
        if last == nil { lastSeen[uid] = Date() }             // just started or just logged in: give it a moment
        lock.unlock()
        guard let last, Date().timeIntervalSince(last) > 15 else { return }
        seen(uid)
        Log.warn("guard", "the app stopped without the owner's OK: starting it again")
        if run("/bin/launchctl", ["kickstart", "gui/\(uid)/\(AppInfo.watcherLabel)"]) != 0 {
            let app = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            _ = run("/bin/launchctl", ["asuser", "\(uid)", "/usr/bin/sudo", "-u", "#\(uid)", "/usr/bin/open", "-g", app.path])
        }
    }
    private func run(_ path: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

/// One connection. The user id comes from the system, not from the app, so nobody reaches another user's vault.
final class Session: NSObject, GuardProtocol {
    let uid: uid_t
    weak var service: GuardService?
    init(uid: uid_t, service: GuardService) { self.uid = uid; self.service = service }
    static func runFile(_ uid: uid_t) -> URL { folder.appendingPathComponent("\(uid).run") }
    private var file: URL { folder.appendingPathComponent("\(uid).vault") }

    func loadVault(reply: @escaping (Data?, String?) -> Void) {
        guard FileManager.default.fileExists(atPath: file.path) else { return reply(nil, nil) }
        do { reply(try Data(contentsOf: file), nil) } catch { reply(nil, "\(error)") }
    }
    func saveVault(_ data: Data, reply: @escaping (String?) -> Void) {
        guard data.count < 1_000_000 else { return reply("too large") }
        do {
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            reply(nil)
        } catch { reply("\(error)") }
    }
    func deleteVault(reply: @escaping (String?) -> Void) {
        do { if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }; reply(nil) } catch { reply("\(error)") }
    }
    func alive(keepRunning: Bool, reply: @escaping () -> Void) {
        service?.seen(uid)
        let f = Self.runFile(uid), there = FileManager.default.fileExists(atPath: f.path)
        if keepRunning, !there { try? Data().write(to: f) } else if !keepRunning, there { try? FileManager.default.removeItem(at: f) }
        reply()
    }
}

guard let rule = Signature.requirement(identifier: AppInfo.bundleID) else {
    Log.error("guard", "this build is not signed by a team, so the app cannot be checked: stopping")
    exit(0)
}
do {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o700, .ownerAccountID: 0, .groupOwnerAccountID: 0], ofItemAtPath: folder.path)
} catch { Log.error("guard", "no private folder: \(error)"); exit(1) }

let service = GuardService()
let listener = NSXPCListener(machServiceName: AppInfo.guardLabel)
listener.setConnectionCodeSigningRequirement(rule)
listener.delegate = service
listener.resume()
let timer = Timer(timeInterval: 5, repeats: true) { _ in service.check() }
RunLoop.main.add(timer, forMode: .common)
RunLoop.main.run()
