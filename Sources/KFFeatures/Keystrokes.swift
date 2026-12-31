import Foundation
import KFCore

/// Pairs key down/up into Keystrokes like research/src/demo.py's Recorder: ignores auto-repeat and a
/// second down for a key already down; emits on release; release without press is dropped. Modifier
/// keys count as keystrokes too. Stale downs older than 5 s are dropped.
public final class KeystrokeAssembler {
    public static let staleAfterMs: Millis = 5_000

    private let keyMapper: (UInt16) -> Int
    private var down: [UInt16: Millis] = [:]

    public init(keyMapper: @escaping (UInt16) -> Int = KeyCodeMap.jsKeyCode(forMacKeyCode:)) {
        self.keyMapper = keyMapper
    }

    public func handle(_ event: RawKeyEvent) -> Keystroke? {
        dropStale(now: event.timestampMs)
        switch event.phase {
        case .down:
            if event.isRepeat || down[event.macKeyCode] != nil { return nil }
            down[event.macKeyCode] = event.timestampMs
            return nil
        case .up:
            guard let start = down.removeValue(forKey: event.macKeyCode) else { return nil }
            return Keystroke(pressMs: start, releaseMs: event.timestampMs, jsKeyCode: keyMapper(event.macKeyCode))
        }
    }

    public func reset() {
        down.removeAll()
    }

    /// Number of keys currently held (for diagnostics; no key codes are exposed).
    public var keysDown: Int { down.count }

    private func dropStale(now: Millis) {
        guard !down.isEmpty else { return }
        down = down.filter { now - $0.value <= Self.staleAfterMs }
    }
}

public enum KeystrokeFeatures {
    public static let clipSeconds = 1.0
    public static let padKey = 0
    public static let unknownKey = 257

    /// Exact port of features.py keycode_to_index.
    public static func keyIndex(forJSKeyCode code: Int) -> Int {
        (0...255).contains(code) ? code + 1 : unknownKey
    }

    /// Exact port of features.py sequence_features.
    public static func sequenceFeatures(_ strokes: [Keystroke], seqLen: Int = KeystrokeWindow.seqLen,
                                        createdAtMs: Millis = 0) -> KeystrokeWindow {
        // np.argsort(kind="stable"): ties keep input order
        let sorted = strokes.enumerated()
            .sorted { $0.element.pressMs != $1.element.pressMs ? $0.element.pressMs < $1.element.pressMs : $0.offset < $1.offset }
            .map(\.element)
        let n = sorted.count
        let length = min(n, seqLen)
        let nf = KeystrokeWindow.nTimeFeatures
        var times = [Float](repeating: 0, count: seqLen * nf)
        var keys = [Int](repeating: padKey, count: seqLen)

        func clip(_ ms: Double) -> Float {
            Float(min(max(ms / 1000.0, -clipSeconds), clipSeconds))
        }
        for i in 0..<length {
            let k = sorted[i]
            times[i * nf] = clip(k.releaseMs - k.pressMs)
            if i + 1 < n {
                let next = sorted[i + 1]
                times[i * nf + 1] = clip(next.pressMs - k.pressMs)
                times[i * nf + 2] = clip(next.pressMs - k.releaseMs)
                times[i * nf + 3] = clip(next.releaseMs - k.releaseMs)
            }
            keys[i] = keyIndex(forJSKeyCode: k.jsKeyCode)
        }
        return KeystrokeWindow(times: times, keys: keys, length: length, createdAtMs: createdAtMs)
    }
}

/// Live windowing of keystrokes: keeps the last `windowSize` keystrokes; emits a window every `stride`
/// new keystrokes once at least `minKeystrokes` are buffered. A pause longer than `resetAfterIdleMs`
/// between keystrokes clears the buffer (a new typing burst).
public final class KeystrokeWindower {
    public let windowSize: Int
    public let stride: Int
    public let minKeystrokes: Int
    public let resetAfterIdleMs: Millis

    private var buffer: [Keystroke] = []
    private var sinceEmit = 0
    private var lastActivityMs: Millis?

    public init(windowSize: Int = 50, stride: Int = 10, minKeystrokes: Int = 20, resetAfterIdleMs: Millis = 30_000) {
        self.windowSize = max(1, windowSize)
        self.stride = max(1, stride)
        self.minKeystrokes = max(1, minKeystrokes)
        self.resetAfterIdleMs = resetAfterIdleMs
    }

    /// Add one keystroke (in the order they are released). Returns a window when one is due.
    /// The window's createdAtMs is the keystroke's release time.
    public func add(_ k: Keystroke) -> KeystrokeWindow? {
        // idle gap: from the last key activity (latest release) to this press
        if let last = lastActivityMs, k.pressMs - last > resetAfterIdleMs {
            reset()
        }
        lastActivityMs = max(lastActivityMs ?? k.releaseMs, k.releaseMs)
        buffer.append(k)
        if buffer.count > windowSize { buffer.removeFirst(buffer.count - windowSize) }
        sinceEmit += 1
        guard buffer.count >= minKeystrokes, sinceEmit >= stride else { return nil }
        sinceEmit = 0
        return KeystrokeFeatures.sequenceFeatures(buffer, seqLen: KeystrokeWindow.seqLen, createdAtMs: k.releaseMs)
    }

    public func reset() {
        buffer.removeAll()
        sinceEmit = 0
        lastActivityMs = nil
    }

    public var bufferedCount: Int { buffer.count }
}
