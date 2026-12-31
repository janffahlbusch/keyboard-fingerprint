import Foundation
import KFCore

/// Decides who is typing. Pure logic: no screens, no input, time comes from outside. Use it from one queue.
public final class Brain {
    public struct Flag: Sendable {
        public var from: Double, to: Double, app: String, keyboard: String, explanation: Explanation
        public init(from: Double, to: Double, app: String, keyboard: String, explanation: Explanation) {
            self.from = from; self.to = to; self.app = app; self.keyboard = keyboard; self.explanation = explanation
        }
    }
    public enum Verdict: Sendable {
        case nothing
        /// The doubt grew and went away again.
        case lookedDifferent(Flag)
        /// Someone else: lock now.
        case lock(Flag)
        /// A keyboard the app does not know.
        case unknownKeyboard(String)
    }

    public let general: GeneralModels, store: OwnerStore
    public var settings: Settings
    public private(set) var evidence = Evidence()
    private var typingModels: [String: PersonalTyping] = [:], pointerModels: [String: PersonalPointer] = [:]
    /// Keyboards allowed until they are unplugged. Nothing typed on them is recorded or judged.
    public var allowedOnce: Set<String> = []

    // The current stretch of doubt, for the explanation.
    private struct Step { var window: KeystrokeWindow; var t: Double; var llr: Double; var doubt: Double; var app: String }
    private var run: [Step] = [], runPeak = 0.0
    private var lastMove: (steps: [Float], t: Double, llr: Double?)?

    public init(general: GeneralModels, store: OwnerStore, settings: Settings) {
        self.general = general; self.store = store; self.settings = settings
        loadModels()
    }

    public func loadModels() {
        typingModels = [:]; pointerModels = [:]
        for k in Set(store.keyboards + settings.keyboards.keys) { if let d = store.loadModel(k), let m = try? PersonalTyping(data: d) { typingModels[k] = m } }
        for k in ["trackpad", "mouse"] { if let d = store.loadModel(k), let m = try? PersonalPointer(data: d) { pointerModels[k] = m } }
    }
    public func typingInfo(_ k: String) -> ModelInfo? { typingModels[k]?.info }
    public func pointerInfo(_ k: String) -> ModelInfo? { pointerModels[k]?.info }
    public var hasTypingModel: Bool { !typingModels.isEmpty }

    public func reset() { evidence.reset(); run = []; runPeak = 0; lastMove = nil }

    // MARK: watching

    public func observe(_ w: KeystrokeWindow, app: String, at t: Double) -> Verdict {
        if allowedOnce.contains(w.keyboard) { return .nothing }
        if settings.mode == .protecting, w.keyboard != "unknown", settings.keyboards[w.keyboard] == nil { return .unknownKeyboard(w.keyboard) }
        guard settings.keyboards[w.keyboard] != nil else { return .nothing }
        evidence.fade(to: t)
        guard settings.mode == .protecting, let model = typingModels[w.keyboard] else {
            store.addTyping(w, at: t, app: app, doubt: 0)
            return .nothing
        }
        let llr = model.evidence(general, TypingBatch([w]))[0]
        evidence.add(typing: llr, at: t)
        store.addTyping(w, at: t, app: app, doubt: evidence.typing)
        settings.countWindow()

        if evidence.typing <= 0 {
            defer { run = []; runPeak = 0 }
            // Worth telling only if it came close to the line.
            if runPeak >= 0.5 * settings.line, let f = flag(model, w.keyboard) { return .lookedDifferent(f) }
            return .nothing
        }
        run.append(Step(window: w, t: t, llr: llr, doubt: evidence.total, app: app)); runPeak = max(runPeak, evidence.typing)
        if run.count > 200 { run.removeFirst(run.count - 200) }
        if evidence.shouldLock(line: settings.line), let f = flag(model, w.keyboard) { reset(); return .lock(f) }
        return .nothing
    }

    public func observe(_ w: PointerWindow, at t: Double) {
        store.addMovement(w, at: t)
        let llr = settings.mode == .protecting ? pointerModels[w.device.rawValue]?.evidence(general, w.steps).first : nil
        lastMove = (w.steps, t, llr)
        if let llr, settings.movementCounts { evidence.fade(to: t); evidence.add(movement: llr) }
    }

    private func flag(_ m: PersonalTyping, _ keyboard: String) -> Flag? {
        guard let oddest = run.min(by: { $0.llr < $1.llr }), let first = run.first, let last = run.last else { return nil }
        var e = Explanation()
        e.fill(from: oddest.window, m.baseline)
        e.doubt = run.map(\.doubt); e.line = settings.line
        if let mv = lastMove, last.t - mv.t < 120 {
            e.path = Explanation.path(mv.steps); e.movedLikeOwner = mv.llr.map { $0 >= 0 }
            e.usualPath = usualPath(like: e.path)
        }
        return Flag(from: first.t, to: last.t, app: last.app, keyboard: keyboard, explanation: e)
    }

    /// The owner's own earlier movement that covers about the same distance.
    private func usualPath(like p: [Explanation.Point]) -> [Explanation.Point] {
        func length(_ p: [Explanation.Point]) -> Double { p.last.map { hypot($0.x, $0.y) } ?? 0 }
        let want = max(length(p), 1)
        for d in ["trackpad", "mouse"] {
            let m = store.allMovement(d), n = m.t.count
            let from = max(0, n - 400)
            let options = (from..<max(from, n - 5)).map { Explanation.path(Array(m.steps[($0 * 750)..<(($0 + 1) * 750)])) }.filter { $0.count > 10 }
            if let best = options.min(by: { abs(log(max(length($0), 1) / want)) < abs(log(max(length($1), 1) / want)) }) { return best }
        }
        return []
    }

    // MARK: the owner's answers

    public func wasOwner(_ f: Flag) { store.mark(f.keyboard, from: f.from, to: f.to, as: .confirmedOwner); settings.wrongAlarm() }
    public func wasNotOwner(_ f: Flag) { store.mark(f.keyboard, from: f.from, to: f.to, as: .notOwner) }

    // MARK: training

    public struct TrainingInput {
        var typing: [(keyboard: String, batch: TypingBatch, hours: Double, days: Int)] = []
        var pointer: [(device: String, steps: [Float], days: Int)] = []
        var line = 5.0, hoursPerMonth = 0.0
        var oldTyping: [String: PersonalTyping] = [:], oldPointer: [String: PersonalPointer] = [:]
        public var typingHours: Double { typing.reduce(0) { $0 + $1.hours } }
        public var movementHours: Double { pointer.reduce(0) { $0 + Double($1.steps.count / 750) / 1200 } }
        public var isEmpty: Bool { typing.isEmpty }
    }

    /// Collect what the training may use. `leftOut`: starts of sessions the owner did not confirm.
    public func trainingInput(leftOut: Set<Double>) -> TrainingInput {
        var out = TrainingInput(); out.line = settings.line; out.oldTyping = typingModels; out.oldPointer = pointerModels
        let days = store.days(), seconds = store.keyboards.reduce(0) { $0 + store.seconds($1) }
        out.hoursPerMonth = seconds / 3600 / Double(max(days.count, 1)) * 30
        for k in store.keyboards where settings.keyboards[k] != nil {
            let skip = store.sessions(k, since: 0).filter { leftOut.contains($0.start) }
            let rows = store.allTyping(k).filter { r in r.mark != .notOwner && !skip.contains { r.t >= $0.start && r.t <= $0.end } }
            if rows.count >= Goals.minTypingWindows {
                out.typing.append((k, TypingBatch(rows.map(\.window)), rows.reduce(0) { $0 + $1.seconds } / 3600, Set(rows.map { OwnerStore.dayName($0.t) }).count))
            }
        }
        for d in ["trackpad", "mouse"] {
            let m = store.allMovement(d)
            if m.t.count >= Goals.minPointerWindows { out.pointer.append((d, m.steps, Set(m.t.map { OwnerStore.dayName($0) }).count)) }
        }
        return out
    }

    public struct Comparison: Identifiable, Sendable {
        public var id: String { device }
        public var device: String, isTyping: Bool, old: ModelInfo?, new: ModelInfo, better: Bool
        public init(device: String, isTyping: Bool, old: ModelInfo?, new: ModelInfo, better: Bool) {
            self.device = device; self.isTyping = isTyping; self.old = old; self.new = new; self.better = better
        }
    }
    public struct TrainingResult { public var comparisons: [Comparison]; var typing: [String: PersonalTyping] = [:]; var pointer: [String: PersonalPointer] = [:] }
    public enum Phase: Sendable { case typing, movement, comparing }

    /// Slow part, safe to run on any thread: it only reads its input. nil = stopped.
    public static func train(_ g: GeneralModels, _ input: TrainingInput, progress: (Phase, Double) -> Bool) -> TrainingResult? {
        var out = TrainingResult(comparisons: [])
        for (i, x) in input.typing.enumerated() {
            func part(_ v: Double) -> Bool { progress(.typing, (Double(i) + v) / Double(input.typing.count)) }
            guard let m = PersonalTyping.train(g, x.batch, hours: x.hours, days: x.days, line: input.line, hoursPerMonth: input.hoursPerMonth, progress: part) else {
                if !part(1) { return nil } else { continue }
            }
            var old: ModelInfo?, better = true
            if let o = input.oldTyping[x.keyboard] {
                guard progress(.comparing, 0) else { return nil }
                let r = o.retest(g, x.batch, hours: x.hours, line: input.line, hoursPerMonth: input.hoursPerMonth)
                old = o.info; old!.caught = r.caught; old!.wrongAlarms = r.wrongAlarms
                // One wrong alarm a month weighs as much as three strangers out of 100.
                better = Double(m.info.caught) - 3 * Double(m.info.wrongAlarms ?? 0) >= Double(r.caught) - 3 * Double(r.wrongAlarms)
            }
            if better { out.typing[x.keyboard] = m }
            out.comparisons.append(Comparison(device: x.keyboard, isTyping: true, old: old, new: m.info, better: better))
        }
        for (i, x) in input.pointer.enumerated() {
            guard let m = PersonalPointer.train(g, x.steps, days: x.days, progress: { progress(.movement, (Double(i) + $0) / Double(input.pointer.count)) }) else { return nil }
            let old = input.oldPointer[x.device]?.info, better = old.map { m.info.caught >= $0.caught } ?? true
            if better { out.pointer[x.device] = m }
            out.comparisons.append(Comparison(device: x.device, isTyping: false, old: old, new: m.info, better: better))
        }
        return progress(.comparing, 1) ? out : nil
    }

    /// Put the better models to use. The first typing model starts the protection.
    public func use(_ r: TrainingResult) throws {
        for (k, m) in r.typing { try store.saveModel(m.encoded(), k); typingModels[k] = m }
        for (k, m) in r.pointer { try store.saveModel(m.encoded(), k); pointerModels[k] = m }
        if hasTypingModel { settings.mode = .protecting }
        reset()
    }
    public func goBack(_ devices: [String]) throws {
        for d in devices { try store.restoreBackup(d) }
        loadModels(); reset()
        if !hasTypingModel { settings.mode = .learning }
    }
}
