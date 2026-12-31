import Foundation

// Input events as they flow through the agent.
// Privacy rule for every type here: timings, key codes and relative movement only.
// Never the characters a key produced, never absolute screen positions on disk.

/// Milliseconds on a monotonic clock (same clock for keys and pointer).
public typealias Millis = Double

public enum Clock {
    /// Monotonic milliseconds since boot. Use this for every event timestamp.
    public static func nowMs() -> Millis {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
    }
}

public enum KeyPhase: String, Sendable, Codable {
    case down, up
}

/// One raw key event from the event tap, before down/up pairing.
public struct RawKeyEvent: Sendable, Equatable {
    /// macOS virtual key code (kVK_*), not a character.
    public let macKeyCode: UInt16
    public let phase: KeyPhase
    public let timestampMs: Millis
    /// Auto-repeat while a key is held. Repeats are ignored by the feature code.
    public let isRepeat: Bool
    /// Shift, Control, Option, Command, Caps Lock, Fn (from flagsChanged events).
    public let isModifier: Bool

    public init(macKeyCode: UInt16, phase: KeyPhase, timestampMs: Millis, isRepeat: Bool = false, isModifier: Bool = false) {
        self.macKeyCode = macKeyCode
        self.phase = phase
        self.timestampMs = timestampMs
        self.isRepeat = isRepeat
        self.isModifier = isModifier
    }
}

/// One complete keystroke: press and release paired, key mapped to a JavaScript keyCode
/// (the code space of the Aalto dataset the typing model was trained on).
public struct Keystroke: Sendable, Codable, Equatable {
    public let pressMs: Millis
    public let releaseMs: Millis
    /// JavaScript keyCode 0...255, or 256 for "unknown key" (as in research/src/demo.py).
    public let jsKeyCode: Int

    public init(pressMs: Millis, releaseMs: Millis, jsKeyCode: Int) {
        self.pressMs = pressMs
        self.releaseMs = releaseMs
        self.jsKeyCode = jsKeyCode
    }
}

/// One mouse or trackpad event. x/y are screen points and stay in memory only:
/// the feature code turns them into relative movement (dx, dy) right away.
public struct PointerEvent: Sendable, Codable, Equatable {
    public let timestampMs: Millis
    public let x: Double
    public let y: Double
    /// True while any button is held.
    public let held: Bool
    /// True on a button-down event.
    public let press: Bool

    public init(timestampMs: Millis, x: Double, y: Double, held: Bool, press: Bool) {
        self.timestampMs = timestampMs
        self.x = x
        self.y = y
        self.held = held
        self.press = press
    }
}

/// Model input for the typing model: same layout as research/src/features.py sequence_features.
public struct KeystrokeWindow: Sendable, Equatable {
    public static let seqLen = 50
    public static let nTimeFeatures = 4
    /// Row-major seqLen x 4: hold, press->press, release->press, release->release (seconds, clipped to +-1).
    public let times: [Float]
    /// seqLen key indices: 0 = padding, 1...256 = JS keyCode + 1, 257 = unknown.
    public let keys: [Int]
    /// Number of real (non-padding) keystrokes.
    public let length: Int
    public let createdAtMs: Millis
    /// Keyboard that typed most of the window ("built-in", "ext-<vendor>-<product>" or "unknown"), set by the
    /// agent after windowing. Each keyboard gets its own typing profile: on a new keyboard the owner looks like
    /// a stranger (Buffalo dataset: 27-33% error a month later).
    public var keyboard: String

    public init(times: [Float], keys: [Int], length: Int, createdAtMs: Millis, keyboard: String = "unknown") {
        self.times = times
        self.keys = keys
        self.length = length
        self.createdAtMs = createdAtMs
        self.keyboard = keyboard
    }
}

/// Which pointing device moved the cursor. Each one gets its own personal model: in the DFL test a mouse
/// profile made 1.7 to 5 times as many errors on the trackpad.
public enum PointerDevice: String, Sendable, Codable {
    case trackpad, mouse, unknown
}

/// Model input for the pointer model: same layout as research/src/mouse_features.py windows.
public struct PointerWindow: Sendable, Equatable {
    public static let winSteps = 150      // 3 s at 50 Hz
    public static let nChannels = 5
    /// Row-major winSteps x 5: dx, dy, held, press, seg_start.
    public let steps: [Float]
    public let createdAtMs: Millis
    /// Device that produced most of the window's events (set by the agent after windowing).
    public var device: PointerDevice

    public init(steps: [Float], createdAtMs: Millis, device: PointerDevice = .unknown) {
        self.steps = steps
        self.createdAtMs = createdAtMs
        self.device = device
    }
}
