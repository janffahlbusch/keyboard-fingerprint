import Foundation
import KFCore

/// What a model was trained on and how well it did on data it had not seen.
public struct ModelInfo: Codable, Equatable, Sendable {
    public var trainedAt = Date()
    public var hours = 0.0
    public var windows = 0
    public var days = 0
    /// Out of 100 strangers, how many it spots.
    public var caught = 0
    /// Wrong alarms a month, from the owner's newest typing. nil: not measured (movement never locks alone).
    public var wrongAlarms: Int?
    public init() {}
}

/// The owner's typing model for one keyboard: how the owner's typing sits in the general model, plus the timing
/// model adapted to the owner. Port of `train_combined` in src/agent_service.py.
public struct PersonalTyping {
    struct Meta: Codable { var topMean, topStd, se, st, w: Double; var k: Int; var owner, others: Bell; var info: ModelInfo }
    var timing: TimingModel
    var profile: [Float]
    var meta: Meta
    public var baseline: Baseline
    public var info: ModelInfo { get { meta.info } set { meta.info = newValue } }

    // Settings found on the BB-MAS dataset for the timing model trained on Aalto only (runs/tune_bbmas_choices.json).
    struct Recipe { var steps: Int, leash: Float, k: Int, w: Double }
    static let little = Recipe(steps: 25, leash: 0.1, k: 10, w: 0.5), plenty = Recipe(steps: 25, leash: 0.001, k: 30, w: 2)
    static let plentyKeys = 1900
    /// Never claim more separation than speed-matched strangers on the same keyboard showed in tests with these
    /// settings (BB-MAS: 15.4% error per 50 keys with little typing, 11.0% with plenty).
    static func distanceCap(_ r: Recipe) -> Double { r.k == little.k ? 2.04 : 2.45 }

    /// Similarity to the owner compared with the most similar other people, and how much better the owner's timing
    /// model explains the keys than the average person's.
    static func parts(_ g: GeneralModels, timing: TimingModel, profile: [Float], k: Int, topMean: Double, topStd: Double,
                      _ w: TypingBatch) -> (sim: [Float], llr: [Float]) {
        let emb = g.typing.embed(w), people = g.cohort.count / 128
        var sim: [Float] = [], llr: [Float] = []
        for i in 0..<w.count {
            let e = emb[(i * 128)..<((i + 1) * 128)]
            func dot(_ o: ArraySlice<Float>) -> Float { zip(e, o).reduce(0) { $0 + $1.0 * $1.1 } }
            let raw = Double(dot(profile[...]))
            let top = Bell(Array((0..<people).map { dot(g.cohort[($0 * 128)..<(($0 + 1) * 128)]) }.sorted().suffix(k)))
            sim.append(Float(0.5 * ((raw - topMean) / (topStd + 1e-6) + (raw - top.mean) / (top.sd + 1e-6))))
        }
        for c in w.chunks(256) {
            let y = TimingModel.targets(c), a = timing.logp(c, y), b = g.timing.logp(c, y)
            for i in 0..<c.count {
                var s: Float = 0, n: Float = 0
                for t in 0..<TypingBatch.T { for j in 0..<2 {
                    let q = (t * c.count + i) * 2 + j
                    if y.mask[q] { s += min(max(a[q] - b[q], -4), 4); n += 1 }
                } }
                llr.append(s / max(n, 1))
            }
        }
        return (sim, llr)
    }
    private static func combine(_ p: (sim: [Float], llr: [Float]), _ m: Meta) -> [Float] {
        zip(p.sim, p.llr).map { Float(Double($0) / m.se + m.w * Double($1) / m.st) }
    }

    public func scores(_ g: GeneralModels, _ w: TypingBatch) -> [Float] {
        Self.combine(Self.parts(g, timing: timing, profile: profile, k: meta.k, topMean: meta.topMean, topStd: meta.topStd, w), meta)
    }
    /// Evidence for the owner (+) or someone else (-), per window.
    public func evidence(_ g: GeneralModels, _ w: TypingBatch) -> [Double] { evidence(scores(g, w)) }
    private func evidence(_ s: [Float]) -> [Double] {
        s.map { Evidence.windowWeight * typingEvidence(Double($0), owner: meta.owner, others: meta.others) }
    }

    private static func calibrate(_ m: inout Meta, own: (sim: [Float], llr: [Float]), other: (sim: [Float], llr: [Float]), cap: Double) {
        func std(_ v: [Float]) -> Double { let b = v.reduce(0) { $0 + Double($1) } / Double(v.count); return (v.reduce(0) { $0 + pow(Double($1) - b, 2) } / Double(v.count)).squareRoot() }
        m.se = std(own.sim + other.sim) + 1e-8; m.st = std(own.llr + other.llr) + 1e-8
        m.owner = Bell(combine(own, m)); m.others = Bell(combine(other, m))
        let widen = max(1, Bell.distance(m.owner, m.others) / cap)
        m.owner.sd *= widen; m.others.sd *= widen
    }

    /// Windows must be oldest first. The newest fifth is not trained on: it calibrates and tests.
    /// Returns nil if there is too little typing or `progress` said stop.
    public static func train(_ g: GeneralModels, _ all: TypingBatch, hours: Double, days: Int, line: Double, hoursPerMonth: Double,
                             progress: (Double) -> Bool = { _ in true }) -> PersonalTyping? {
        let n = all.count, cut = Int(Double(n) * 0.8)
        guard n >= 50, cut + 5 < n - 8 else { return nil }
        let tr = all.pick(Array(0..<cut)), cal = all.pick(Array((cut + 5)..<n))     // 5 windows apart share no keys
        let r = tr.count * 10 >= plentyKeys ? plenty : little
        let e = g.typing.embed(tr)
        var profile = [Float](repeating: 0, count: 128)
        for i in 0..<e.count { profile[i % 128] += e[i] / Float(tr.count) }
        normalizeRows(&profile, dim: 128)
        let people = g.cohort.count / 128
        let top = Bell(Array((0..<people).map { p in (0..<128).reduce(Float(0)) { $0 + g.cohort[p * 128 + $1] * profile[$1] } }.sorted().suffix(r.k)))
        guard progress(0.05), let timing = g.timing.adapted(to: tr, steps: r.steps, leash: r.leash, progress: { progress(0.05 + 0.6 * $0) }) else { return nil }

        var info = ModelInfo(); info.hours = hours; info.windows = n; info.days = days
        var meta = Meta(topMean: top.mean, topStd: top.sd, se: 1, st: 1, w: r.w, k: r.k, owner: Bell(mean: 0, sd: 1), others: Bell(mean: 0, sd: 1), info: info)
        func score(_ w: TypingBatch) -> (sim: [Float], llr: [Float]) { parts(g, timing: timing, profile: profile, k: r.k, topMean: top.mean, topStd: top.sd, w) }
        let own = score(cal)
        guard progress(0.7) else { return nil }
        let other = score(g.others)
        guard progress(0.95) else { return nil }

        // Test honestly: calibrate on the older half and half of the people, test on the rest. Then use everything.
        func rows(_ p: (sim: [Float], llr: [Float]), _ keep: (Int) -> Bool) -> (sim: [Float], llr: [Float]) {
            let k = p.sim.indices.filter(keep); return (k.map { p.sim[$0] }, k.map { p.llr[$0] })
        }
        let half = own.sim.count / 2
        calibrate(&meta, own: rows(own) { $0 < half }, other: rows(other) { g.othersPerson[$0] % 2 == 0 }, cap: distanceCap(r))
        var model = PersonalTyping(timing: timing, profile: profile, meta: meta, baseline: Baseline(tr))
        let test = model.test(g, ownScores: combine(rows(own) { $0 >= half }, meta), otherScores: combine(other, meta), line: line, hoursPerMonth: hoursPerMonth, hoursPerWindow: hours / Double(n))
        calibrate(&meta, own: own, other: other, cap: distanceCap(r))
        meta.info.caught = test.caught; meta.info.wrongAlarms = test.wrongAlarms
        model.meta = meta
        return progress(1) ? model : nil
    }

    /// The same test for a model that already exists, on typing newer than what it learned from.
    public func retest(_ g: GeneralModels, _ all: TypingBatch, hours: Double, line: Double, hoursPerMonth: Double) -> (caught: Int, wrongAlarms: Int) {
        let n = all.count, from = Int(Double(n) * 0.8) + 5, newest = all.pick(Array((from + (n - from) / 2)..<n))
        return test(g, ownScores: scores(g, newest), otherScores: scores(g, g.others), line: line, hoursPerMonth: hoursPerMonth, hoursPerWindow: hours / Double(max(n, 1)))
    }

    private func test(_ g: GeneralModels, ownScores: [Float], otherScores: [Float], line: Double, hoursPerMonth: Double, hoursPerWindow: Double) -> (caught: Int, wrongAlarms: Int) {
        func locks(_ s: [Float]) -> Int {
            var ev = Evidence(), n = 0
            for (i, v) in evidence(s).enumerated() { ev.add(typing: v, at: Double(i)); if ev.shouldLock(line: line) { n += 1; ev.reset() } }
            return n
        }
        let people = Set(g.othersPerson.filter { $0 % 2 == 1 })
        let caught = people.filter { p in locks(otherScores.indices.filter { g.othersPerson[$0] == p }.map { otherScores[$0] }) > 0 }.count
        let tested = Double(ownScores.count) * hoursPerWindow
        return (Int((100 * Double(caught) / Double(max(people.count, 1))).rounded()),
                tested > 0 ? Int((Double(locks(ownScores)) * hoursPerMonth / tested).rounded()) : 0)
    }

    public func encoded() throws -> Data {
        var f = TensorFile()
        timing.write(to: &f, prefix: "own.")
        f.set("profile", profile, shape: [128])
        baseline.write(to: &f)
        f.meta = try JSONEncoder().encode(meta)
        return try f.encoded()
    }
    init(timing: TimingModel, profile: [Float], meta: Meta, baseline: Baseline) { self.timing = timing; self.profile = profile; self.meta = meta; self.baseline = baseline }
    public init(data: Data) throws {
        let f = try TensorFile(data: data)
        self.init(timing: try TimingModel(f, prefix: "own."), profile: try f.values("profile"),
                  meta: try JSONDecoder().decode(Meta.self, from: f.meta ?? Data()), baseline: try Baseline(f))
    }
}

/// The owner's movement model for one device: a small network on top of the general one.
public struct PersonalPointer {
    struct Meta: Codable { var owner, others: Bell; var weight: Double; var ownWindows: Int; var info: ModelInfo }
    var head: PointerHead
    var meta: Meta
    public var info: ModelInfo { meta.info }

    static func speed(_ w: [Float]) -> Float {
        let s = stride(from: 0, to: w.count, by: 5).map { hypotf(w[$0], w[$0 + 1]) }.filter { $0 > 0.5 }.sorted()
        return s.isEmpty ? 1 : s[s.count / 2]
    }

    /// windows: (n, 150, 5) flat, oldest first.
    public static func train(_ g: GeneralModels, _ windows: [Float], days: Int, progress: (Double) -> Bool = { _ in true }) -> PersonalPointer? {
        let per = PointerWindow.winSteps * 5, n = windows.count / per
        guard n >= Goals.minPointerWindows else { return nil }
        let own = g.pointer.embed(windows), others = g.pointerOthers(speed: speed(windows)), cut = Int(Double(n) * 0.8)
        guard progress(0.3) else { return nil }
        // Every fifth person is kept back to calibrate and test.
        func pick(_ keep: (Int) -> Bool) -> (emb: [Float], person: [Int]) {
            let r = g.pointerPerson.indices.filter { keep(g.pointerPerson[$0]) }
            return (r.flatMap { others[($0 * 128)..<(($0 + 1) * 128)] }, r.map { g.pointerPerson[$0] })
        }
        let learn = pick { $0 % 5 != 0 }, held = pick { $0 % 5 == 0 }
        guard let head = PointerHead.train(owner: Array(own[0..<(cut * 128)]), others: learn.emb, progress: { progress(0.3 + 0.65 * $0) }) else { return nil }
        let a = head.score(Array(own[(cut * 128)...])), b = head.score(held.emb)
        // How much 10 windows (30 seconds) together say compared with one: neighbours say nearly the same.
        func tens(_ v: [Float]) -> [Float] { stride(from: 0, through: v.count - 10, by: 10).map { v[$0..<($0 + 10)].reduce(0, +) / 10 } }
        let a10 = tens(a), b10 = Set(held.person).sorted().flatMap { p in tens(held.person.indices.filter { held.person[$0] == p }.map { b[$0] }) }
        let d1 = Bell.distance(Bell(a), Bell(b)), d10 = a10.count >= 3 ? Bell.distance(Bell(a10), Bell(b10)) : d1 * 10.0.squareRoot()
        let weight = min(max(pow(d10 / max(d1, 1e-3), 2), 1), 10) / 10
        var info = ModelInfo(); info.windows = n; info.hours = Double(n) / 1200; info.days = days
        info.caught = Int((100 * (1 - equalError(a10.count >= 3 ? a10 : a, a10.count >= 3 ? b10 : b))).rounded())
        return progress(1) ? PersonalPointer(head: head, meta: Meta(owner: Bell(a), others: Bell(b), weight: weight, ownWindows: a.count, info: info)) : nil
    }

    /// Evidence for the owner (+) per 3 seconds of movement. Careful on purpose: public datasets are far easier to
    /// tell apart than two people on one Mac, so it assumes a much smaller distance than it measured.
    public func evidence(_ g: GeneralModels, _ windows: [Float]) -> [Double] {
        let prior = max(abs(meta.owner.mean - meta.others.mean) / 4, meta.owner.sd), k = 100.0, n = Double(meta.ownWindows)
        let sd = ((n * meta.owner.sd * meta.owner.sd + k * prior * prior) / (n + k)).squareRoot(), clip = info.hours >= 0.5 ? 3.0 : 1.5, d = 1.2
        return head.score(g.pointer.embed(windows)).map { min(max(meta.weight * (d * (Double($0) - meta.owner.mean) / sd + 0.5 * d * d), -clip), clip) }
    }

    /// Share of mistakes when both kinds of mistake are equally frequent.
    static func equalError(_ own: [Float], _ others: [Float]) -> Double {
        guard !own.isEmpty, !others.isEmpty else { return 0.5 }
        var best = (gap: 2.0, eer: 0.5)
        for t in own + others {
            let miss = Double(own.filter { $0 < t }.count) / Double(own.count), pass = Double(others.filter { $0 >= t }.count) / Double(others.count)
            if abs(miss - pass) < best.gap { best = (abs(miss - pass), (miss + pass) / 2) }
        }
        return best.eer
    }

    public func encoded() throws -> Data {
        var f = TensorFile()
        for (k, v) in head.p { f.set("head." + k, v, shape: [v.count]) }
        f.meta = try JSONEncoder().encode(meta)
        return try f.encoded()
    }
    init(head: PointerHead, meta: Meta) { self.head = head; self.meta = meta }
    public init(data: Data) throws {
        let f = try TensorFile(data: data)
        var p = Params()
        for k in ["w1", "b1", "w2", "b2"] { p[k] = try f.values("head." + k) }
        self.init(head: PointerHead(params: p), meta: try JSONDecoder().decode(Meta.self, from: f.meta ?? Data()))
    }
}
