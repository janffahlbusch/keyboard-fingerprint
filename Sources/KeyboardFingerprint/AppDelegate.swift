import AppKit
import KFCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let engine = Engine(), openWindow: Bool
    private var window: NSWindow?, item: NSStatusItem!
    init(openWindow: Bool) { self.openWindow = openWindow }

    func applicationDidFinishLaunching(_ n: Notification) {
        makeMainMenu()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        engine.showWindow = { [weak self] in self?.show() }
        engine.menuChanged = { [weak self] in self?.updateIcon() }
        DistributedNotificationCenter.default().addObserver(forName: .init(AppInfo.bundleID + ".show"), object: nil, queue: .main) { [weak self] _ in self?.show() }
        engine.start()
        if openWindow { show() }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return true }
    /// Quitting ends the protection, so it needs the owner. Logging out and shutting down must still work.
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        if NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil { return .terminateNow }
        engine.quit(); return .terminateCancel
    }

    @objc func show() {
        guard !engine.shield.isUp else { return }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = AppInfo.name; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 760, height: 600); w.appearance = NSAppearance(named: .aqua); w.delegate = self
            w.contentView = NSHostingView(rootView: RootView(e: engine)); w.center(); window = w
        }
        engine.refresh()
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func windowWillClose(_ n: Notification) {
        if case .newKeyboard(let id, _)? = engine.question { engine.allowOnce(id) }
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: menu bar

    private func updateIcon() {
        let (name, text): (String, String) = switch engine.now.state {
        case .learning: ("waveform", "Learning")
        case .protected: ("waveform.badge.checkmark", "Protected")
        case .paused: ("pause.circle", "Paused")
        case .problem: ("exclamationmark.triangle", "Needs attention")
        }
        item?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "\(AppInfo.name): \(text)") ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: text)
    }
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: String, _ f: Selector?, to menu: NSMenu? = nil, tag: Int = 0) { let i = NSMenuItem(title: t, action: f, keyEquivalent: ""); i.target = self; i.tag = tag; (menu ?? m).addItem(i) }
        let s = engine.now
        switch s.state {
        case .learning:
            let left = max(0, Goals.typingHours - s.typingHours)
            add(left > 0 ? "Learning: \(hoursText(left)) of typing to go" : "Learning: ready to train", nil)
        case .protected: add("Protected", nil)
        case .paused(let u): add(u.map { "Paused until \(timeText($0))" } ?? "Paused until you lock the Mac", nil); add("Protect Again", #selector(resume))
        case .problem(let p): add(p == .accessibility ? "The lock screen is weaker" : "Not protected", nil); add("Fix This…", #selector(show))
        }
        if engine.setup == nil, s.state == .protected || s.state == .learning {
            let sub = NSMenu(), i = NSMenuItem(title: "Pause", action: nil, keyEquivalent: "")
            add("For 15 Minutes…", #selector(pause(_:)), to: sub, tag: 15); add("For 1 Hour…", #selector(pause(_:)), to: sub, tag: 60); add("Until I Lock the Mac…", #selector(pause(_:)), to: sub, tag: 0)
            i.submenu = sub; m.addItem(i)
        }
        m.addItem(.separator()); add("Open \(AppInfo.name)", #selector(show)); add("Settings…", #selector(settings)); m.addItem(.separator()); add("Quit…", #selector(quit))
    }
    @objc private func pause(_ i: NSMenuItem) { engine.pause(i.tag == 0 ? nil : i.tag) }
    @objc private func resume() { engine.resume() }
    @objc private func settings() { engine.page = .settings; show() }
    @objc private func quit() { engine.quit() }

    private func makeMainMenu() {
        let main = NSMenu(), a = NSMenu(), ed = NSMenu(title: "Edit"), w = NSMenu(title: "Window")
        let s = NSMenuItem(title: "Settings…", action: #selector(settings), keyEquivalent: ","); s.target = self; a.addItem(s); a.addItem(.separator())
        let q = NSMenuItem(title: "Quit \(AppInfo.name)…", action: #selector(quit), keyEquivalent: "q"); q.target = self; a.addItem(q)
        ed.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"); ed.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        w.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"); w.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        for x in [a, ed, w] { let i = NSMenuItem(); i.submenu = x; main.addItem(i) }
        NSApp.mainMenu = main
    }
}
