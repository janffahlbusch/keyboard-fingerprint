import Foundation
import Testing
import KFCore
@testable import KFFeatures

// Parity with the Python research code: fixtures written by app/fixtures/make_fixtures.py.

let tolerance: Float = 1e-5

func fixtureURL(_ name: String, file: String = #filePath) -> URL {
    URL(fileURLWithPath: file)
        .deletingLastPathComponent()   // KFFeaturesTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // app
        .appendingPathComponent("fixtures")
        .appendingPathComponent(name)
}

struct KeystrokeCase: Decodable {
    let name: String
    let seqLen: Int
    let press: [Double]
    let release: [Double]
    let codes: [Int]
    let times: [Float]
    let keys: [Int]
    let length: Int
}

struct PointerCase: Decodable {
    let name: String
    let t: [Double]
    let x: [Double]
    let y: [Double]
    let held: [Double]
    let press: [Double]
    let steps: [Float]
    let count: Int
    let windowCount: Int

    var events: [PointerEvent] {
        (0..<t.count).map { PointerEvent(timestampMs: t[$0], x: x[$0], y: y[$0], held: held[$0] > 0, press: press[$0] > 0) }
    }
}

func load<T: Decodable>(_ name: String, as: T.Type) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(contentsOf: fixtureURL(name)))
}

func maxAbsDiff(_ a: [Float], _ b: [Float]) -> Float {
    zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) }
}

@Suite struct KeystrokeParity {
    @Test func allFixtureCases() throws {
        let cases = try load("keystrokes_cases.json", as: [KeystrokeCase].self)
        #expect(cases.count >= 15)
        var worst: Float = 0
        for c in cases {
            let strokes = (0..<c.press.count).map { Keystroke(pressMs: c.press[$0], releaseMs: c.release[$0], jsKeyCode: c.codes[$0]) }
            let w = KeystrokeFeatures.sequenceFeatures(strokes, seqLen: c.seqLen)
            #expect(w.length == c.length, "\(c.name): length")
            #expect(w.keys == c.keys, "\(c.name): keys")
            #expect(w.times.count == c.times.count, "\(c.name): times count")
            let d = maxAbsDiff(w.times, c.times)
            worst = max(worst, d)
            #expect(d <= tolerance, "\(c.name): max abs diff \(d)")
        }
        print("keystroke parity: \(cases.count) cases, max abs error \(worst)")
    }

    @Test func keyIndex() {
        #expect(KeystrokeFeatures.keyIndex(forJSKeyCode: 0) == 1)
        #expect(KeystrokeFeatures.keyIndex(forJSKeyCode: 255) == 256)
        #expect(KeystrokeFeatures.keyIndex(forJSKeyCode: 256) == 257)
        #expect(KeystrokeFeatures.keyIndex(forJSKeyCode: -1) == 257)
        #expect(KeystrokeFeatures.keyIndex(forJSKeyCode: 300) == 257)
    }
}

@Suite struct PointerParity {
    @Test func allFixtureCases() throws {
        let cases = try load("pointer_cases.json", as: [PointerCase].self)
        #expect(cases.count >= 10)
        var worst: Float = 0
        for c in cases {
            let (steps, count) = PointerFeatures.eventsToSteps(c.events)
            #expect(count == c.count, "\(c.name): step count \(count) vs \(c.count)")
            #expect(steps.count == c.steps.count, "\(c.name): steps length")
            let d = maxAbsDiff(steps, c.steps)
            worst = max(worst, d)
            #expect(d <= tolerance, "\(c.name): max abs diff \(d)")
            let windows = PointerFeatures.stepsToWindows(steps: steps, count: count)
            #expect(windows.count == c.windowCount, "\(c.name): windows")
            for (i, w) in windows.enumerated() {
                #expect(w.steps.count == PointerWindow.winSteps * PointerWindow.nChannels)
                let per = PointerWindow.winSteps * PointerWindow.nChannels
                #expect(Array(c.steps[(i * per)..<((i + 1) * per)]) == w.steps || maxAbsDiff(w.steps, Array(c.steps[(i * per)..<((i + 1) * per)])) <= tolerance)
            }
        }
        print("pointer parity: \(cases.count) cases, max abs error \(worst)")
    }

    /// The live windower must give the offline result for every fixture stream (time-ordered cases).
    @Test func liveWindowerMatchesFixtures() throws {
        let cases = try load("pointer_cases.json", as: [PointerCase].self)
        for c in cases where c.t == c.t.sorted() {
            let live = PointerWindower()
            var windows: [PointerWindow] = []
            for e in c.events { windows += live.add(e) }
            windows += live.flush(nowMs: (c.t.last ?? 0) + 5_000)
            #expect(windows.count == c.windowCount, "\(c.name): live windows \(windows.count) vs \(c.windowCount)")
            let per = PointerWindow.winSteps * PointerWindow.nChannels
            for (i, w) in windows.enumerated() where (i + 1) * per <= c.steps.count {
                let d = maxAbsDiff(w.steps, Array(c.steps[(i * per)..<((i + 1) * per)]))
                #expect(d <= tolerance, "\(c.name) window \(i): \(d)")
            }
        }
    }
}
