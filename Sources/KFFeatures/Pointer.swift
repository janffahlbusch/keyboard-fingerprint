import Foundation
import KFCore

/// Exact port of research/src/mouse_features.py (events_to_steps, steps_to_windows).
/// Computation in Double (as numpy float64), stored as Float (as the float32 step arrays).
public enum PointerFeatures {
    public static let stepMs: Double = 20, idleMs: Double = 1000, minSegSteps = 3

    /// numpy: np.arange(start, stop, STEP_MS) fills start + i * ((start + step) - start).
    @inline(__always)
    static func gridValue(_ i: Int, start: Double, delta: Double) -> Double {
        switch i {
        case 0: return start
        case 1: return start + stepMs
        default: return start + Double(i) * delta
        }
    }

    /// Index of the last element <= x (np.searchsorted(side="right") - 1); -1 if none.
    @inline(__always)
    static func lastAtOrBefore(_ ts: [Double], _ x: Double, from lo0: Int = 0) -> Int {
        var lo = lo0, hi = ts.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if ts[mid] <= x { lo = mid + 1 } else { hi = mid }
        }
        return lo - 1
    }

    /// np.interp(x, xp, fp) for sorted xp (duplicates allowed), same branch structure as numpy's C code.
    @inline(__always)
    static func interp(_ x: Double, _ xp: [Double], _ fp: [Double], j jIn: Int) -> Double {
        let n = xp.count
        if jIn < 0 { return fp[0] }
        if jIn >= n - 1 { return fp[n - 1] }
        let j = jIn
        if xp[j] == x { return fp[j] }
        let slope = (fp[j + 1] - fp[j]) / (xp[j + 1] - xp[j])
        var r = slope * (x - xp[j]) + fp[j]
        if r.isNaN {
            r = slope * (x - xp[j + 1]) + fp[j + 1]
            if r.isNaN && fp[j] == fp[j + 1] { r = fp[j] }
        }
        return r
    }

    /// Exact port of mouse_features.events_to_steps (no app labels): row-major n x 5 floats and n.
    public static func eventsToSteps(_ events: [PointerEvent]) -> (steps: [Float], count: Int) {
        guard events.count >= 2 else { return ([], 0) }
        // np.argsort(t, kind="stable")
        let ev = events.enumerated()
            .sorted { $0.element.timestampMs != $1.element.timestampMs
                ? $0.element.timestampMs < $1.element.timestampMs : $0.offset < $1.offset }
            .map(\.element)
        var out: [Float] = []
        var segStart = 0
        for i in 1...ev.count {
            if i == ev.count || ev[i].timestampMs - ev[i - 1].timestampMs > idleMs {
                appendSegment(ev[segStart..<i], to: &out)
                segStart = i
            }
        }
        return (out, out.count / PointerWindow.nChannels)
    }

    static func appendSegment(_ seg: ArraySlice<PointerEvent>, to out: inout [Float]) {
        let ts = seg.map(\.timestampMs), xs = seg.map(\.x), ys = seg.map(\.y)
        guard let t0 = ts.first, let tl = ts.last, !(tl - t0 < stepMs * Double(minSegSteps)) else { return }
        let count = arangeCount(start: t0, stop: tl + 1e-6)
        let delta = (t0 + stepMs) - t0
        var press = [Bool](repeating: false, count: count)
        for e in seg where e.press {
            press[min(Int(((e.timestampMs - t0) / stepMs).rounded(.up)), count - 1)] = true
        }
        let held = seg.map(\.held)
        var prevX = 0.0, prevY = 0.0
        for i in 0..<count {
            let g = gridValue(i, start: t0, delta: delta)
            let j = lastAtOrBefore(ts, g)
            let gx = interp(g, ts, xs, j: j), gy = interp(g, ts, ys, j: j)
            let h = held[min(max(j, 0), ts.count - 1)]
            let dx = i == 0 ? 0 : Float(gx - prevX), dy = i == 0 ? 0 : Float(gy - prevY)
            out.append(contentsOf: [dx, dy, h ? 1 : 0, press[i] ? 1 : 0, i == 0 ? 1 : 0])
            prevX = gx; prevY = gy
        }
    }

    /// len(np.arange(start, stop, 20)) for stop > start.
    static func arangeCount(start: Double, stop: Double) -> Int {
        max(0, Int(((stop - start) / stepMs).rounded(.up)))
    }

    /// steps_to_windows: non-overlapping 150-step windows, remainder dropped.
    public static func stepsToWindows(steps: [Float], count: Int, createdAtMs: Millis = 0) -> [PointerWindow] {
        let per = PointerWindow.winSteps * PointerWindow.nChannels
        let n = min(count, steps.count / PointerWindow.nChannels) / PointerWindow.winSteps
        return (0..<n).map { PointerWindow(steps: Array(steps[($0 * per)..<(($0 + 1) * per)]), createdAtMs: createdAtMs) }
    }
}
