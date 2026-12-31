import Accelerate
import Foundation

// The few building blocks the three networks need, written by hand on Apple's Accelerate so the app ships no
// machine-learning framework. All matrices are row-major. Same formulas as PyTorch (checked in KFBrainTests).

typealias Params = [String: [Float]]

/// out = a(m x k) * b(k x n), optionally transposed inputs, optionally added to out.
@inline(__always)
func matmul(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ out: UnsafeMutablePointer<Float>, m: Int, n: Int, k: Int,
            transA: Bool = false, transB: Bool = false, add: Bool = false) {
    cblas_sgemm(CblasRowMajor, transA ? CblasTrans : CblasNoTrans, transB ? CblasTrans : CblasNoTrans,
                Int32(m), Int32(n), Int32(k), 1, a, Int32(transA ? m : k), b, Int32(transB ? k : n), add ? 1 : 0, out, Int32(n))
}

func linear(_ x: [Float], _ w: [Float], _ b: [Float], rows: Int) -> [Float] {
    let n = b.count, k = w.count / n
    var out = [Float](repeating: 0, count: rows * n)
    matmul(x, w, &out, m: rows, n: n, k: k, transB: true)
    for r in 0..<rows { for j in 0..<n { out[r * n + j] += b[j] } }
    return out
}

func normalizeRows(_ x: inout [Float], dim: Int) {
    for r in 0..<(x.count / dim) {
        var s: Float = 0
        for j in 0..<dim { s += x[r * dim + j] * x[r * dim + j] }
        let k = 1 / max(s.squareRoot(), 1e-12)
        for j in 0..<dim { x[r * dim + j] *= k }
    }
}

@inline(__always) private func sigmoidInPlace(_ p: UnsafeMutablePointer<Float>, _ n: Int) {
    var c = Int32(n), one: Float = 1
    vDSP_vneg(p, 1, p, 1, vDSP_Length(n))
    vvexpf(p, p, &c)
    vDSP_vsadd(p, 1, &one, p, 1, vDSP_Length(n))
    vvrecf(p, p, &c)
}
@inline(__always) private func tanhInPlace(_ p: UnsafeMutablePointer<Float>, _ n: Int) { var c = Int32(n); vvtanhf(p, p, &c) }

/// One LSTM layer over a batch, forward only. x: (B, T, I) -> (B, T, H).
func lstmForward(_ x: [Float], batch B: Int, steps T: Int, inputs I: Int, hidden H: Int,
                 ih: [Float], hh: [Float], bih: [Float], bhh: [Float]) -> [Float] {
    var out = [Float](repeating: 0, count: B * T * H)
    var h = [Float](repeating: 0, count: B * H), c = h
    var xt = [Float](repeating: 0, count: B * I)
    var g = [Float](repeating: 0, count: B * 4 * H)
    let bias = zip(bih, bhh).map(+)
    for t in 0..<T {
        for b in 0..<B { for j in 0..<I { xt[b * I + j] = x[(b * T + t) * I + j] } }
        matmul(xt, ih, &g, m: B, n: 4 * H, k: I, transB: true)
        matmul(h, hh, &g, m: B, n: 4 * H, k: H, transB: true, add: true)
        for b in 0..<B {
            g.withUnsafeMutableBufferPointer { gp in
                let row = gp.baseAddress! + b * 4 * H
                vDSP_vadd(row, 1, bias, 1, row, 1, vDSP_Length(4 * H))
                sigmoidInPlace(row, 2 * H)              // input and forget gates
                tanhInPlace(row + 2 * H, H)             // candidate
                sigmoidInPlace(row + 3 * H, H)          // output gate
                for j in 0..<H { c[b * H + j] = row[H + j] * c[b * H + j] + row[j] * row[2 * H + j] }
                for j in 0..<H {
                    let v = row[3 * H + j] * tanhf(c[b * H + j])
                    h[b * H + j] = v; out[(b * T + t) * H + j] = v
                }
            }
        }
    }
    return out
}

/// One GRU layer over a batch, forward and (for training) backward.
struct GRULayer {
    let inputs: Int, hidden: Int, prefix: String, layer: Int
    var names: [String] { ["weight_ih_l\(layer)", "weight_hh_l\(layer)", "bias_ih_l\(layer)", "bias_hh_l\(layer)"].map { "\(prefix).\($0)" } }

    /// What the backward pass needs. Everything is (T, B, H).
    struct Tape { var x: [Float] = []; var r: [Float] = []; var z: [Float] = []; var n: [Float] = []; var hn: [Float] = []; var h: [Float] = [] }

    /// x: (T, B, I) time first -> (T, B, H).
    func forward(_ x: [Float], batch B: Int, steps T: Int, p: Params, tape: UnsafeMutablePointer<Tape>? = nil) -> [Float] {
        let H = hidden, I = inputs, nm = names
        let ih = p[nm[0]]!, hh = p[nm[1]]!, bih = p[nm[2]]!, bhh = p[nm[3]]!
        var out = [Float](repeating: 0, count: T * B * H)
        var h = [Float](repeating: 0, count: B * H)
        var gx = [Float](repeating: 0, count: B * 3 * H), gh = gx
        if let tape {
            tape.pointee.x = x
            for k in [\Tape.r, \Tape.z, \Tape.n, \Tape.hn] { tape.pointee[keyPath: k] = [Float](repeating: 0, count: T * B * H) }
        }
        for t in 0..<T {
            x.withUnsafeBufferPointer { matmul($0.baseAddress! + t * B * I, ih, &gx, m: B, n: 3 * H, k: I, transB: true) }
            matmul(h, hh, &gh, m: B, n: 3 * H, k: H, transB: true)
            for b in 0..<B {
                let o = b * 3 * H, w = (t * B + b) * H
                gx.withUnsafeMutableBufferPointer { gxp in gh.withUnsafeMutableBufferPointer { ghp in
                    let a = gxp.baseAddress! + o, e = ghp.baseAddress! + o
                    vDSP_vadd(a, 1, bih, 1, a, 1, vDSP_Length(3 * H))
                    vDSP_vadd(e, 1, bhh, 1, e, 1, vDSP_Length(3 * H))
                    vDSP_vadd(a, 1, e, 1, a, 1, vDSP_Length(2 * H))
                    sigmoidInPlace(a, 2 * H)
                    for j in 0..<H { a[2 * H + j] += a[j] * e[2 * H + j] }
                    tanhInPlace(a + 2 * H, H)
                    for j in 0..<H {
                        let z = a[H + j], n = a[2 * H + j], v = (1 - z) * n + z * h[b * H + j]
                        h[b * H + j] = v; out[w + j] = v
                    }
                    if let tape {
                        for j in 0..<H {
                            tape.pointee.r[w + j] = a[j]; tape.pointee.z[w + j] = a[H + j]
                            tape.pointee.n[w + j] = a[2 * H + j]; tape.pointee.hn[w + j] = e[2 * H + j]
                        }
                    }
                } }
            }
        }
        tape?.pointee.h = out
        return out
    }

    /// dOut: (T, B, H) gradient of the loss for every output. Adds to `grads`, returns the gradient for x.
    func backward(_ dOut: [Float], batch B: Int, steps T: Int, p: Params, tape: Tape, grads: inout Params) -> [Float] {
        let H = hidden, I = inputs, nm = names
        let ih = p[nm[0]]!, hh = p[nm[1]]!
        var gih = grads[nm[0]]!, ghh = grads[nm[1]]!, gbi = grads[nm[2]]!, gbh = grads[nm[3]]!
        var dx = [Float](repeating: 0, count: T * B * I)
        var dNext = [Float](repeating: 0, count: B * H)
        var g = [Float](repeating: 0, count: B * 3 * H), g2 = g
        let zero = [Float](repeating: 0, count: B * H)
        for t in stride(from: T - 1, through: 0, by: -1) {
            let prev = t > 0 ? Array(tape.h[((t - 1) * B * H)..<(t * B * H)]) : zero
            for b in 0..<B {
                let w = (t * B + b) * H, o = b * 3 * H
                for j in 0..<H {
                    let dh = dOut[w + j] + dNext[b * H + j]
                    let z = tape.z[w + j], n = tape.n[w + j], r = tape.r[w + j], hp = prev[b * H + j]
                    let dn = dh * (1 - z) * (1 - n * n)
                    let dz = dh * (hp - n) * z * (1 - z)
                    let dr = dn * tape.hn[w + j] * r * (1 - r)
                    g[o + j] = dr; g[o + H + j] = dz; g[o + 2 * H + j] = dn
                    g2[o + j] = dr; g2[o + H + j] = dz; g2[o + 2 * H + j] = dn * r
                    dNext[b * H + j] = dh * z
                }
                for j in 0..<(3 * H) { gbi[j] += g[o + j]; gbh[j] += g2[o + j] }
            }
            tape.x.withUnsafeBufferPointer { matmul(g, $0.baseAddress! + t * B * I, &gih, m: 3 * H, n: I, k: B, transA: true, add: true) }
            matmul(g2, prev, &ghh, m: 3 * H, n: H, k: B, transA: true, add: true)
            matmul(g2, hh, &dNext, m: B, n: H, k: 3 * H, add: true)
            dx.withUnsafeMutableBufferPointer { matmul(g, ih, $0.baseAddress! + t * B * I, m: B, n: I, k: 3 * H) }
        }
        grads[nm[0]] = gih; grads[nm[1]] = ghh; grads[nm[2]] = gbi; grads[nm[3]] = gbh
        return dx
    }
}

/// Adam, with the optional decoupled weight decay of AdamW.
struct Adam {
    let lr: Float, decay: Float
    private var m: Params = [:], v: Params = [:], step = 0
    init(lr: Float, decay: Float = 0) { self.lr = lr; self.decay = decay }

    mutating func update(_ p: inout Params, _ g: Params) {
        step += 1
        let c1 = 1 - powf(0.9, Float(step)), c2 = (1 - powf(0.999, Float(step))).squareRoot()
        for (name, grad) in g {
            var a = m[name] ?? [Float](repeating: 0, count: grad.count), b = v[name] ?? a, w = p[name]!
            m[name] = nil; v[name] = nil; p[name] = nil
            for i in 0..<grad.count {
                if decay > 0 { w[i] *= 1 - lr * decay }
                a[i] = 0.9 * a[i] + 0.1 * grad[i]
                b[i] = 0.999 * b[i] + 0.001 * grad[i] * grad[i]
                w[i] -= lr / c1 * a[i] / (b[i].squareRoot() / c2 + 1e-8)
            }
            m[name] = a; v[name] = b; p[name] = w
        }
    }
}

/// Small seeded random numbers, so a training with the same data always gives the same model.
struct SeededRandom: RandomNumberGenerator {
    private var s: UInt64
    init(_ seed: UInt64) { s = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
