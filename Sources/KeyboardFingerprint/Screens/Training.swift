import KFBrain
import KFCore
import SwiftUI

struct TrainingView: View {
    @ObservedObject var e: Engine
    @State private var include: Set<Double> = []
    private var s: Snapshot { e.now }
    var body: some View {
        switch e.training {
        case .ready: ready
        case .review(let odd): review(odd)
        case .running(let phase, let done): running(phase, done)
        case .result(let c): result(c)
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(s.canTrain ? "Ready to train" : s.isProtecting ? "Trained and up to date" : "Not enough yet").font(.title(27)).accessibilityAddTraits(.isHeader)
                    Text(line).font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button { e.review() } label: { TouchLabel("Train") }.buttonStyle(MainButton()).disabled(!s.canTrain)
            }
            HStack(alignment: .top, spacing: 40) {
                number(hoursText(s.isProtecting ? s.newTypingHours : s.typingHours), s.isProtecting ? "new typing" : "typing")
                number(hoursText(s.isProtecting ? s.newMovementHours : s.movementHours), s.isProtecting ? "new movement" : "movement")
                number("\(s.days) \(s.days == 1 ? "day" : "days")", "with typing")
            }
            VStack(alignment: .leading, spacing: 10) { Heading("Typing this week"); Card { chart.padding(18) } }
            VStack(alignment: .leading, spacing: 10) {
                HStack { Heading("Your devices"); Spacer(); AddDeviceButton(e: e) }
                Card { ForEach(s.devices) { d in if d != s.devices.first { Line() }; DeviceRow(d: d, s: s) } }
            }
        }
    }
    private var line: String {
        if !s.isProtecting { return s.canTrain ? "There is enough for the first training. After it you are protected." : "The first training needs \(Int(Goals.typingHours)) hours of typing and \(Int(Goals.movementHours)) hours of movement on \(Goals.days) days." }
        let last = s.lastTraining.map { " since your last training on \(dateText($0))" } ?? ""
        return s.canTrain ? "There is enough new typing\(last)." : "A new training makes sense after \(Int(Goals.retrainHours)) hours of new typing\(last)."
    }
    private func number(_ v: String, _ t: String) -> some View { VStack(alignment: .leading, spacing: 2) { Text(v).font(.title(33)); Text(t).font(.small).foregroundStyle(Color.sub) } }
    private var chart: some View {
        let top = max(s.week.map(\.hours).max() ?? 0, 0.5)
        return HStack(alignment: .bottom, spacing: 14) {
            ForEach(s.week) { d in
                VStack(spacing: 6) {
                    Text(d.hours < 0.01 ? "–" : hoursText(d.hours)).font(.system(size: 11)).foregroundStyle(Color.sub).fixedSize()
                    RoundedRectangle(cornerRadius: 4).fill(d.hours < 0.01 ? Color.hair : .ink).frame(width: 34, height: max(2, 72 * d.hours / top))
                    Text(d.label).font(.small)
                }.frame(maxWidth: .infinity)
            }
        }.frame(height: 116, alignment: .bottom)
    }

    private func review(_ odd: [TypingSession]) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Was this all you?").font(.title(27)).accessibilityAddTraits(.isHeader)
                Text(odd.isEmpty ? "Nothing looked different. If someone else typed on this Mac, delete that day in Settings first." : "\(odd.count == 1 ? "One session" : "\(odd.count) sessions") looked different. They stay out of the training unless you turn them on.").font(.small).foregroundStyle(Color.sub)
            }
            if !odd.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Heading("Looked different")
                    Card { ForEach(odd) { x in
                        if x != odd.first { Line() }
                        Row("clock", "\(dayText(Date(timeIntervalSince1970: x.start))), \(timeText(Date(timeIntervalSince1970: x.start))) to \(timeText(Date(timeIntervalSince1970: x.end)))", x.app + (x.confirmed ? ". You already said this was you." : "")) {
                            Toggle("That was me", isOn: Binding(get: { include.contains(x.start) }, set: { if $0 { include.insert(x.start) } else { include.remove(x.start) } })).toggleStyle(.switch).labelsHidden()
                        }
                    } }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Heading("Used for training")
                Card {
                    Row("keyboard", "\(hoursText(s.devices.filter { $0.kind == .keyboard }.reduce(0) { $0 + $1.hours } - odd.filter { !include.contains($0.start) }.reduce(0) { $0 + $1.seconds } / 3600)) of typing", "On \(s.days) \(s.days == 1 ? "day" : "days")"); Line()
                    Row("rectangle.and.hand.point.up.left", "\(hoursText(s.devices.filter { $0.kind != .keyboard }.reduce(0) { $0 + $1.hours })) of movement")
                }
            }
            HStack { Button("Cancel") { e.training = .ready }.buttonStyle(PlainOutline()); Spacer(); Button { e.train(leavingOut: Set(odd.map(\.start)).subtracting(include)) } label: { TouchLabel("Start training") }.buttonStyle(MainButton()) }
        }.onAppear { include = Set(odd.filter(\.confirmed).map(\.start)) }
    }

    private func running(_ phase: Brain.Phase, _ done: Double) -> some View {
        let at = phase == .typing ? 1 : phase == .movement ? 2 : 3, total = phase == .typing ? 0.8 * done : phase == .movement ? 0.8 + 0.15 * done : 0.95
        func step(_ i: Int, _ t: String) -> some View {
            HStack(spacing: 10) { Image(systemName: i < at ? "checkmark" : i == at ? "circle.fill" : "circle").font(.system(size: i == at ? 8 : 10, weight: .bold)).foregroundStyle(i < at ? Tone.green.ink : i == at ? Tone.blue.ink : Color.sub).frame(width: 14); Text(t).fontWeight(i == at ? .semibold : .regular).foregroundStyle(i <= at ? Color.ink : .sub) }
        }
        return VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Learning your rhythm").font(.title(27)).accessibilityAddTraits(.isHeader)
                Text(s.isProtecting ? "Usually takes less than a minute. You can keep working, you are still protected by the old models." : "Usually takes less than a minute. You can keep working.").font(.small).foregroundStyle(Color.sub)
            }
            Wave(rhythm: s.rhythm.isEmpty ? Wave.example : s.rhythm, tone: .blue).frame(height: 66).padding(26).glowCard(.blue)
            Bar(value: total, color: Tone.blue.ink)
            VStack(alignment: .leading, spacing: 12) { step(0, "Confirmed by you"); step(1, "Typing"); step(2, "Movement"); step(3, s.isProtecting ? "Compare with the old models" : "Test on other people") }
            Button("Stop") { e.cancelTraining() }.buttonStyle(PlainOutline())
        }
    }

    private func result(_ c: [Brain.Comparison]) -> some View {
        let typing = c.filter(\.isTyping), move = c.filter { !$0.isTyping }, first = typing.allSatisfy { $0.old == nil }, better = typing.contains(where: \.better)
        return VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 16) {
                IconTile(icon: better ? "checkmark" : "clock", tone: better ? .green : .grey)
                VStack(alignment: .leading, spacing: 4) {
                    Text(first ? "You're protected now" : better ? "The new models are better" : "The old models stay").font(.title(25)).accessibilityAddTraits(.isHeader)
                    Text(first ? "If someone else starts typing here, the screen locks." : better ? "They are in use now. The old ones are kept as a backup." : "The new ones were not better, so nothing changed. You are still protected.").font(.small).foregroundStyle(Color.sub)
                }
            }
            ForEach(typing) { x in
                VStack(alignment: .leading, spacing: 10) {
                    Heading(typing.count > 1 ? "Typing on the \(e.now.settings.keyboards[x.device] ?? x.device)" : "Typing")
                    Card {
                        measure("Notices other people", "Out of 100 strangers, how many it spots", x.old?.caught, x.new.caught, 100) { "\($0)" }; Line()
                        measure("Wrong alarms", "How often it would lock you out by mistake", x.old?.wrongAlarms, x.new.wrongAlarms ?? 0, max(10, (x.old?.wrongAlarms ?? 0) * 2, (x.new.wrongAlarms ?? 0) * 2)) { $0 == 0 ? "None seen" : "\($0) a month" }
                    }
                }
            }
            if !move.isEmpty {
                VStack(alignment: .leading, spacing: 10) { Heading("Movement"); Card { ForEach(move) { x in measure(move.count > 1 ? (x.device == "mouse" ? "Mouse" : "Trackpad") : "Notices other people", "Out of 100 strangers, how many it spots", x.old?.caught, x.new.caught, 100) { "\($0)" } } } }
            }
            Text("Tested on your newest typing and on people from public research data. Someone who types much like you is harder to spot than these numbers say.").font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); if better, !first { Button { e.goBack(c) } label: { TouchLabel("Go back to the old models") }.buttonStyle(PlainOutline()) }; Button("Done") { e.training = .ready; e.page = .home }.buttonStyle(MainButton()) }
        }
    }
    private func measure(_ t: String, _ d: String, _ old: Int?, _ new: Int, _ top: Int, _ f: @escaping (Int) -> String) -> some View {
        func bar(_ n: String, _ v: Int, _ c: Color) -> some View { HStack(spacing: 12) { if !n.isEmpty { Text(n).font(.small).frame(width: 28, alignment: .leading) }; Bar(value: Double(v) / Double(top), color: c); Text(f(v)).font(.small.weight(.semibold)).frame(width: 78, alignment: .trailing) } }
        return VStack(alignment: .leading, spacing: 8) { Text(t).font(.strong); Text(d).font(.small).foregroundStyle(Color.sub); if let old { bar("Old", old, Color(hex: 0xA39C91)) }; bar(old == nil ? "" : "New", new, .ink) }.padding(16)
    }
}

struct AddDeviceButton: View {
    @ObservedObject var e: Engine
    @State private var open = false
    var body: some View { Button { open = true } label: { Label("Add device", systemImage: "plus") }.buttonStyle(PlainOutline()).sheet(isPresented: $open) { AddDevice(e: e, close: { open = false }) } }
}
struct AddDevice: View {
    @ObservedObject var e: Engine
    var close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Add a keyboard").font(.title(24))
            Text("Connect it by cable or Bluetooth. It then shows up here.").font(.small).foregroundStyle(Color.sub)
            Heading("Connected now")
            Card {
                if e.now.connected.isEmpty { Row("keyboard", "No new keyboard found", "A trackpad or mouse is added by itself") }
                ForEach(e.now.connected) { d in if d != e.now.connected.first { Line() }; Row("keyboard", d.name) { Button { close(); e.addKeyboard(d.id, d.name) } label: { TouchLabel("Add") }.buttonStyle(PlainOutline()) } }
            }
            Text("Each keyboard needs its own learning time. You are not protected on it until it is trained.").font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Close", action: close).buttonStyle(MainButton()).keyboardShortcut(.cancelAction) }
        }.padding(28).frame(width: 460).background(Color.page).environment(\.colorScheme, .light).foregroundStyle(Color.ink)
    }
}
