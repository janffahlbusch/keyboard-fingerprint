import Foundation
import Testing
@testable import KFBrain

let appRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let general = try! GeneralModels(data: Data(contentsOf: appRoot.appendingPathComponent("models/models.kfm")))

/// Scores written by scripts/export_models.py: PyTorch and Swift must agree on the same inputs.
struct BrainFixture: Decodable {
    let rows: [Int], lengths: [Int], embedding: [Float], logp: [Float], loss: Float
    let gradNorm: [String: Float], gradHead: [String: [Float]], walk: [Float], walkEmbedding: [Float]

    static let shared = try! JSONDecoder().decode(BrainFixture.self, from: Data(contentsOf: appRoot.appendingPathComponent("fixtures/brain.json")))
    var batch: TypingBatch {
        var b = general.others.pick(rows)
        for (i, n) in lengths.enumerated() where n < b.lengths[i] {
            for t in n..<50 { b.keys[i * 50 + t] = 0; for j in 0..<4 { b.times[(i * 50 + t) * 4 + j] = 0 } }
            b.lengths[i] = n
        }
        b.lengths = lengths
        return b
    }
}

func worst(_ a: [Float], _ b: [Float]) -> Float { a.count == b.count ? zip(a, b).map { abs($0 - $1) }.max() ?? 0 : .infinity }

@Suite struct NetworkParity {
    let fx = BrainFixture.shared

    @Test func typingModelMatchesPython() {
        let d = worst(general.typing.embed(fx.batch), fx.embedding)
        print("typing model: largest difference to Python \(d)")
        #expect(d < 1e-5)
    }

    @Test func pointerModelMatchesPython() {
        let d = worst(general.pointer.embed(fx.walk), fx.walkEmbedding)
        print("pointer model: largest difference to Python \(d)")
        #expect(d < 1e-5)
    }

    @Test func timingModelMatchesPython() {
        let b = fx.batch, lp = general.timing.logp(b, TimingModel.targets(b)), n = b.count
        var bt = [Float](repeating: 0, count: lp.count)     // time first -> batch first, like Python
        for t in 0..<50 { for i in 0..<n { for j in 0..<2 { bt[(i * 50 + t) * 2 + j] = lp[(t * n + i) * 2 + j] } } }
        let d = worst(bt, fx.logp)
        print("timing model: largest difference to Python \(d)")
        #expect(d < 1e-4)
    }

    @Test func trainingStepMatchesPython() {
        var rng = SeededRandom(0)
        let (loss, g) = general.timing.lossAndGrads(fx.batch, rng: &rng)
        #expect(abs(loss - fx.loss) < 1e-5)
        #expect(g.count == fx.gradNorm.count)
        for (name, want) in fx.gradNorm {
            let got = g[name]!.reduce(0) { $0 + $1 * $1 }.squareRoot()
            #expect(abs(got - want) < 1e-3 * max(want, 1e-3), "\(name): \(got) instead of \(want)")
            #expect(worst(Array(g[name]!.prefix(40)), fx.gradHead[name]!) < 1e-5, "\(name)")
        }
    }
}
