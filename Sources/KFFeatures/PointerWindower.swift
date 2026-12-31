import Foundation
import KFCore

/// Live pointer windowing that produces exactly the steps the offline `PointerFeatures.eventsToSteps`
/// would produce for the same (time-ordered) stream.
///
/// The open segment is resampled incrementally: grid point i is final once an event later than grid
/// point i + 1 has arrived (interpolation, held state and press marks can no longer change), so only
/// the few events around the next grid point are kept. A pause > idleMs closes the segment (its tail is
/// emitted; a segment shorter than 60 ms is dropped). Complete 150-step windows are emitted; leftover
/// steps carry over to the next window. Memory stays bounded for any stream length.
///
/// Events must arrive in time order; an event older than the previous one is treated as happening at
/// the previous one's time (the offline function would sort instead).
public final class PointerWindower {
    private typealias PF = PointerFeatures

    // open segment
    private var ts: [Double] = []
    private var xs: [Double] = []
    private var ys: [Double] = []
    private var held: [Bool] = []
    private var segStart: Double = 0
    private var delta: Double = 0
    private var nextIndex = 0
    private var prevX = 0.0, prevY = 0.0
    private var kept = false
    private var pressMarks = Set<Int>()
    private var lastT: Double?

    // finished steps not yet in a window
    private var pending: [Float] = []

    public init() {}

    public func add(_ e: PointerEvent) -> [PointerWindow] {
        let t = max(e.timestampMs, lastT ?? e.timestampMs)
        if let last = lastT, t - last > PF.idleMs {
            closeSegment()
        }
        if ts.isEmpty {
            segStart = t
            delta = (t + PF.stepMs) - t
            nextIndex = 0
            kept = false
            pressMarks.removeAll()
        }
        ts.append(t); xs.append(e.x); ys.append(e.y); held.append(e.held)
        lastT = t
        if e.press {
            pressMarks.insert(Int(((t - segStart) / PF.stepMs).rounded(.up)))
        }
        if !kept, t - segStart >= PF.stepMs * Double(PF.minSegSteps) { kept = true }
        if kept {
            // emit grid points that can no longer change
            while t > PF.gridValue(nextIndex + 1, start: segStart, delta: delta) {
                emitStep(nextIndex, isLast: false)
            }
            trim()
        }
        return cutWindows(createdAtMs: e.timestampMs)
    }

    /// Close the open segment if the pointer has been idle longer than idleMs (call from a timer).
    public func flush(nowMs: Millis) -> [PointerWindow] {
        guard let last = lastT, nowMs - last > PF.idleMs, !ts.isEmpty else { return [] }
        closeSegment()
        return cutWindows(createdAtMs: nowMs)
    }

    public func reset() {
        clearSegment()
        lastT = nil
        pending.removeAll()
    }

    /// Steps buffered towards the next window (for diagnostics).
    public var pendingSteps: Int { pending.count / PointerWindow.nChannels }

    // MARK: - internals

    private func closeSegment() {
        if kept, let tl = ts.last {
            let count = PF.arangeCount(start: segStart, stop: tl + 1e-6)
            while nextIndex < count {
                emitStep(nextIndex, isLast: nextIndex == count - 1)
            }
        }
        clearSegment()
    }

    private func clearSegment() {
        ts.removeAll(keepingCapacity: true); xs.removeAll(keepingCapacity: true)
        ys.removeAll(keepingCapacity: true); held.removeAll(keepingCapacity: true)
        pressMarks.removeAll()
        nextIndex = 0
        kept = false
    }

    private func emitStep(_ i: Int, isLast: Bool) {
        let g = PF.gridValue(i, start: segStart, delta: delta)
        let j = PF.lastAtOrBefore(ts, g)
        let gx = PF.interp(g, ts, xs, j: j), gy = PF.interp(g, ts, ys, j: j)
        let h = held[min(max(j, 0), ts.count - 1)]
        var p = pressMarks.remove(i) != nil
        if isLast {
            // presses past the last grid point are clipped onto it
            if pressMarks.contains(where: { $0 >= i }) { p = true }
            pressMarks.removeAll()
        }
        let first = i == 0
        pending.append(contentsOf: [first ? 0 : Float(gx - prevX), first ? 0 : Float(gy - prevY),
                                    h ? 1 : 0, p ? 1 : 0, first ? 1 : 0])
        prevX = gx; prevY = gy
        nextIndex = i + 1
    }

    /// Drop events that no later grid point can need (keep the last one at or before the next grid point).
    private func trim() {
        let g = PF.gridValue(nextIndex, start: segStart, delta: delta)
        let j = PF.lastAtOrBefore(ts, g)
        if j > 0 {
            ts.removeFirst(j); xs.removeFirst(j); ys.removeFirst(j); held.removeFirst(j)
        }
        // marks for already-emitted steps cannot apply any more
        if pressMarks.contains(where: { $0 < nextIndex }) {
            pressMarks = pressMarks.filter { $0 >= nextIndex }
        }
    }

    private func cutWindows(createdAtMs: Millis) -> [PointerWindow] {
        let per = PointerWindow.winSteps * PointerWindow.nChannels
        guard pending.count >= per else { return [] }
        var windows: [PointerWindow] = []
        var start = 0
        while pending.count - start >= per {
            windows.append(PointerWindow(steps: Array(pending[start..<(start + per)]), createdAtMs: createdAtMs))
            start += per
        }
        pending.removeFirst(start)
        return windows
    }
}
