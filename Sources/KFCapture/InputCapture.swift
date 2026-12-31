import CoreGraphics
import Foundation
import KFCore

public enum TapState: Equatable {
    case running
    case reenabledAfterTimeout
    case permissionLost
    case failedToStart(String)
}

/// Listen-only CGEventTap (kCGEventTapOptionListenOnly, kCGSessionEventTap, head insert) on the MAIN run loop.
/// Privacy: key codes and timings only, never characters. Nothing here is logged per event.
public final class InputCapture {
    public var onKey: ((RawKeyEvent) -> Void)?
    public var onPointer: ((PointerEvent) -> Void)?
    public var onTapStateChange: ((TapState) -> Void)?

    /// Number of events seen since start (for a status line), split by kind.
    public private(set) var keyEventCount: Int = 0
    public private(set) var pointerEventCount: Int = 0

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionTimer: Timer?
    private var reportedPermissionLost = false
    /// Bitmask of mouse buttons currently down (bit 0 left, 1 right, 2 other).
    private var buttonsDown: UInt8 = 0

    public init() {}

    deinit { stop() }

    public var isRunning: Bool { tap != nil }

    /// Event types the tap listens to.
    static let listenedTypes: [CGEventType] = [
        .keyDown, .keyUp, .flagsChanged,
        .mouseMoved,
        .leftMouseDown, .leftMouseUp, .leftMouseDragged,
        .rightMouseDown, .rightMouseUp, .rightMouseDragged,
        .otherMouseDown, .otherMouseUp, .otherMouseDragged,
    ]

    static var eventMask: CGEventMask {
        listenedTypes.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
    }

    @discardableResult
    public func start() -> Bool {
        if isRunning { return true }
        keyEventCount = 0
        pointerEventCount = 0
        buttonsDown = 0
        reportedPermissionLost = false

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: InputCapture.eventMask,
            callback: inputCaptureCallback,
            userInfo: userInfo
        ) else {
            let reason = Permissions.hasInputMonitoring()
                ? "CGEvent.tapCreate returned nil"
                : "CGEvent.tapCreate returned nil: Input Monitoring permission missing"
            Log.error("capture", "event tap failed to start (\(reason))")
            onTapStateChange?(.failedToStart(reason))
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        runLoopSource = source

        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            self?.checkPermission()
        }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer

        Log.info("capture", "event tap running (listen-only)")
        onTapStateChange?(.running)
        return true
    }

    public func stop() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        if let port = tap {
            CGEvent.tapEnable(tap: port, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CFMachPortInvalidate(port)
            Log.info("capture", "event tap stopped")
        }
        tap = nil
        runLoopSource = nil
        buttonsDown = 0
    }

    // MARK: - Permission

    private func checkPermission() {
        if Permissions.hasInputMonitoring() {
            reportedPermissionLost = false
        } else {
            reportPermissionLost()
        }
    }

    private func reportPermissionLost() {
        guard !reportedPermissionLost else { return }
        reportedPermissionLost = true
        Log.warn("capture", "Input Monitoring permission lost: no events will arrive")
        onTapStateChange?(.permissionLost)
    }

    // MARK: - Event handling

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            handleTapDisabled()
        case .keyDown, .keyUp:
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            keyEventCount += 1
            onKey?(RawKeyEvent(macKeyCode: code, phase: type == .keyDown ? .down : .up,
                               timestampMs: Clock.nowMs(), isRepeat: isRepeat, isModifier: false))
        case .flagsChanged:
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            guard let phase = InputCapture.modifierPhase(keyCode: code, flags: event.flags) else { return }
            keyEventCount += 1
            onKey?(RawKeyEvent(macKeyCode: code, phase: phase, timestampMs: Clock.nowMs(),
                               isRepeat: false, isModifier: true))
        default:
            guard let update = InputCapture.buttonUpdate(for: type) else { return }
            if let bit = update.bit {
                if update.press { buttonsDown |= bit } else { buttonsDown &= ~bit }
            }
            let held = buttonsDown != 0 || update.isDrag
            let loc = event.location
            pointerEventCount += 1
            onPointer?(PointerEvent(timestampMs: Clock.nowMs(), x: Double(loc.x), y: Double(loc.y),
                                    held: held, press: update.press))
        }
    }

    private func handleTapDisabled() {
        guard let port = tap else { return }
        if !Permissions.hasInputMonitoring() {
            reportPermissionLost()
            return
        }
        CGEvent.tapEnable(tap: port, enable: true)
        if CGEvent.tapIsEnabled(tap: port) {
            Log.warn("capture", "event tap was disabled by the system; re-enabled")
            onTapStateChange?(.reenabledAfterTimeout)
        } else {
            reportPermissionLost()
        }
    }

    // MARK: - Pure helpers (unit-tested)

    /// The modifier flag a flagsChanged key code controls, nil for non-modifier codes.
    static func modifierFlag(forKeyCode code: UInt16) -> CGEventFlags? {
        switch code {
        case 56, 60: return .maskShift
        case 59, 62: return .maskControl
        case 58, 61: return .maskAlternate
        case 55, 54: return .maskCommand
        case 57: return .maskAlphaShift
        case 63: return .maskSecondaryFn
        default: return nil
        }
    }

    /// Down if that modifier's flag is now set, up otherwise; nil for unknown key codes.
    static func modifierPhase(keyCode: UInt16, flags: CGEventFlags) -> KeyPhase? {
        guard let flag = modifierFlag(forKeyCode: keyCode) else { return nil }
        return flags.contains(flag) ? .down : .up
    }

    struct ButtonUpdate: Equatable {
        /// Button bit changed by this event, nil for moves/drags.
        let bit: UInt8?
        let press: Bool
        let isDrag: Bool
    }

    static func buttonUpdate(for type: CGEventType) -> ButtonUpdate? {
        switch type {
        case .mouseMoved: return ButtonUpdate(bit: nil, press: false, isDrag: false)
        case .leftMouseDown: return ButtonUpdate(bit: 1, press: true, isDrag: false)
        case .leftMouseUp: return ButtonUpdate(bit: 1, press: false, isDrag: false)
        case .rightMouseDown: return ButtonUpdate(bit: 2, press: true, isDrag: false)
        case .rightMouseUp: return ButtonUpdate(bit: 2, press: false, isDrag: false)
        case .otherMouseDown: return ButtonUpdate(bit: 4, press: true, isDrag: false)
        case .otherMouseUp: return ButtonUpdate(bit: 4, press: false, isDrag: false)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return ButtonUpdate(bit: nil, press: false, isDrag: true)
        default: return nil
        }
    }
}

/// C callback: no captured context; the InputCapture instance comes in through userInfo (unretained).
private func inputCaptureCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                  userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let userInfo {
        let capture = Unmanaged<InputCapture>.fromOpaque(userInfo).takeUnretainedValue()
        capture.handle(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}
