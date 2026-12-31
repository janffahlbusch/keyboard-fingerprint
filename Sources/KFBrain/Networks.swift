import Accelerate
import Foundation
import KFCore

/// The typing windows the models read: many windows in flat arrays.
public struct TypingBatch: Sendable {
    public var times: [Float]      // (n, 50, 4)
    public var keys: [Int]         // (n, 50)
    public var lengths: [Int]
    public var count: Int { lengths.count }
    public static let T = KeystrokeWindow.seqLen

    public init(times: [Float] = [], keys: [Int] = [], lengths: [Int] = []) { self.times = times; self.keys = keys; self.lengths = lengths }
    public init(_ windows: [KeystrokeWindow]) {
        self.init(times: windows.flatMap(\.times), keys: windows.flatMap(\.keys), lengths: windows.map(\.length))
    }
    public func pick(_ rows: [Int]) -> TypingBatch {
        var out = TypingBatch()
        out.times.reserveCapacity(rows.count * 200); out.keys.reserveCapacity(rows.count * 50)
        for r in rows {
            out.times += times[(r * 200)..<((r + 1) * 200)]; out.keys += keys[(r * 50)..<((r + 1) * 50)]; out.lengths.append(lengths[r])
        }
        return out
    }
    func chunks(_ size: Int) -> [TypingBatch] {
        stride(from: 0, to: count, by: size).map { pick(Array($0..<min($0 + size, count))) }
    }
}

/// General typing model: a window of 50 keys -> 128 numbers of length 1. Similar typing, similar numbers.
public struct TypingEncoder {
    let p: Params
    static let H = 128, E = 16
    init(_ f: TensorFile) throws {
        var p = Params()
        for (k, v) in f.floats where k.hasPrefix("typing.") { p[String(k.dropFirst(7))] = v.values }
        self.p = p
        _ = try f.tensor("typing.lstm.weight_ih_l1")
    }

    public func embed(_ batch: TypingBatch) -> [Float] { batch.chunks(256).flatMap(embedChunk) }

    private func embedChunk(_ w: TypingBatch) -> [Float] {
        let B = w.count, T = TypingBatch.T, I = 4 + Self.E, H = Self.H
        let mean = p["time_mean"]!, std = p["time_std"]!, emb = p["key_emb.weight"]!
        var x = [Float](repeating: 0, count: B * T * I)
        for b in 0..<B { for t in 0..<T {
            let o = (b * T + t) * I
            if t < w.lengths[b] { for j in 0..<4 { x[o + j] = (w.times[(b * T + t) * 4 + j] - mean[j]) / std[j] } }
            let k = w.keys[b * T + t]
            for j in 0..<Self.E { x[o + 4 + j] = emb[k * Self.E + j] }
        } }
        for l in 0..<2 {
            x = lstmForward(x, batch: B, steps: T, inputs: l == 0 ? I : H, hidden: H, ih: p["lstm.weight_ih_l\(l)"]!,
                            hh: p["lstm.weight_hh_l\(l)"]!, bih: p["lstm.bias_ih_l\(l)"]!, bhh: p["lstm.bias_hh_l\(l)"]!)
        }
        var last = [Float](); last.reserveCapacity(B * H)
        for b in 0..<B { let o = (b * T + max(w.lengths[b] - 1, 0)) * H; last += x[o..<(o + H)] }
        var out = linear(last, p["head.weight"]!, p["head.bias"]!, rows: B)
        normalizeRows(&out, dim: 128)
        return out
    }
}

/// Predicts hold time and gap of every key from the keys around it and the keys before. The average person's
/// version ships with the app; the owner's version is a copy adapted on this Mac.
public struct TimingModel {
    var p: Params
    static let E = 16, H = 128, I = 3 * 16 + 4, T = TypingBatch.T
    static let layers = [GRULayer(inputs: I, hidden: H, prefix: "gru", layer: 0), GRULayer(inputs: H, hidden: H, prefix: "gru", layer: 1)]

    init(params: Params) { p = params }
    init(_ f: TensorFile, prefix: String = "timing.") throws {
        var p = Params()
        for (k, v) in f.floats where k.hasPrefix(prefix) { p[String(k.dropFirst(prefix.count))] = v.values }
        guard p.count == 11 else { throw TensorFile.Problem.missing(prefix + "*") }
        self.p = p
    }
    func write(to f: inout TensorFile, prefix: String) {
        for (k, v) in p { f.set(prefix + k, v, shape: [v.count]) }
    }

    /// Log-times (hold, gap before the key) and which of them count. (T, B, 2), time first.
    struct Targets { var x: [Float]; var mask: [Bool]; var count: Int }
    static func targets(_ w: TypingBatch) -> Targets {
        let B = w.count
        var x = [Float](repeating: 0, count: T * B * 2), mask = [Bool](repeating: false, count: T * B * 2), n = 0
        for b in 0..<B { for t in 0..<min(T, w.lengths[b]) {
            let hold = w.times[(b * T + t) * 4], gap = t > 0 ? w.times[(b * T + t - 1) * 4 + 1] : 0, o = (t * B + b) * 2
            if hold > 0 { x[o] = logf(max(hold, 1e-3) * 1000) - 5; mask[o] = true; n += 1 }
            if t > 0, gap > 0, gap < 0.99 { x[o + 1] = logf(max(gap, 1e-3) * 1000) - 5; mask[o + 1] = true; n += 1 }
        } }
        return Targets(x: x, mask: mask, count: n)
    }

    private func inputs(_ w: TypingBatch, _ y: Targets) -> [Float] {
        let B = w.count, E = Self.E, T = Self.T, emb = p["key_emb.weight"]!
        var x = [Float](repeating: 0, count: T * B * Self.I)
        for t in 0..<T { for b in 0..<B {
            let o = (t * B + b) * Self.I
            for (slot, u) in [(0, t - 1), (1, t), (2, t + 1)] where u >= 0 && u < T {
                let k = w.keys[b * T + u]
                for j in 0..<E { x[o + slot * E + j] = emb[k * E + j] }
            }
            if t > 0 {
                let q = ((t - 1) * B + b) * 2
                for j in 0..<2 { x[o + 48 + j] = y.x[q + j]; x[o + 50 + j] = y.mask[q + j] ? 1 : 0 }
            }
        } }
        return x
    }

    /// How likely each timing is under this model, log scale. (T, B, 2), 0 where nothing is judged.
    func logp(_ w: TypingBatch, _ y: Targets) -> [Float] {
        let B = w.count
        var h = inputs(w, y)
        for l in Self.layers { h = l.forward(h, batch: B, steps: Self.T, p: p) }
        let o = linear(h, p["out.weight"]!, p["out.bias"]!, rows: Self.T * B)
        var lp = [Float](repeating: 0, count: Self.T * B * 2)
        for i in 0..<(Self.T * B) { for j in 0..<2 where y.mask[i * 2 + j] {
            let ls = min(max(o[i * 4 + 2 + j], -3), 2), d = (y.x[i * 2 + j] - o[i * 4 + j]) / expf(ls)
            lp[i * 2 + j] = -0.5 * d * d - ls - 0.9189385
        } }
        return lp
    }

    /// Loss and gradients for one batch. `dropout` is the share of values dropped between the two layers.
    func lossAndGrads(_ w: TypingBatch, dropout: Float = 0, rng: inout SeededRandom) -> (loss: Float, grads: Params) {
        let B = w.count, T = Self.T, H = Self.H, y = Self.targets(w), n = Float(max(y.count, 1))
        var tapes = [GRULayer.Tape(), GRULayer.Tape()]
        var h1 = Self.layers[0].forward(inputs(w, y), batch: B, steps: T, p: p, tape: &tapes[0])
        var keep: [Float] = []
        if dropout > 0 {
            keep = (0..<h1.count).map { _ in Float.random(in: 0..<1, using: &rng) < dropout ? 0 : 1 / (1 - dropout) }
            vDSP_vmul(h1, 1, keep, 1, &h1, 1, vDSP_Length(h1.count))
        }
        let h2 = Self.layers[1].forward(h1, batch: B, steps: T, p: p, tape: &tapes[1])
        let o = linear(h2, p["out.weight"]!, p["out.bias"]!, rows: T * B)
        var d = [Float](repeating: 0, count: T * B * 4), loss: Float = 0
        for i in 0..<(T * B) { for j in 0..<2 where y.mask[i * 2 + j] {
            let raw = o[i * 4 + 2 + j], ls = min(max(raw, -3), 2), sd = expf(ls), e = (y.x[i * 2 + j] - o[i * 4 + j]) / sd
            loss += 0.5 * e * e + ls + 0.9189385
            d[i * 4 + j] = -e / sd / n
            if raw >= -3, raw <= 2 { d[i * 4 + 2 + j] = (1 - e * e) / n }
        } }
        var g = Params()
        for (k, v) in p { g[k] = [Float](repeating: 0, count: v.count) }
        matmul(d, h2, &g["out.weight"]!, m: 4, n: H, k: T * B, transA: true)
        for i in 0..<(T * B) { for j in 0..<4 { g["out.bias"]![j] += d[i * 4 + j] } }
        var dh = [Float](repeating: 0, count: T * B * H)
        matmul(d, p["out.weight"]!, &dh, m: T * B, n: H, k: 4)
        var dh1 = Self.layers[1].backward(dh, batch: B, steps: T, p: p, tape: tapes[1], grads: &g)
        if dropout > 0 { vDSP_vmul(dh1, 1, keep, 1, &dh1, 1, vDSP_Length(dh1.count)) }
        let dx = Self.layers[0].backward(dh1, batch: B, steps: T, p: p, tape: tapes[0], grads: &g)
        var ge = g["key_emb.weight"]!
        for t in 0..<T { for b in 0..<B {
            let q = (t * B + b) * Self.I
            for (slot, u) in [(0, t - 1), (1, t), (2, t + 1)] where u >= 0 && u < T {
                let k = w.keys[b * T + u]
                if k > 0 { for j in 0..<Self.E { ge[k * Self.E + j] += dx[q + slot * Self.E + j] } }
            }
        } }
        g["key_emb.weight"] = ge
        return (loss / n, g)
    }

    /// A copy fitted to the owner's typing, pulled back towards the average person (`leash`) so a little data
    /// cannot wreck it. `progress` gets 0...1; return false from it to stop.
    public func adapted(to w: TypingBatch, steps: Int, leash: Float, seed: UInt64 = 0, progress: (Double) -> Bool = { _ in true }) -> TimingModel? {
        var own = self, opt = Adam(lr: 1e-3), rng = SeededRandom(seed)
        for s in 0..<steps {
            guard progress(Double(s) / Double(steps)) else { return nil }
            let rows = (0..<min(32, w.count)).map { _ in Int.random(in: 0..<w.count, using: &rng) }
            var g = own.lossAndGrads(w.pick(rows), dropout: 0.1, rng: &rng).grads
            for (k, now) in own.p {
                let start = p[k]!
                g[k]!.withUnsafeMutableBufferPointer { gp in for i in 0..<gp.count { gp[i] += 2 * leash * (now[i] - start[i]) } }
            }
            opt.update(&own.p, g)
        }
        return own
    }
}

/// General pointer model: 3 seconds of movement -> 128 numbers of length 1.
public struct PointerEncoder {
    let p: Params
    static let C = 64, H = 128, T = PointerWindow.winSteps
    init(_ f: TensorFile) throws {
        var p = Params()
        for (k, v) in f.floats where k.hasPrefix("pointer.") { p[String(k.dropFirst(8))] = v.values }
        self.p = p
        _ = try f.tensor("pointer.gru.weight_ih_l0")
    }

    /// windows: (n, 150, 5) flat.
    public func embed(_ windows: [Float]) -> [Float] {
        let per = Self.T * 5
        return stride(from: 0, to: windows.count, by: per * 128).flatMap { embedChunk(Array(windows[$0..<min($0 + per * 128, windows.count)])) }
    }

    private func conv(_ x: [Float], batch B: Int, steps T: Int, inputs I: Int, w: [Float], b: [Float], stride s: Int) -> [Float] {
        // x (B, T, I) -> 5-step neighbourhoods as one matrix product, then GELU
        let C = Self.C, out = (T + 4 - 5) / s + 1
        var patches = [Float](repeating: 0, count: B * out * I * 5)
        for n in 0..<B { for t in 0..<out { for q in 0..<5 {
            let u = t * s + q - 2
            if u >= 0, u < T { for i in 0..<I { patches[((n * out + t) * I + i) * 5 + q] = x[(n * T + u) * I + i] } }
        } } }
        var y = linear(patches, w, b, rows: B * out)
        for i in 0..<y.count { y[i] = 0.5 * y[i] * (1 + erff(y[i] * 0.70710678)) }
        precondition(y.count == B * out * C)
        return y
    }

    private func embedChunk(_ w: [Float]) -> [Float] {
        let T = Self.T, B = w.count / (T * 5), H = Self.H
        var x = Self.features(w)
        let mean = p["feat_mean"]!, std = p["feat_std"]!
        for i in 0..<x.count { x[i] = (x[i] - mean[i % 8]) / std[i % 8] }
        x = conv(x, batch: B, steps: T, inputs: 8, w: p["conv.0.weight"]!, b: p["conv.0.bias"]!, stride: 1)
        x = conv(x, batch: B, steps: T, inputs: Self.C, w: p["conv.2.weight"]!, b: p["conv.2.bias"]!, stride: 2)
        let S = T / 2
        var tf = [Float](repeating: 0, count: x.count)
        for b in 0..<B { for t in 0..<S { for j in 0..<Self.C { tf[(t * B + b) * Self.C + j] = x[(b * S + t) * Self.C + j] } } }
        let h = GRULayer(inputs: Self.C, hidden: H, prefix: "gru", layer: 0).forward(tf, batch: B, steps: S, p: p)
        var pooled = [Float](repeating: 0, count: B * 2 * H)
        for b in 0..<B { for j in 0..<H {
            pooled[b * 2 * H + j] = h[((S - 1) * B + b) * H + j]
            var s: Float = 0
            for t in 0..<S { s += h[(t * B + b) * H + j] }
            pooled[(b * 2 + 1) * H + j] = s / Float(S)
        } }
        var out = linear(pooled, p["head.weight"]!, p["head.bias"]!, rows: B)
        normalizeRows(&out, dim: 128)
        return out
    }

    /// dx, dy, held, press, seg_start -> the 8 features of src/mouse_model.py.
    static func features(_ w: [Float]) -> [Float] {
        let n = w.count / 5
        var out = [Float](repeating: 0, count: n * 8)
        var before: (log: Float, speed: Float, angle: Float) = (0, 0, 0)
        func slog(_ v: Float) -> Float { v < 0 ? -log1pf(-v) : log1pf(v) }
        for i in 0..<n {
            let dx = w[i * 5], dy = w[i * 5 + 1], speed = (dx * dx + dy * dy + 1e-6).squareRoot(), ls = log1pf(speed), a = atan2f(dy, dx)
            out[i * 8] = slog(dx); out[i * 8 + 1] = slog(dy); out[i * 8 + 2] = ls
            if i % T != 0 {
                out[i * 8 + 3] = ls - before.log
                if speed > 0.5, before.speed > 0.5 {
                    var turn = (a - before.angle + .pi).truncatingRemainder(dividingBy: 2 * .pi)
                    if turn < 0 { turn += 2 * .pi }
                    out[i * 8 + 4] = turn - .pi
                }
            }
            for j in 0..<3 { out[i * 8 + 5 + j] = w[i * 5 + 2 + j] }
            before = (ls, speed, a)
        }
        return out
    }
}

/// The owner's part of the pointer model: a tiny network on top of the general one, trained on this Mac.
/// (128 -> 64 -> 1, positive = moves like the owner.)
public struct PointerHead {
    var p: Params
    init(params: Params) { p = params }

    init(seed: UInt64) {
        var rng = SeededRandom(seed)
        func layer(_ out: Int, _ inp: Int) -> ([Float], [Float]) {
            let k = 1 / Float(inp).squareRoot()
            return ((0..<(out * inp)).map { _ in Float.random(in: -k...k, using: &rng) }, (0..<out).map { _ in Float.random(in: -k...k, using: &rng) })
        }
        let a = layer(64, 128), b = layer(1, 64)
        p = ["w1": a.0, "b1": a.1, "w2": b.0, "b2": b.1]
    }

    public func score(_ emb: [Float]) -> [Float] {
        let n = emb.count / 128
        var h = linear(emb, p["w1"]!, p["b1"]!, rows: n)
        for i in 0..<h.count { h[i] = 0.5 * h[i] * (1 + erff(h[i] * 0.70710678)) }
        return linear(h, p["w2"]!, p["b2"]!, rows: n)
    }

    /// Full-batch training on frozen embeddings, about a second.
    public static func train(owner: [Float], others: [Float], epochs: Int = 300, seed: UInt64 = 0, progress: (Double) -> Bool = { _ in true }) -> PointerHead? {
        var head = PointerHead(seed: seed), opt = Adam(lr: 3e-3, decay: 1e-2), rng = SeededRandom(seed &+ 1)
        let x = owner + others, n = x.count / 128, nOwn = owner.count / 128
        let up = Float(n - nOwn) / Float(max(nOwn, 1))      // both sides weigh the same
        for e in 0..<epochs {
            guard progress(Double(e) / Double(epochs)) else { return nil }
            let a = linear(x, head.p["w1"]!, head.p["b1"]!, rows: n)
            var h = [Float](repeating: 0, count: a.count), dgelu = h
            for i in 0..<a.count {
                let cdf = 0.5 * (1 + erff(a[i] * 0.70710678)), keep: Float = Float.random(in: 0..<1, using: &rng) < 0.2 ? 0 : 1.25
                h[i] = a[i] * cdf * keep
                dgelu[i] = (cdf + a[i] * 0.39894228 * expf(-0.5 * a[i] * a[i])) * keep
            }
            let s = linear(h, head.p["w2"]!, head.p["b2"]!, rows: n)
            var d = [Float](repeating: 0, count: n)
            for i in 0..<n { let q = 1 / (1 + expf(-s[i])); d[i] = (i < nOwn ? up * (q - 1) : q) / Float(n) }
            var g: Params = ["w1": [Float](repeating: 0, count: 64 * 128), "b1": [Float](repeating: 0, count: 64),
                             "w2": [Float](repeating: 0, count: 64), "b2": [d.reduce(0, +)]]
            matmul(d, h, &g["w2"]!, m: 1, n: 64, k: n, transA: true)
            var dh = [Float](repeating: 0, count: n * 64)
            matmul(d, head.p["w2"]!, &dh, m: n, n: 64, k: 1)
            vDSP_vmul(dh, 1, dgelu, 1, &dh, 1, vDSP_Length(dh.count))
            matmul(dh, x, &g["w1"]!, m: 64, n: 128, k: n, transA: true)
            for i in 0..<n { for j in 0..<64 { g["b1"]![j] += dh[i * 64 + j] } }
            opt.update(&head.p, g)
        }
        return head
    }
}

/// Everything the app ships with (models/models.kfm).
public struct GeneralModels {
    public let typing: TypingEncoder, timing: TimingModel, pointer: PointerEncoder
    /// Averages of 200 other people, to put a similarity into proportion. (200, 128)
    public let cohort: [Float]
    /// Typing of 50 other people (KeyRecs), to calibrate and to test against.
    public let others: TypingBatch, othersPerson: [Int]
    let pointerOthers: [(scale: Float, emb: [Float])], pointerPerson: [Int]

    public init(data: Data) throws {
        let f = try TensorFile(data: data)
        typing = try TypingEncoder(f); timing = try TimingModel(f); pointer = try PointerEncoder(f)
        cohort = try f.values("cohort")
        others = TypingBatch(times: try f.values("others.times"), keys: try f.values("others.keys").map { Int($0) },
                             lengths: try f.values("others.lengths").map { Int($0) })
        othersPerson = try f.values("others.person").map { Int($0) }
        pointerOthers = try f.values("pointerOthers.scales").enumerated().map { ($1, try f.values("pointerOthers.\($0)")) }
        pointerPerson = try f.values("pointerOthers.person").map { Int($0) }
    }

    /// Other people's movement, seen at the owner's pointer speed (nearest of six precomputed speeds).
    func pointerOthers(speed: Float) -> [Float] {
        pointerOthers.min { abs(logf($0.scale / max(speed, 0.1))) < abs(logf($1.scale / max(speed, 0.1))) }!.emb
    }
}
