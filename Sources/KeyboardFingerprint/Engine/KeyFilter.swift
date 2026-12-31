import ApplicationServices
import CoreGraphics
import KFCore

/// While the shield is up: drop every key except what the code field and the Touch ID dialog need.
/// Blocks Spotlight, Siri and dictation keys, Mission Control, media and brightness keys, and every
/// shortcut with Command, Control, Option or Fn. Needs the Accessibility permission (filtering, not just listening).
final class ShieldKeyFilter {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private(set) var droppedCount = 0
    var isRunning: Bool { tap != nil }

    /// Top-row and keypad digits, Return, keypad Enter, Backspace, Escape (cancels the Touch ID dialog).
    static let allowedKeyCodes: Set<Int64> = [
        29, 18, 19, 20, 21, 23, 22, 26, 28, 25,          // 0-9
        82, 83, 84, 85, 86, 87, 88, 89, 91, 92,          // keypad 0-9
        36, 76, 51, 53,                                  // Return, Enter, Backspace, Escape
    ]
    /// Letters, only while the recovery code is typed.
    static let letterKeyCodes: Set<Int64> = Set((0...17).map(Int64.init)).union([31, 32, 34, 35, 37, 38, 40, 45, 46]).subtracting([10])
    var allowLetters = false
    static let blockingFlags: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn]
    /// NX_SYSDEFINED: media, brightness, volume, Mission Control, Spotlight, dictation and Siri keys.
    static let systemDefined = CGEventType(rawValue: 14)!

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Pure rule, unit-testable: should this event reach the system?
    static func allows(type: CGEventType, keyCode: Int64, flags: CGEventFlags, letters: Bool = false) -> Bool {
        switch type {
        case .keyDown, .keyUp:
            // Shift alone is fine (Shift+digit still types a digit on most layouts); anything else is a shortcut.
            return (allowedKeyCodes.contains(keyCode) || letters && letterKeyCodes.contains(keyCode)) && flags.intersection(blockingFlags).isEmpty
        case .flagsChanged:
            return false   // no modifier presses: the Globe/Fn key opens dictation and emoji
        default:
            return type != systemDefined
        }
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, Self.systemDefined]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: shieldKeyFilterCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.warn("shield", "key filter NOT running: Accessibility is off. "
                     + "Function keys, Spotlight and Siri still work.")
            return false
        }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        droppedCount = 0
        Log.info("shield", "key filter on: only digits, Return, Backspace and Escape get through")
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        Log.info("shield", "key filter off (\(droppedCount) key event(s) blocked)")
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            Log.warn("shield", "key filter was disabled by the system; re-enabled")
            return Unmanaged.passUnretained(event)
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if Self.allows(type: type, keyCode: code, flags: event.flags, letters: allowLetters) {
            return Unmanaged.passUnretained(event)
        }
        droppedCount += 1
        return nil
    }
}

private func shieldKeyFilterCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                     userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<ShieldKeyFilter>.fromOpaque(userInfo).takeUnretainedValue().handle(type: type, event: event)
}
