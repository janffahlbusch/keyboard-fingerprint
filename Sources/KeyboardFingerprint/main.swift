import AppKit
import KFCore
import SwiftUI

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--render"), args.count > i + 1 {
    MainActor.assumeIsolated { renderScreens(to: URL(fileURLWithPath: args[i + 1])) }
    exit(0)
}

// Only one copy works at a time. The copy that macOS starts in the background waits here and takes over at once
// if the other one is gone.
try? Paths.ensureRoot()
let lockFile = open(Paths.root.appendingPathComponent("running").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
if args.contains("--standby") { flock(lockFile, LOCK_EX) }
else if flock(lockFile, LOCK_EX | LOCK_NB) != 0 {
    DistributedNotificationCenter.default().postNotificationName(.init(AppInfo.bundleID + ".show"), object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate(openWindow: !args.contains("--standby"))
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
