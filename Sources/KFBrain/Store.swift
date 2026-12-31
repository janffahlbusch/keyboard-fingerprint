import Foundation
import KFCore

/// One stretch of typing on one keyboard, for the "Was this all you?" page.
public struct TypingSession: Identifiable, Equatable, Sendable {
    public var id: Double { start }
    public var start: Double, end: Double, app: String, keyboard: String, seconds: Double, windows: Int
    public var maxDoubt: Double
    public var confirmed: Bool
    public init(start: Double, end: Double, app: String, keyboard: String, seconds: Double, windows: Int, maxDoubt: Double, confirmed: Bool) {
        self.start = start; self.end = end; self.app = app; self.keyboard = keyboard; self.seconds = seconds
        self.windows = windows; self.maxDoubt = maxDoubt; self.confirmed = confirmed
    }
    /// Stays out of the training unless the owner turns it on.
    public var looksDifferent: Bool { maxDoubt >= 2.5 || confirmed }
}

public enum Mark: Int, Sendable { case normal = 0, confirmedOwner = 1, notOwner = 2 }

/// Who the typing belongs to and how sure the app was when it came in.
struct TypingRow { var window: KeystrokeWindow; var t: Double; var seconds: Double; var app: String; var doubt: Double; var mark: Mark }

/// The owner's recordings: one encrypted file per device and day, so a day can be deleted for good.
/// Not thread-safe: use it from one queue.
public final class OwnerStore {
    public static let maxDays = 60, maxWindows = 25_000
    let root: URL
    private let seal: Sealing
    private var today: [String: [TypingRow]] = [:]                       // keyboard -> rows of `day`
    private var todayMoves: [String: (steps: [Float], t: [Double])] = [:]
    private var day = ""
    private var dirty = false, lastSave = Date.distantPast
    /// device -> day -> (windows, seconds). Typing under the keyboard's id, movement under "trackpad" / "mouse".
    public private(set) var totals: [String: [String: (windows: Int, seconds: Double)]] = [:]

    public init(root: URL, seal: Sealing) throws {
        self.root = root; self.seal = seal
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        reload()
    }

    public static func dayName(_ t: Double) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: t))
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    private func file(_ device: String, _ day: String) -> URL { root.appendingPathComponent(device).appendingPathComponent(day + ".kfd") }
    private func name(_ url: URL) -> String { url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent }

    func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try seal.seal(data, name: name(url)).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    func read(_ url: URL) throws -> Data { try seal.open(Data(contentsOf: url), name: name(url)) }

    private static func isMovement(_ d: String) -> Bool { d == "trackpad" || d == "mouse" }
    private static func safe(_ id: String) -> String { String(id.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "-" }.prefix(40)) }

    private func reload() {
        totals = [:]
        let old = Self.dayName(Date().timeIntervalSince1970 - Double(Self.maxDays) * 86400)
        for d in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where d.lastPathComponent != "models" {
            for f in (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "kfd" {
                let device = d.lastPathComponent, day = f.deletingPathExtension().lastPathComponent
                if day < old { try? FileManager.default.removeItem(at: f); continue }
                do {
                    let t = try TensorFile(data: read(f))
                    let n = t.doubles["t"]?.count ?? 0, typed: Double = (t.doubles["seconds"] ?? []).reduce(0, +)
                    totals[device, default: [:]][day] = (n, Self.isMovement(device) ? Double(n) * 3 : typed)
                } catch { Log.error("store", "cannot read \(name(f)): \(error)") }
            }
        }
    }

    private func roll(_ t: Double) {
        let d = Self.dayName(t)
        guard d != day else { return }
        save(); day = d; today = [:]; todayMoves = [:]
        for device in totals.keys where totals[device]?[d] != nil {
            if Self.isMovement(device) { todayMoves[device] = (try? movement(device, d)) ?? ([], []) } else { today[device] = (try? typing(device, d)) ?? [] }
        }
    }

    func addTyping(_ w: KeystrokeWindow, at t: Double, app: String, doubt: Double) {
        roll(t)
        let k = Self.safe(w.keyboard)
        let last = today[k]?.last?.t ?? 0
        let own = Double(w.times.prefix(w.length * 4).enumerated().filter { $0.offset % 4 == 1 }.suffix(10).reduce(Float(0)) { $0 + max($1.element, 0) })
        let seconds = t - last < 120 ? t - last : own          // time spent typing, short pauses included
        today[k, default: []].append(TypingRow(window: w, t: t, seconds: seconds, app: app, doubt: doubt, mark: .normal))
        let old = totals[k]?[day] ?? (0, 0)
        totals[k, default: [:]][day] = (old.windows + 1, old.seconds + seconds)
        dirty = true; saveSometimes()
    }
    func addMovement(_ w: PointerWindow, at t: Double) {
        guard w.device != .unknown else { return }
        roll(t)
        let k = w.device.rawValue
        var m = todayMoves[k] ?? ([], [])
        m.steps += w.steps; m.t.append(t); todayMoves[k] = m
        let old = totals[k]?[day] ?? (0, 0)
        totals[k, default: [:]][day] = (old.windows + 1, old.seconds + 3)
        dirty = true; saveSometimes()
    }

    private func saveSometimes() { if Date().timeIntervalSince(lastSave) > 30 { save() } }
    public func save() {
        guard dirty, !day.isEmpty else { return }
        lastSave = Date()
        do {
            for (k, rows) in today where !rows.isEmpty { try writeTyping(rows, k, day) }
            for (k, m) in todayMoves where !m.t.isEmpty {
                var f = TensorFile()
                f.set("steps", m.steps, shape: [m.t.count, 150, 5], as: .f16); f.set("t", m.t)
                try write(f.encoded(), to: file(k, day))
            }
            dirty = false
        } catch { Log.error("store", "could not save: \(error)") }
    }

    private func writeTyping(_ rows: [TypingRow], _ k: String, _ day: String) throws {
        var f = TensorFile()
        let n = rows.count, apps = Array(Set(rows.map(\.app))).sorted()
        f.set("times", rows.flatMap(\.window.times), shape: [n, 50, 4], as: .f16)
        f.set("keys", rows.flatMap { $0.window.keys.map(Float.init) }, shape: [n, 50], as: .u16)
        f.set("lengths", rows.map { Float($0.window.length) }, shape: [n], as: .u16)
        f.set("app", rows.map { Float(apps.firstIndex(of: $0.app)!) }, shape: [n], as: .u16)
        f.set("doubt", rows.map { Float($0.doubt) }, shape: [n], as: .f16)
        f.set("mark", rows.map { Float($0.mark.rawValue) }, shape: [n], as: .u16)
        f.set("t", rows.map(\.t)); f.set("seconds", rows.map(\.seconds))
        f.meta = try JSONEncoder().encode(apps)
        try write(f.encoded(), to: file(k, day))
    }

    private func typing(_ k: String, _ d: String) throws -> [TypingRow] {
        if d == day, let r = today[k] { return r }
        let f = try TensorFile(data: read(file(k, d))), apps = try JSONDecoder().decode([String].self, from: f.meta ?? Data("[]".utf8))
        let times = try f.values("times"), keys = try f.values("keys"), len = try f.values("lengths"), app = try f.values("app"), doubt = try f.values("doubt"), mark = try f.values("mark")
        let t = f.doubles["t"] ?? [], s = f.doubles["seconds"] ?? []
        return t.indices.map { i in
            TypingRow(window: KeystrokeWindow(times: Array(times[(i * 200)..<((i + 1) * 200)]), keys: keys[(i * 50)..<((i + 1) * 50)].map { Int($0) },
                                              length: Int(len[i]), createdAtMs: 0, keyboard: k),
                      t: t[i], seconds: s[i], app: apps.indices.contains(Int(app[i])) ? apps[Int(app[i])] : "", doubt: Double(doubt[i]), mark: Mark(rawValue: Int(mark[i])) ?? .normal)
        }
    }
    private func movement(_ k: String, _ d: String) throws -> (steps: [Float], t: [Double]) {
        if d == day, let m = todayMoves[k] { return m }
        let f = try TensorFile(data: read(file(k, d)))
        return (try f.values("steps"), f.doubles["t"] ?? [])
    }

    /// All typing on one keyboard, oldest first, the newest `maxWindows`.
    func allTyping(_ keyboard: String) -> [TypingRow] {
        let k = Self.safe(keyboard)
        return Array((totals[k] ?? [:]).keys.sorted().flatMap { (try? typing(k, $0)) ?? [] }.suffix(Self.maxWindows))
    }
    func allMovement(_ device: String) -> (steps: [Float], t: [Double]) {
        (totals[device] ?? [:]).keys.sorted().reduce(into: ([], [])) { out, d in
            if let m = try? movement(device, d) { out.0 += m.steps; out.1 += m.t }
        }
    }

    public func seconds(_ device: String, since: Double = 0) -> Double {
        let from = since > 0 ? Self.dayName(since) : ""
        return (totals[Self.safe(device)] ?? [:]).filter { $0.key >= from }.reduce(0) { $0 + $1.value.seconds }
    }
    public func windows(_ device: String) -> Int { (totals[Self.safe(device)] ?? [:]).reduce(0) { $0 + $1.value.windows } }
    public var keyboards: [String] { totals.keys.filter { !Self.isMovement($0) }.sorted() }
    public func days(typing keyboard: String? = nil) -> [String] {
        let devices = keyboard.map { [Self.safe($0)] } ?? keyboards
        return Array(Set(devices.flatMap { totals[$0].map { Array($0.keys) } ?? [] })).sorted()
    }

    /// Change how some typing counts, by time.
    func mark(_ keyboard: String, from: Double, to: Double, as mark: Mark) {
        let k = Self.safe(keyboard)
        for d in (totals[k] ?? [:]).keys where d >= Self.dayName(from) && d <= Self.dayName(to) {
            guard var rows = try? typing(k, d) else { continue }
            for i in rows.indices where rows[i].t >= from && rows[i].t <= to { rows[i].mark = mark }
            if d == day { today[k] = rows }
            do { try writeTyping(rows, k, d) } catch { Log.error("store", "could not save: \(error)") }
        }
    }

    public func sessions(_ keyboard: String, since: Double) -> [TypingSession] {
        var out: [TypingSession] = []
        for r in allTyping(keyboard) where r.t >= since && r.mark != .notOwner {
            if var s = out.last, r.t - s.end < 600, s.app == r.app {
                s.end = r.t; s.seconds += r.seconds; s.windows += 1; s.maxDoubt = max(s.maxDoubt, r.doubt); s.confirmed = s.confirmed || r.mark == .confirmedOwner
                out[out.count - 1] = s
            } else {
                out.append(TypingSession(start: r.t, end: r.t, app: r.app, keyboard: keyboard, seconds: r.seconds, windows: 1, maxDoubt: r.doubt, confirmed: r.mark == .confirmedOwner))
            }
        }
        return out
    }

    public func deleteDay(_ d: String) throws {
        for k in totals.keys { try? FileManager.default.removeItem(at: file(k, d)); totals[k]?[d] = nil }
        if d == day { today = [:]; todayMoves = [:]; dirty = false }
        totals = totals.filter { !$0.value.isEmpty }
    }
    public func deleteEverything() throws {
        for f in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: f) }
        today = [:]; todayMoves = [:]; totals = [:]; dirty = false; day = ""
    }

    // Models: the one in use and one backup.
    private func modelURL(_ device: String, backup: Bool) -> URL { root.appendingPathComponent("models").appendingPathComponent(Self.safe(device) + (backup ? "-backup" : "") + ".kfd") }
    func loadModel(_ device: String, backup: Bool = false) -> Data? { try? read(modelURL(device, backup: backup)) }
    func saveModel(_ data: Data, _ device: String) throws {
        if let old = loadModel(device) { try write(old, to: modelURL(device, backup: true)) }
        try write(data, to: modelURL(device, backup: false))
    }
    func restoreBackup(_ device: String) throws {
        if let old = loadModel(device, backup: true) { try write(old, to: modelURL(device, backup: false)); try? FileManager.default.removeItem(at: modelURL(device, backup: true)) }
        else { try? FileManager.default.removeItem(at: modelURL(device, backup: false)) }
    }
}
