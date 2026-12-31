import Foundation
import IOKit.hid
import IOKit.ps
import KFCore

/// Tells trackpad movement from mouse movement.
///
/// The event tap only says "the cursor moved". IOHIDManager sees the raw input values per device, so the
/// device that sent X/Y values in the last moment is the one that moved the cursor. Opening the devices
/// listen-only needs the same Input Monitoring permission as the event tap.
///
/// If no device reported recently (some built-in trackpads report through a driver that IOHIDManager
/// doesn't see as X/Y values), the fallback is: a trackpad when no external mouse is connected; with a
/// mouse connected, movement the mouse did not report is the trackpad's.
public final class PointerDeviceTracker {
    private var manager: IOHIDManager?
    private var lastDevice: PointerDevice = .unknown
    private var lastMs: Millis = -1e12
    private var devices: [String: PointerDevice] = [:]     // name -> kind, connected now
    public var recentWindowMs: Millis = 150

    public init() {}

    public func start() {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [[String: Int]] = [
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse],
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Pointer],
        ]
        IOHIDManagerSetDeviceMatchingMultiple(m, matching as CFArray)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(m, { ctx, _, _, device in
            guard let ctx else { return }
            Unmanaged<PointerDeviceTracker>.fromOpaque(ctx).takeUnretainedValue().added(device)
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(m, { ctx, _, _, device in
            guard let ctx else { return }
            Unmanaged<PointerDeviceTracker>.fromOpaque(ctx).takeUnretainedValue().removed(device)
        }, ctx)
        IOHIDManagerRegisterInputValueCallback(m, { ctx, _, _, value in
            guard let ctx else { return }
            Unmanaged<PointerDeviceTracker>.fromOpaque(ctx).takeUnretainedValue().input(value)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess {
            Log.warn("capture", String(format: "pointer device tracking unavailable (IOHIDManagerOpen 0x%08x); devices are guessed", result))
        }
        manager = m
    }

    public func stop() {
        if let m = manager { IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone)) }
        manager = nil
    }

    /// The device behind a cursor movement seen by the event tap at time t.
    public func device(atMs t: Millis) -> PointerDevice {
        if t - lastMs <= recentWindowMs, lastDevice != .unknown { return lastDevice }
        let kinds = Set(devices.values)
        if kinds.contains(.mouse) {
            return kinds.contains(.trackpad) || Self.isLaptop ? .trackpad : .mouse
        }
        if kinds.contains(.trackpad) || Self.isLaptop { return .trackpad }
        return .unknown
    }

    public var connectedSummary: String {
        devices.isEmpty ? (Self.isLaptop ? "none reported (laptop: assuming built-in trackpad)" : "none reported")
            : devices.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value.rawValue))" }.joined(separator: ", ")
    }

    // MARK: - internals

    static func kind(product: String?, builtIn: Bool, transport: String?) -> PointerDevice {
        let name = (product ?? "").lowercased()
        if name.contains("trackpad") || name.contains("touchpad") { return .trackpad }
        if builtIn || transport == "SPI" || transport == "FIFO" { return .trackpad }
        return .mouse
    }

    private static func describe(_ device: IOHIDDevice) -> (String, PointerDevice) {
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
        let builtIn = (IOHIDDeviceGetProperty(device, kIOHIDBuiltInKey as CFString) as? Bool) ?? false
        let transport = IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String
        let name = product ?? "unnamed"
        return (name, kind(product: product, builtIn: builtIn, transport: transport))
    }

    private func added(_ device: IOHIDDevice) {
        let (name, kind) = Self.describe(device)
        if devices[name] == nil { Log.info("capture", "pointer device: \(name) -> \(kind.rawValue)") }
        devices[name] = kind
    }

    private func removed(_ device: IOHIDDevice) {
        let (name, _) = Self.describe(device)
        devices[name] = nil
        Log.info("capture", "pointer device removed: \(name)")
    }

    private func input(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        guard IOHIDElementGetUsagePage(element) == kHIDPage_GenericDesktop else { return }
        let usage = IOHIDElementGetUsage(element)
        guard usage == kHIDUsage_GD_X || usage == kHIDUsage_GD_Y, IOHIDValueGetIntegerValue(value) != 0 else { return }
        lastDevice = Self.describe(IOHIDElementGetDevice(element)).1
        lastMs = Clock.nowMs()
    }

    /// Laptops have an internal battery, and a Mac with one has a built-in trackpad.
    /// (hw.model no longer says "MacBook" on recent Macs, e.g. Mac16,13.)
    static let isLaptop: Bool = {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return list.contains { ps in
            guard let desc = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any] else { return false }
            return desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }()
}
