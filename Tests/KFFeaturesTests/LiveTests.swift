import Foundation
import Testing
import KFCore
@testable import KFFeatures

// MARK: - KeyCodeMap (pure variant)

@Suite struct KeyCodeMapTests {
    func code(_ mac: UInt16, _ ch: String?) -> Int { KeyCodeMap.jsKeyCode(forMacKeyCode: mac, character: ch) }

    @Test func lettersAndDigits() {
        #expect(code(0, "a") == 65)
        #expect(code(6, "z") == 90)     // German layout: kVK_ANSI_Y produces z
        #expect(code(16, "y") == 89)
        #expect(code(0, "A") == 65)
        #expect(code(29, "0") == 48)
        #expect(code(25, "9") == 57)
    }

    @Test func punctuation() {
        #expect(code(43, ",") == 188)
        #expect(code(47, ".") == 190)
        #expect(code(27, "-") == 189)
        #expect(code(24, "=") == 187)
        #expect(code(44, "/") == 191)
        #expect(code(41, ";") == 186)
        #expect(code(39, "'") == 222)
        #expect(code(33, "[") == 219)
        #expect(code(30, "]") == 221)
        #expect(code(42, "\\") == 220)
        #expect(code(50, "`") == 192)
    }

    @Test func germanKeys() {
        #expect(code(41, "ö") == 192)
        #expect(code(39, "ä") == 222)
        #expect(code(33, "ü") == 186)
        #expect(code(27, "ß") == 219)
        #expect(code(30, "+") == 256)   // "plus" is not in demo.py's SPECIAL table
        #expect(code(42, "#") == 256)
    }

    @Test func fixedKeysIgnoreCharacter() {
        let fixed: [(UInt16, Int)] = [(49, 32), (36, 13), (76, 13), (51, 8), (48, 9), (53, 27), (57, 20),
                                      (56, 16), (60, 16), (59, 17), (62, 17), (58, 18), (61, 18), (55, 91),
                                      (54, 91), (123, 37), (124, 39), (125, 40), (126, 38), (117, 46)]
        for (mac, js) in fixed {
            #expect(code(mac, nil) == js)
            #expect(code(mac, "x") == js)
        }
    }

    @Test func unknown() {
        #expect(code(0, nil) == 256)
        #expect(code(0, "") == 256)
        #expect(code(0, "ab") == 256)
        #expect(code(0, "é") == 256)
        #expect(code(0, "\u{10}") == 256)
        #expect(code(200, nil) == 256)
    }

    @Test func liveLayoutMapsFixedKeysAndStaysInRange() {
        #expect(KeyCodeMap.jsKeyCode(forMacKeyCode: 49) == 32)
        for mac: UInt16 in 0..<128 {
            let js = KeyCodeMap.jsKeyCode(forMacKeyCode: mac)
            #expect((0...256).contains(js))
        }
    }
}

// MARK: - KeystrokeAssembler

@Suite struct AssemblerTests {
    func down(_ c: UInt16, _ t: Double, repeat r: Bool = false, mod: Bool = false) -> RawKeyEvent {
        RawKeyEvent(macKeyCode: c, phase: .down, timestampMs: t, isRepeat: r, isModifier: mod)
    }
    func up(_ c: UInt16, _ t: Double, mod: Bool = false) -> RawKeyEvent {
        RawKeyEvent(macKeyCode: c, phase: .up, timestampMs: t, isModifier: mod)
    }

    @Test func repeatIgnored() {
        let a = KeystrokeAssembler(keyMapper: { Int($0) + 1000 })
        #expect(a.handle(down(0, 100)) == nil)
        #expect(a.handle(down(0, 600, repeat: true)) == nil)
        #expect(a.handle(down(0, 650)) == nil)         // second down without up
        #expect(a.handle(up(0, 700)) == Keystroke(pressMs: 100, releaseMs: 700, jsKeyCode: 1000))
    }

    @Test func rolloverEmitsOnReleaseKeepsPressTimes() {
        let a = KeystrokeAssembler(keyMapper: { Int($0) })
        var out: [Keystroke] = []
        for e in [down(1, 0), down(2, 50), up(1, 90), down(3, 100), up(3, 130), up(2, 160)] {
            if let k = a.handle(e) { out.append(k) }
        }
        #expect(out == [Keystroke(pressMs: 0, releaseMs: 90, jsKeyCode: 1),
                        Keystroke(pressMs: 100, releaseMs: 130, jsKeyCode: 3),
                        Keystroke(pressMs: 50, releaseMs: 160, jsKeyCode: 2)])
        // the features sort by press, so the window is in typing order
        let w = KeystrokeFeatures.sequenceFeatures(out)
        #expect(Array(w.keys.prefix(3)) == [2, 3, 4])
    }

    @Test func releaseWithoutPressDropped() {
        let a = KeystrokeAssembler(keyMapper: { _ in 65 })
        #expect(a.handle(up(5, 10)) == nil)
        #expect(a.handle(down(5, 20)) == nil)
        #expect(a.handle(up(5, 30)) != nil)
        #expect(a.handle(up(5, 40)) == nil)
    }

    @Test func modifiersCount() {
        let a = KeystrokeAssembler(keyMapper: { _ in 16 })
        #expect(a.handle(down(56, 0, mod: true)) == nil)
        #expect(a.handle(up(56, 300, mod: true))?.jsKeyCode == 16)
    }

    @Test func staleDownsDropped() {
        let a = KeystrokeAssembler(keyMapper: { _ in 65 })
        _ = a.handle(down(7, 0))
        _ = a.handle(down(8, 5_500))      // purges key 7 (down for > 5 s)
        #expect(a.handle(up(7, 5_600)) == nil)
        #expect(a.handle(up(8, 5_650)) != nil)
        _ = a.handle(down(9, 0))
        a.reset()
        #expect(a.handle(up(9, 10)) == nil)
    }
}

// MARK: - KeystrokeWindower

@Suite struct WindowerTests {
    func stroke(_ i: Int, start: Double = 0, gap: Double = 150) -> Keystroke {
        let p = start + Double(i) * gap
        return Keystroke(pressMs: p, releaseMs: p + 80, jsKeyCode: 65 + i % 26)
    }

    @Test func minKeystrokesThenStride() {
        let w = KeystrokeWindower()
        var emittedAt: [Int] = []
        for i in 0..<75 {
            if let win = w.add(stroke(i)) {
                emittedAt.append(i + 1)
                #expect(win.length == min(i + 1, 50))
                #expect(win.createdAtMs == stroke(i).releaseMs)
            }
        }
        #expect(emittedAt == [20, 30, 40, 50, 60, 70])
        #expect(w.bufferedCount == 50)
    }

    @Test func windowIsLastFiftyKeystrokes() {
        let w = KeystrokeWindower()
        var last: KeystrokeWindow?
        let strokes = (0..<60).map { stroke($0) }
        for s in strokes { if let win = w.add(s) { last = win } }
        #expect(last == KeystrokeFeatures.sequenceFeatures(Array(strokes.suffix(50)), createdAtMs: strokes[59].releaseMs))
    }

    @Test func idleResetStartsNewBurst() {
        let w = KeystrokeWindower(windowSize: 50, stride: 10, minKeystrokes: 20, resetAfterIdleMs: 30_000)
        for i in 0..<15 { #expect(w.add(stroke(i)) == nil) }
        #expect(w.bufferedCount == 15)
        // 40 s pause
        var emitted = 0
        for i in 0..<19 { if w.add(stroke(i, start: 100_000)) != nil { emitted += 1 } }
        #expect(emitted == 0)
        #expect(w.bufferedCount == 19)
        #expect(w.add(stroke(19, start: 100_000))?.length == 20)
        w.reset()
        #expect(w.bufferedCount == 0)
    }
}

// MARK: - PointerWindower

@Suite struct PointerWindowerTests {
    /// Deterministic pseudo-random stream (xorshift), timestamps strictly increasing.
    func stream(seconds: Double, hz: Double, start: Double, seed: UInt64, pauses: Bool) -> [PointerEvent] {
        var s = seed
        func rnd() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 1_000_000) / 1_000_000 }
        var out: [PointerEvent] = []
        var t = start, x = 400.0, y = 300.0, ang = 0.0, down = false
        var k = 0
        while t - start < seconds * 1000 {
            ang += (rnd() - 0.5) * 0.6
            let step = 5 * (0.3 + rnd())
            x += step * cos(ang); y += step * sin(ang)
            let press = k % 97 == 50
            if press { down = true } else if k % 97 == 80 { down = false }
            out.append(PointerEvent(timestampMs: t, x: x, y: y, held: down, press: press))
            t += 1000 / hz * (0.8 + 0.4 * rnd())
            if pauses && k % 700 == 699 { t += 1500 + 2000 * rnd() }
            k += 1
        }
        return out
    }

    func check(_ events: [PointerEvent]) {
        let (steps, count) = PointerFeatures.eventsToSteps(events)
        let offline = PointerFeatures.stepsToWindows(steps: steps, count: count)
        let live = PointerWindower()
        var got: [PointerWindow] = []
        var maxPending = 0
        for e in events {
            got += live.add(e)
            maxPending = max(maxPending, live.pendingSteps)
        }
        got += live.flush(nowMs: events.last!.timestampMs + 2_000)
        #expect(got.count == offline.count)
        #expect(got.count > 10)
        for (a, b) in zip(got, offline) {
            #expect(maxAbsDiff(a.steps, b.steps) <= tolerance)
        }
        #expect(maxPending < PointerWindow.winSteps)
    }

    @Test func longContinuousStream60Hz() {
        check(stream(seconds: 60, hz: 60, start: 12_345.678, seed: 42, pauses: false))
    }

    @Test func longStreamWithPausesAt100HzLargeClock() {
        check(stream(seconds: 90, hz: 100, start: 3.6e8 + 0.137, seed: 7, pauses: true))
    }

    @Test func windowsArriveWhileStillMoving() {
        let events = stream(seconds: 10, hz: 60, start: 0, seed: 3, pauses: false)
        let live = PointerWindower()
        var firstWindowAt: Double?
        for e in events where firstWindowAt == nil {
            if !live.add(e).isEmpty { firstWindowAt = e.timestampMs }
        }
        #expect(firstWindowAt != nil)
        #expect((firstWindowAt ?? .infinity) < 3_100)   // 150 steps of 20 ms, no waiting for a pause
    }

    @Test func tinySegmentDroppedAndResetClears() {
        let live = PointerWindower()
        _ = live.add(PointerEvent(timestampMs: 0, x: 0, y: 0, held: false, press: false))
        _ = live.add(PointerEvent(timestampMs: 30, x: 3, y: 0, held: false, press: false))
        _ = live.flush(nowMs: 5_000)
        #expect(live.pendingSteps == 0)
        _ = live.add(PointerEvent(timestampMs: 6_000, x: 0, y: 0, held: false, press: false))
        _ = live.add(PointerEvent(timestampMs: 6_100, x: 3, y: 0, held: false, press: false))
        #expect(live.pendingSteps > 0)
        live.reset()
        #expect(live.pendingSteps == 0)
    }
}

@Suite struct KeyCodeMapMainThreadTests {
    /// On the main thread the current layout is read; on any Latin layout kVK_ANSI_A..kVK_ANSI_X
    /// (codes 0...7) produce letters, so they must map to A...Z.
    @MainActor @Test func currentLayoutLetters() {
        KeyCodeMap.refreshLayout()
        let letters = (0..<8).map { KeyCodeMap.jsKeyCode(forMacKeyCode: UInt16($0)) }
        #expect(letters.allSatisfy { (65...90).contains($0) || $0 == 256 })
        #expect(letters.contains { (65...90).contains($0) })
    }
}
