import KFBrain
import KFCore
import SwiftUI

struct ActivityView: View {
    @ObservedObject var e: Engine
    var body: some View {
        if let id = e.openEntry, let x = e.now.activity.first(where: { $0.id == id }), let why = x.explanation { WhyView(e: e, x: x, why: why) } else { list }
    }
    private var list: some View {
        let days = Dictionary(grouping: e.now.activity) { Calendar.current.startOfDay(for: $0.date) }
        return VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) { Text("Activity").font(.title(27)).accessibilityAddTraits(.isHeader); Text("Everything that happened, saved only on this Mac.").font(.small).foregroundStyle(Color.sub) }
            if days.isEmpty { Text("Nothing yet.").foregroundStyle(Color.sub) }
            ForEach(days.keys.sorted(by: >), id: \.self) { d in
                VStack(alignment: .leading, spacing: 10) {
                    Heading(dayText(d))
                    Card { ForEach(days[d]!) { x in if x.id != days[d]!.first!.id { Line() }; row(x) } }
                }
            }
        }
    }
    private func row(_ x: ActivityEntry) -> some View {
        let look: (String, Color) = switch x.kind {
        case .locked: ("lock", Tone.red.ink)
        case .lookedDifferent: ("waveform", Tone.amber.ink)
        case .unlocked: ("lock.open", .ink)
        case .paused: ("pause", Color.sub)
        case .protecting: ("checkmark.shield", Tone.green.ink)
        case .trained: ("waveform", Tone.blue.ink)
        case .settings: ("slider.horizontal.3", Color.sub)
        case .fingers: ("touchid", Tone.amber.ink)
        case .keyboard: ("keyboard", .ink)
        case .problem: ("exclamationmark.triangle", Tone.amber.ink)
        }
        return Row(look.0, x.title, x.detail, tint: look.1) {
            HStack(spacing: 12) {
                if x.answer == .owner { Badge(tone: .green, icon: "checkmark", text: "It was you") }
                if x.answer == .someoneElse { Badge(tone: .red, icon: "xmark", text: "Not you") }
                if x.explanation != nil { Button("See why") { e.openEntry = x.id }.buttonStyle(TextLink()) }
                Text(timeText(x.date)).font(.small.monospacedDigit()).foregroundStyle(Color.sub)
            }
        }
    }
}

struct WhyView: View {
    @ObservedObject var e: Engine
    var x: ActivityEntry, why: Explanation
    private var tone: Tone { x.answer == .owner ? .green : x.kind == .locked ? .red : .amber }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Button { e.openEntry = nil } label: { Label("Back to Activity", systemImage: "chevron.left") }.buttonStyle(.plain).foregroundStyle(Color.sub)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(x.answer == .someoneElse ? "This was not you" : x.kind == .lookedDifferent ? "Different for a moment" : why.headline).font(.title(27)).accessibilityAddTraits(.isHeader)
                    Text(whenWhere).font(.small).foregroundStyle(Color.sub)
                }
                Spacer()
                switch x.answer {
                case .owner: Badge(tone: .green, icon: "checkmark", text: "It was you")
                case .someoneElse: Badge(tone: .red, icon: "xmark", text: "Not you")
                case nil: if x.kind == .lookedDifferent { Badge(tone: .grey, icon: "checkmark", text: "Did not lock") }
                }
            }
            typing
            if why.path.count > 2 { movement }
            doubt
            HStack {
                Spacer()
                if x.answer != .owner { Button("It was me") { e.answer(x.id, .owner) }.buttonStyle(PlainOutline()) }
                if x.answer != .someoneElse { Button("It was not me") { e.answer(x.id, .someoneElse) }.buttonStyle(PlainOutline()) }
                Button("Done") { e.openEntry = nil }.buttonStyle(MainButton())
            }
        }
    }
    private var whenWhere: String {
        let a = Date(timeIntervalSince1970: x.from ?? x.date.timeIntervalSince1970), b = Date(timeIntervalSince1970: x.to ?? x.date.timeIntervalSince1970)
        let time = timeText(a) == timeText(b) ? timeText(b) : "\(timeText(a)) to \(timeText(b))"
        return "\(dayText(b)), \(time), in \(x.app ?? "an app") on the \(e.now.settings.keyboards[x.keyboard ?? ""] ?? "keyboard")"
    }
    private var typing: some View {
        let span = max(length(why.usual), length(why.typed), 0.1)
        return VStack(alignment: .leading, spacing: 10) {
            Heading("Typing")
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    strip("How you usually type these keys", why.usual, .blue, span); strip("How they were typed", why.typed, tone, span)
                    Text("Each bar is one key. A tall bar means it was held longer, a wide space means a longer wait. Strong colour marks the keys that did not fit you. Letters are not shown.").font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
                }.padding(18)
                Line()
                range(words(why.holdShift, "Keys were held as usual", "Keys were held longer", "Keys were held much longer", "Keys were held shorter"), "How long a key is held down", why.hold, why.holdRange); Line()
                range(words(why.gapShift, "Waits between keys as usual", "Longer waits between keys", "Much longer waits between keys", "Shorter waits between keys"), "Wait until the next key", why.gap, why.gapRange)
            }
            Text("The blue part is your normal range, the dot is this typing." + (why.holdShift == .usual && why.gapShift == .usual ? " Both averages fit you here. The app also looks at the rhythm between single keys, and that was different." : "")).font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func words(_ s: Explanation.Shift, _ a: String, _ b: String, _ c: String, _ d: String) -> String { switch s { case .usual: a; case .more: b; case .muchMore: c; case .less: d } }
    private func length(_ k: [Explanation.Key]) -> Double { k.reduce(0) { $0 + $1.gap } + (k.last?.hold ?? 0) }
    private func strip(_ t: String, _ k: [Explanation.Key], _ tone: Tone, _ span: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Text(t).font(.small.weight(.medium)); Spacer(); Text("\(String(format: "%.1f", length(k))) seconds").font(.small).foregroundStyle(Color.sub) }
            Canvas { c, s in
                var at = 0.0
                for (i, key) in k.enumerated() {
                    if i > 0 { at += key.gap }
                    let h = max(5, min(1, key.hold / 0.22) * s.height), x = at / span * (s.width - 8)
                    c.fill(Path(roundedRect: CGRect(x: x, y: s.height - h, width: 6, height: h), cornerRadius: 3), with: .color(tone == .blue ? tone.ink : key.odd ? tone.ink : tone.soft))
                }
            }.frame(height: 48).accessibilityHidden(true)
        }
    }
    private func range(_ t: String, _ d: String, _ v: Double, _ r: Baseline.Range) -> some View {
        let top = max(v, r.high) * 1.25 + 0.01, out = v > r.high || v < r.low
        return HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 3) { Text(t).font(.strong); Text(d).font(.small).foregroundStyle(Color.sub) }.frame(width: 210, alignment: .leading)
            GeometryReader { g in ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: 0xE7E3DC)).frame(height: 6)
                Capsule().fill(Tone.blue.soft).frame(width: max(6, (r.high - r.low) / top * g.size.width), height: 6).offset(x: r.low / top * g.size.width)
                Circle().fill(out ? tone.ink : Tone.blue.ink).frame(width: 12, height: 12).offset(x: v / top * g.size.width - 6)
            }.frame(height: g.size.height) }.frame(height: 16)
            VStack(alignment: .trailing, spacing: 3) { Text(String(format: "%.2f s", v)).font(.strong.monospacedDigit()); Text(String(format: "You: %.2f to %.2f s", r.low, r.high)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Color.sub) }.fixedSize()
        }.padding(16)
    }
    private var movement: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading("Movement")
            Card {
                HStack(spacing: 18) {
                    if why.usualPath.count > 2 { VStack(alignment: .leading, spacing: 6) { Text("A move of yours over the same distance").font(.small.weight(.medium)); Trail(points: why.usualPath, tone: .blue).frame(height: 70) }.frame(maxWidth: .infinity, alignment: .leading) }
                    VStack(alignment: .leading, spacing: 6) { Text("How the pointer moved").font(.small.weight(.medium)); Trail(points: why.path, tone: why.movedLikeOwner == false ? tone : .blue).frame(height: 70) }.frame(maxWidth: .infinity, alignment: .leading)
                }.padding(18)
                Line()
                Row(nil, why.movedLikeOwner == nil ? "Not judged yet" : why.movedLikeOwner! ? "Moved like you" : "Moved differently", why.movedLikeOwner == nil ? "Movement needs its first training." : e.now.settings.movementCounts ? "Movement only helps typing. It never locks alone." : "Only shown. Movement does not count for the lock yet.")
            }
        }
    }
    private var doubt: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading("How the doubt grew")
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Canvas { c, s in
                        let d = why.doubt.suffix(60), top = max(why.line * 1.2, d.max() ?? 1), step = min(26, s.width / CGFloat(max(d.count, 1)))
                        for (i, v) in d.enumerated() { let h = max(3, v / top * s.height); c.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step, y: s.height - h, width: step * 0.62, height: h), cornerRadius: 3), with: .color(v >= why.line ? tone.ink : tone.soft)) }
                        var p = Path(); let y = s.height * (1 - why.line / top); p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: s.width, y: y))
                        c.stroke(p, with: .color(.sub), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }.frame(height: 64).accessibilityHidden(true)
                    Text("The app checks every 10 keys. " + (x.kind == .lookedDifferent ? "After about \(why.doubt.count * 10) keys the typing looked like you again, so nothing locked." : "The screen locks at the dashed line, here after about \(why.doubt.count * 10) keys.") + (x.answer == .owner ? " You said it was you, so the next training learns that you sometimes type like this." : "")).font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
                }.padding(18)
            }
        }
    }
}
