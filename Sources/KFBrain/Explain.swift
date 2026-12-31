import Foundation
import KFCore

/// Simple averages of how the owner types, only used to explain a decision. The models decide, this shows.
public struct Baseline: Equatable {
    public struct Range: Codable, Equatable, Sendable {
        public var low: Double, high: Double
        public init(low: Double, high: Double) { self.low = low; self.high = high }
    }
    struct Meta: Codable, Equatable { var hold, gap: Double; var holdRange, gapRange: Range; var holdSpread, gapSpread: Double }
    var holdByKey: [Float]             // 258, seconds, 0 = never seen often enough
    var gapByPair: [Int: Float]        // previous * 258 + key -> seconds
    var meta: Meta
    public var holdRange: Range { meta.holdRange }
    public var gapRange: Range { meta.gapRange }

    static func median(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }
    /// Hold times and gaps of one window: (seconds held, wait since the key before, 0 = none or a long pause).
    static func strokes(_ w: TypingBatch, _ i: Int) -> [(key: Int, hold: Double, gap: Double)] {
        (0..<w.lengths[i]).map { t in
            let g = t > 0 ? Double(w.times[(i * 50 + t - 1) * 4 + 1]) : 0
            return (w.keys[i * 50 + t], Double(w.times[(i * 50 + t) * 4]), g > 0 && g < 0.99 ? g : 0)
        }
    }

    init(_ w: TypingBatch) {
        var holds = [Int: [Double]](), gaps = [Int: [Double]](), wh: [Double] = [], wg: [Double] = []
        for i in 0..<w.count {
            let s = Self.strokes(w, i)
            wh.append(Self.median(s.map(\.hold).filter { $0 > 0 })); wg.append(Self.median(s.map(\.gap).filter { $0 > 0 }))
            guard i % 5 == 0 else { continue }                  // windows overlap: every fifth shows each key once
            for t in s.indices {
                if s[t].hold > 0 { holds[s[t].key, default: []].append(s[t].hold) }
                if t > 0, s[t].gap > 0 { gaps[s[t - 1].key * 258 + s[t].key, default: []].append(s[t].gap) }
            }
        }
        holdByKey = (0..<258).map { k in (holds[k]?.count ?? 0) >= 3 ? Float(Self.median(holds[k]!)) : 0 }
        gapByPair = gaps.filter { $0.value.count >= 3 }.mapValues { Float(Self.median($0)) }
        func range(_ v: [Double]) -> Range { let s = v.sorted(); return s.isEmpty ? Range(low: 0, high: 0) : Range(low: s[s.count / 10], high: s[min(s.count - 1, s.count * 9 / 10)]) }
        let allH = holds.values.flatMap { $0 }, allG = gaps.values.flatMap { $0 }
        meta = Meta(hold: Self.median(allH), gap: Self.median(allG), holdRange: range(wh), gapRange: range(wg), holdSpread: 0.3, gapSpread: 0.4)
        func spread(_ pairs: [(Double, Double)]) -> Double { max(0.15, Self.median(pairs.map { abs(log($0.0 / $0.1)) }) * 1.4826) }
        meta.holdSpread = spread(holds.flatMap { k, v in v.map { ($0, usualHold(k)) } })
        meta.gapSpread = spread(gaps.flatMap { k, v in v.map { ($0, usualGap(k / 258, k % 258)) } })
    }

    func usualHold(_ key: Int) -> Double { let v = Double(holdByKey[key]); return v > 0 ? v : max(meta.hold, 0.02) }
    func usualGap(_ a: Int, _ b: Int) -> Double { gapByPair[a * 258 + b].map(Double.init) ?? max(meta.gap, 0.02) }

    func write(to f: inout TensorFile) {
        f.set("base.hold", holdByKey, shape: [258])
        let k = gapByPair.keys.sorted()
        f.set("base.pairs", k.map { Double($0) }); f.set("base.gaps", k.map { Double(gapByPair[$0]!) })
        f.set("base.meta", [meta.hold, meta.gap, meta.holdRange.low, meta.holdRange.high, meta.gapRange.low, meta.gapRange.high, meta.holdSpread, meta.gapSpread])
    }
    init(_ f: TensorFile) throws {
        holdByKey = try f.values("base.hold")
        guard let k = f.doubles["base.pairs"], let g = f.doubles["base.gaps"], let m = f.doubles["base.meta"], m.count == 8, k.count == g.count else { throw TensorFile.Problem.missing("base") }
        gapByPair = Dictionary(uniqueKeysWithValues: zip(k.map { Int($0) }, g.map { Float($0) }))
        meta = Meta(hold: m[0], gap: m[1], holdRange: Range(low: m[2], high: m[3]), gapRange: Range(low: m[4], high: m[5]), holdSpread: m[6], gapSpread: m[7])
    }
}

/// What the "See why" page shows. No key codes and no letters, only rhythm.
public struct Explanation: Codable, Equatable, Sendable {
    public struct Key: Codable, Equatable, Sendable { public var gap: Double, hold: Double, odd: Bool
        public init(gap: Double, hold: Double, odd: Bool) { self.gap = gap; self.hold = hold; self.odd = odd } }
    public struct Point: Codable, Equatable, Sendable { public var x: Double, y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y } }
    public var typed: [Key] = [], usual: [Key] = []
    public var hold = 0.0, gap = 0.0
    public var holdRange = Baseline.Range(low: 0, high: 0), gapRange = Baseline.Range(low: 0, high: 0)
    public var path: [Point] = [], usualPath: [Point] = []
    /// Movement judged on its own: true = like the owner, nil = nothing to say.
    public var movedLikeOwner: Bool?
    /// The doubt after every 10 keys, and the line it was measured against.
    public var doubt: [Double] = [], line = 0.0

    public init() {}

    public enum Shift: Sendable { case usual, more, muchMore, less }
    static func shift(_ v: Double, _ r: Baseline.Range) -> Shift { v > r.high * 1.4 ? .muchMore : v > r.high ? .more : v < r.low ? .less : .usual }
    public var holdShift: Shift { Self.shift(hold, holdRange) }
    public var gapShift: Shift { Self.shift(gap, gapRange) }

    /// One line for the list. Honest when the simple numbers show nothing although the models did.
    public var headline: String {
        switch (holdShift, gapShift) {
        case (_, .muchMore): return "You typed much slower than usual"
        case (.more, .more), (.muchMore, .more): return "Keys held longer and longer waits"
        case (_, .more): return "Longer waits between keys"
        case (.more, _), (.muchMore, _): return "Keys were held longer"
        case (_, .less): return "Faster than usual"
        case (.less, _): return "Keys were held shorter"
        case (.usual, .usual): return "The rhythm was different"
        }
    }

    public mutating func fill(from w: KeystrokeWindow, _ b: Baseline) {
        let s = Baseline.strokes(TypingBatch([w]), 0).suffix(32)
        typed = []; usual = []
        var before: Int?
        for k in s {
            let h = b.usualHold(k.key), g = k.gap > 0 ? b.usualGap(before ?? k.key, k.key) : 0
            let odd = (k.hold > 0 && abs(log(k.hold / h)) > 2 * b.meta.holdSpread) || (k.gap > 0 && abs(log(k.gap / g)) > 2 * b.meta.gapSpread)
            typed.append(Key(gap: k.gap > 0 ? k.gap : 0.5, hold: k.hold, odd: odd)); usual.append(Key(gap: k.gap > 0 ? g : 0.5, hold: h, odd: false))
            before = k.key
        }
        let all = Baseline.strokes(TypingBatch([w]), 0)
        hold = Baseline.median(all.map(\.hold).filter { $0 > 0 }); gap = Baseline.median(all.map(\.gap).filter { $0 > 0 })
        holdRange = b.holdRange; gapRange = b.gapRange
    }

    /// The path of one window of movement, longest stretch without a pause.
    public static func path(_ steps: [Float]) -> [Point] {
        var best: [Point] = [], cur = [Point(x: 0, y: 0)], still = 0
        for i in stride(from: 0, to: steps.count, by: 5) {
            let dx = Double(steps[i]), dy = Double(steps[i + 1])
            still = hypot(dx, dy) < 0.3 ? still + 1 : 0
            if steps[i + 4] > 0 || still > 6 { if cur.count > best.count { best = cur }; cur = [Point(x: 0, y: 0)]; continue }
            if still == 0 { cur.append(Point(x: cur.last!.x + dx, y: cur.last!.y + dy)) }
        }
        return cur.count > best.count ? cur : best
    }
}
