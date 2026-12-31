import Foundation
import IOKit.hid
import KFCore

/// Tells which keyboard typed a key: the built-in one, or an external one by USB/Bluetooth vendor and product id.
///
/// Like PointerDeviceTracker: the event tap only says "a key went down", IOHIDManager sees the raw key values per
/// device (listen-only, same Input Monitoring permission). The device that reported a key in the last moment is the
/// one that typed it. Only device identity is read here, never which key (the event tap handles keys).
/// The id is a model number, not a serial number: two keyboards of the same model share one profile.
public final class KeyboardDeviceTracker {
    private var manager: IOHIDManager?
    private var lastID = "unknown"
    private var lastMs: Millis = -1e12
    /// Connected now: id -> product name. Some mice also report as keyboards.
    public private(set) var connected: [String: String] = [:]
    public var onChange: (() -> Void)?
    public var recentWindowMs: Millis = 500

    public init() {}

    public func start() {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Int] = [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
                                       kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard]
        IOHIDManagerSetDeviceMatching(m, matching as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, { ctx, _, _, device in
            guard let ctx else { return }
            Unmanaged<KeyboardDeviceTracker>.fromOpaque(ctx).takeUnretainedValue().added(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { ctx, _, _, device in
            guard let ctx else { return }
            Unmanaged<KeyboardDeviceTracker>.fromOpaque(ctx).takeUnretainedValue().removed(device)
        }, ctx)
        IOHIDManagerRegisterInputValueCallback(m, { ctx, _, _, value in
            guard let ctx else { return }
            Unmanaged<KeyboardDeviceTracker>.fromOpaque(ctx).takeUnretainedValue().input(value)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess {
            Log.warn("capture", String(format: "keyboard tracking unavailable (IOHIDManagerOpen 0x%08x); keyboards are guessed", result))
        }
        manager = m
    }

    public func stop() {
        if let m = manager { IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone)) }
        manager = nil
    }

    /// The keyboard behind a key event seen by the event tap at time t.
    public func keyboard(atMs t: Millis) -> String {
        if t - lastMs <= recentWindowMs, lastID != "unknown" { return lastID }
        let ids = Set(connected.keys)
        if ids.count == 1, let only = ids.first { return only }
        if ids.isEmpty, PointerDeviceTracker.isLaptop { return "built-in" }
        return "unknown"
    }

    public var connectedSummary: String {
        connected.isEmpty ? (PointerDeviceTracker.isLaptop ? "none reported (laptop: assuming built-in)" : "none reported")
            : connected.sorted { $0.key < $1.key }.map { "\($0.value) (\($0.key))" }.joined(separator: ", ")
    }

    // MARK: - internals

    /// "built-in" for the internal keyboard, else "ext-<vendor>-<product>" in hex.
    static func identifier(builtIn: Bool, transport: String?, vendorID: Int?, productID: Int?) -> String {
        if builtIn || transport == "SPI" || transport == "FIFO" { return "built-in" }
        guard let v = vendorID, let p = productID else { return "ext-unknown" }
        return String(format: "ext-%04x-%04x", v & 0xffff, p & 0xffff)
    }

    private static func describe(_ device: IOHIDDevice) -> (id: String, name: String) {
        func prop(_ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }
        let id = identifier(builtIn: (prop(kIOHIDBuiltInKey) as? Bool) ?? false,
                            transport: prop(kIOHIDTransportKey) as? String,
                            vendorID: prop(kIOHIDVendorIDKey) as? Int, productID: prop(kIOHIDProductIDKey) as? Int)
        return (id, (prop(kIOHIDProductKey) as? String) ?? "unnamed keyboard")
    }

    private func added(_ device: IOHIDDevice) {
        let (id, name) = Self.describe(device)
        if connected[id] == nil { Log.info("capture", "keyboard: \(name) -> \(id)") }
        connected[id] = name
        onChange?()
    }

    private func removed(_ device: IOHIDDevice) {
        let (id, name) = Self.describe(device)
        connected[id] = nil
        onChange?()
        Log.info("capture", "keyboard removed: \(name)")
    }

    private func input(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        guard IOHIDElementGetUsagePage(element) == kHIDPage_KeyboardOrKeypad else { return }
        let usage = IOHIDElementGetUsage(element)
        guard usage >= 0x04, usage <= 0xE7 else { return }      // real keys and modifiers, not status values
        lastID = Self.describe(IOHIDElementGetDevice(element)).id
        lastMs = Clock.nowMs()
    }
}
