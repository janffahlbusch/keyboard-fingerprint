import Foundation
import KFCore

/// Mean and spread of a score.
public struct Bell: Codable, Equatable, Sendable {
    public var mean: Double, sd: Double
    public init(mean: Double, sd: Double) { self.mean = mean; self.sd = sd }
    public init(_ v: [Float]) {
        let n = Double(max(v.count, 1)), m = v.reduce(0) { $0 + Double($1) } / n
        mean = m
        sd = max((v.reduce(0) { $0 + (Double($1) - m) * (Double($1) - m) } / n).squareRoot(), 1e-3)
    }
    /// How far two bells are apart, in spreads (d').
    static func distance(_ a: Bell, _ b: Bell) -> Double { (a.mean - b.mean) / (0.5 * (a.sd * a.sd + b.sd * b.sd)).squareRoot() }
}

/// How much more likely a typing score is from the owner than from someone else (log scale). Both sides share one
/// spread, so no single window can say too much.
public func typingEvidence(_ x: Double, owner: Bell, others: Bell) -> Double {
    let sp2 = 0.5 * (owner.sd * owner.sd + others.sd * others.sd)
    return (owner.mean - others.mean) / sp2 * (x - 0.5 * (owner.mean + others.mean))
}

/// Adds up doubt over time. Every window moves it; it never drops below zero, fades slowly, and the screen locks
/// when it crosses the line.
public struct Evidence: Sendable {
    public static let windowWeight = 10.0 / 50          // a window of 50 keys comes every 10 keys
    static let clip = 6.0, cap = 20.0, movementCap = 4.0, support = 1.5, twoSignals = 7.0, fadePerMinute = 0.5

    public private(set) var typing = 0.0, movement = 0.0
    private var ownerSide: [(t: Double, v: Double)] = []
    private var lastT: Double?
    public init() {}

    public mutating func reset() { self = Evidence() }

    public mutating func fade(to t: Double) {
        if let last = lastT, t > last {
            let f = Self.fadePerMinute * (t - last) / 60
            typing = max(0, typing - f); movement = max(0, movement - f)
        }
        lastT = max(lastT ?? t, t)
        ownerSide.removeAll { t - $0.t > 60 }
    }

    /// `llr` > 0 speaks for the owner. Call `fade` first.
    public mutating func add(typing llr: Double, at t: Double) {
        let v = min(max(llr, -Self.clip), Self.clip)
        typing = min(max(typing - v, 0), Self.cap)
        if v > 0 { ownerSide.append((t, v)) }
    }
    public mutating func add(movement llr: Double) {
        movement = min(max(movement - min(max(llr, -Self.clip), Self.clip), 0), Self.movementCap)
    }

    public var total: Double { typing + movement }
    /// Movement can only help typing, never lock on its own.
    public func shouldLock(line: Double) -> Bool {
        typing >= Self.support && (typing >= line || (total >= Self.twoSignals && movement >= Self.support))
    }
    public var surelyOwner: Bool { total < 1 && ownerSide.reduce(0) { $0 + $1.v } >= 2 }
}
