import AppKit
import Foundation
import KFCore

/// Tracks the app in front.
public final class FrontmostAppMonitor {
    public private(set) var current: FrontmostApp?
    public var onChange: ((FrontmostApp?) -> Void)?
    private var observer: NSObjectProtocol?

    public init() {}

    deinit { stop() }

    public func start() {
        guard observer == nil else { return }
        current = NSWorkspace.shared.frontmostApplication.map(FrontmostAppMonitor.describe)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
                ?? NSWorkspace.shared.frontmostApplication
            let next = app.map(FrontmostAppMonitor.describe)
            guard next != self.current else { return }
            self.current = next
            self.onChange?(next)
        }
    }

    public func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }

    static func describe(_ app: NSRunningApplication) -> FrontmostApp {
        let category = app.bundleURL.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String }
        return FrontmostApp(bundleID: app.bundleIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? "unknown",
                            pid: app.processIdentifier, isGame: category?.hasSuffix("games") ?? false)
    }
}

/// Screen lock/unlock, sleep/wake, fast user switching.
public final class SessionMonitor {
    public var onEvent: ((SessionEvent) -> Void)?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    public init() {}

    deinit { stop() }

    public func start() {
        guard workspaceObservers.isEmpty, distributedObservers.isEmpty else { return }
        let dnc = DistributedNotificationCenter.default()
        let distributed: [(String, SessionEvent)] = [
            ("com.apple.screenIsLocked", .screenLocked),
            ("com.apple.screenIsUnlocked", .screenUnlocked),
        ]
        for (name, event) in distributed {
            distributedObservers.append(dnc.addObserver(forName: Notification.Name(name), object: nil, queue: .main) {
                [weak self] _ in self?.emit(event)
            })
        }
        let wnc = NSWorkspace.shared.notificationCenter
        let workspace: [(Notification.Name, SessionEvent)] = [
            (NSWorkspace.willSleepNotification, .systemWillSleep),
            (NSWorkspace.didWakeNotification, .systemDidWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionResignedActive),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionBecameActive),
        ]
        for (name, event) in workspace {
            workspaceObservers.append(wnc.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in self?.emit(event)
            })
        }
    }

    public func stop() {
        let dnc = DistributedNotificationCenter.default()
        distributedObservers.forEach { dnc.removeObserver($0) }
        let wnc = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { wnc.removeObserver($0) }
        distributedObservers = []
        workspaceObservers = []
    }

    private func emit(_ event: SessionEvent) {
        Log.info("capture", "session: \(event.rawValue)")
        onEvent?(event)
    }
}
