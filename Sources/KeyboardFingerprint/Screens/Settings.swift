import KFCore
import KFSecurity
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var e: Engine
    @State private var picking = false
    @State private var choosingDay = false
    @State private var deleteAll = false
    private var s: Snapshot { e.now }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("Settings").font(.title(27)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                HStack(spacing: 22) { ForEach(SettingsTab.allCases, id: \.self) { t in
                    Button { e.settingsTab = t } label: { Text(t.rawValue).font(.small.weight(.medium)).foregroundStyle(e.settingsTab == t ? Color.ink : .sub).padding(.bottom, 9).overlay(alignment: .bottom) { if e.settingsTab == t { Rectangle().fill(Color.ink).frame(height: 2) } }.contentShape(Rectangle()) }.buttonStyle(.plain)
                }; Spacer() }
                Line()
            }
            switch e.settingsTab { case .protection: protection; case .unlock: unlock; case .devices: devices; case .data: data }
        }
    }
    private var foot: some View { TouchLabel("Settings that make the Mac less safe ask for Touch ID.").font(.small).foregroundStyle(Color.sub) }

    @ViewBuilder private var protection: some View {
        Card {
            if case .paused = s.state { Row("pause", "Protection is paused", "Nothing is recorded or checked") { Button("Protect again") { e.resume() }.buttonStyle(MainButton()) } }
            else { Row("pause", "Pause protection", "For example when a friend needs your Mac") { PauseMenu(e: e) } }
        }
        VStack(alignment: .leading, spacing: 10) {
            Heading("When to lock")
            Card {
                VStack(alignment: .leading, spacing: 18) {
                    option(.early, "Early", "Locks after less typing. More wrong alarms."); option(.balanced, "Balanced", "Best for most people."); option(.late, "Late", "Waits longer until it is sure. A stranger can type more.")
                }.padding(18)
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            Heading("Ignored apps")
            Card {
                ForEach(s.settings.ignoredApps.sorted { $0.value < $1.value }, id: \.key) { id, name in Row("app", name, "Never recorded and never judged", image: appImage(id)) { Button("Remove") { e.stopIgnoring(id) }.buttonStyle(PlainOutline()) }; Line() }
                Row("plus", "Add an app", "Typing in it is not protected") { Button { picking = true } label: { TouchLabel("Add") }.buttonStyle(PlainOutline()) }
            }
        }.fileImporter(isPresented: $picking, allowedContentTypes: [.application]) { if case .success(let u) = $0 { e.ignore(app: u) } }.fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
        foot
    }
    private func option(_ v: Sensitivity, _ t: String, _ d: String) -> some View {
        Button { e.setSensitivity(v) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: s.settings.sensitivity == v ? "largecircle.fill.circle" : "circle").font(.system(size: 15)).foregroundStyle(s.settings.sensitivity == v ? Color.ink : .sub)
                VStack(alignment: .leading, spacing: 3) { Text(t).font(.strong); Text(d).font(.small).foregroundStyle(Color.sub) }
                Spacer()
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(s.settings.sensitivity == v ? .isSelected : [])
    }

    @ViewBuilder private var unlock: some View {
        Card {
            Row("touchid", "Touch ID", s.fingersChanged ? "Off until you have checked the fingerprints" : [s.fingerCount.map { "\($0) \($0 == 1 ? "fingerprint" : "fingerprints")" }, s.fingersChecked.map { "last checked on \(dateText($0))" }].compactMap { $0 }.joined(separator: ", ")) {
                if s.fingersChanged { Button("Check") { e.question = .newFinger }.buttonStyle(MainButton()) } else if s.touchIDAvailable { Badge(tone: .green, icon: "checkmark", text: "On") } else { Badge(tone: .grey, icon: "xmark", text: "Not available") }
            }; Line()
            Row("iphone", "Auth app", s.totpAdded.map { "Added on \(dateText($0)). To change it you need Touch ID and an old code." } ?? "Not set up") { Button { e.replaceAuthApp() } label: { TouchLabel("Replace") }.buttonStyle(PlainOutline()) }; Line()
            Row("doc.text", "Recovery code", s.recoveryMade.map { "On paper since \(dateText($0)). A new code makes the old one useless." } ?? "Used up. Make a new one.") { Button { e.replaceRecovery() } label: { TouchLabel("New code") }.buttonStyle(PlainOutline()) }
        }
        Card { Row("lock", "Your Mac password never unlocks this app", "Someone may know it. That is the case this app is made for.") }
        Card { Row("lock.shield", "Background service", s.usesGuard ? "It keeps the app running and holds the key of your recordings" : Signature.ownTeam() == nil ? "This copy was built without a developer signature, so it is off. Your key is in the keychain" : s.guardNeedsApproval ? "Waits for your OK in System Settings" : "Not active. Your key is in the keychain") { if s.usesGuard { Badge(tone: .green, icon: "checkmark", text: "On") } else if Signature.ownTeam() == nil { Badge(tone: .grey, icon: "xmark", text: "Off") } else { Button(s.guardNeedsApproval ? "Allow" : "Turn on") { if let p = e.installServices() { e.note = p }; e.openLoginItems() }.buttonStyle(PlainOutline()) } } }
        foot
    }

    @ViewBuilder private var devices: some View {
        Text("Typing decides when to lock. Each device is learned on its own, and a new keyboard is not protected until it is trained.").font(.small).foregroundStyle(Color.sub)
        Card { ForEach(s.devices) { d in if d != s.devices.first { Line() }; DeviceRow(d: d, s: s) } }
        AddDeviceButton(e: e)
        Card {
            Row("plus.circle", "Let movement help typing", "The lock can come sooner. Not proven on real Macs yet, so it is off at first. Someone who only clicks is never noticed.") { Toggle("Let movement help typing", isOn: Binding(get: { s.settings.movementCounts }, set: { e.setMovementCounts($0) })).toggleStyle(.switch).labelsHidden() }; Line()
            Row("checkmark.shield", "Ask when a new keyboard is used", "Otherwise someone could bring their own and never be checked.") { Badge(tone: .green, icon: "checkmark", text: "Always on") }
        }
    }

    @ViewBuilder private var data: some View {
        let models = s.devices.filter(\.isTrained).count
        Card {
            Row("keyboard", "Typing", "\(hoursText(s.devices.filter { $0.kind == .keyboard }.reduce(0) { $0 + $1.hours })), encrypted"); Line()
            Row("rectangle.and.hand.point.up.left", "Movement", "\(hoursText(s.devices.filter { $0.kind != .keyboard }.reduce(0) { $0 + $1.hours })), encrypted"); Line()
            Row("waveform", "Models", models == 0 ? "None yet" : "\(models) in use, encrypted. The one before is kept as a backup")
        }
        Text("Which keys you press and when, and how you move the pointer. In order, keys can reveal what you wrote. That is why it is encrypted and never leaves this Mac. Recordings are deleted after 60 days.").font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 10) {
            Heading("Delete")
            Card {
                Row("clock", "Delete one day", "Takes it out of the next training") { Button { choosingDay = true } label: { TouchLabel("Choose") }.buttonStyle(PlainOutline()).disabled(s.recordedDays.isEmpty) }; Line()
                Row("xmark", "Delete everything", "You start again with learning and are not protected until then.", tint: Tone.red.ink) { Button { deleteAll = true } label: { TouchLabel("Delete") }.buttonStyle(PlainOutline(tint: Tone.red.ink)) }
            }
        }
        .confirmationDialog("Which day should be deleted?", isPresented: $choosingDay) { ForEach(s.recordedDays.prefix(14), id: \.self) { d in Button(d) { e.delete(day: d) } } } message: { Text("It cannot be brought back.") }
        .confirmationDialog("Delete everything the app learned?", isPresented: $deleteAll) { Button("Delete everything", role: .destructive) { e.deleteEverything() } } message: { Text("All recordings, models and activity. It cannot be brought back, and you are not protected until the app has learned you again.") }
    }
}

struct AskCode: View {
    @ObservedObject var e: Engine
    var q: Engine.CodeQuestion
    @State private var text = ""
    @State private var problem = ""
    @State private var recovery = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(recovery ? "Type your recovery code" : "Type the code").font(.title(24))
            Text(q.why).font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
            if recovery { TextField("XXXX-XXXX-XXXX-XXXX", text: $text).textFieldStyle(.roundedBorder).font(.system(size: 15, design: .monospaced)).onSubmit(send) } else { CodeField(text: $text).onChange(of: text) { _, n in if n.count == 6 { send() } } }
            if !problem.isEmpty { Text(problem).font(.small).foregroundStyle(Tone.red.ink) }
            Button(recovery ? "Use the auth app" : "Use the recovery code") { recovery.toggle(); text = ""; problem = "" }.buttonStyle(TextLink())
            HStack { Spacer(); Button("Cancel") { e.askCode = nil }.buttonStyle(PlainOutline()).keyboardShortcut(.cancelAction); if recovery { Button("Confirm", action: send).buttonStyle(MainButton()).disabled(text.count < 16) } }
        }.padding(28).frame(width: 420).background(Color.page).environment(\.colorScheme, .light).foregroundStyle(Color.ink)
    }
    private func send() { if let p = e.answerCode(text) { problem = p; text = "" } }
}

struct NewAuthApp: View {
    @ObservedObject var e: Engine
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add your new auth app").font(.title(24))
            AuthAppCard(e: e) { e.newSecret = nil; e.refresh() }
            HStack { Spacer(); Button("Cancel") { e.newSecret = nil }.buttonStyle(PlainOutline()).keyboardShortcut(.cancelAction) }
        }.padding(28).frame(width: 540).background(Color.page).environment(\.colorScheme, .light).foregroundStyle(Color.ink)
    }
}
struct NewRecovery: View {
    @ObservedObject var e: Engine
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Put this code on paper").font(.title(24))
            Text("The old one does not work any more. You see it only this once.").font(.small).foregroundStyle(Color.sub)
            RecoveryCard(code: e.newRecovery ?? "")
            HStack { Spacer(); Button("I have it on paper") { e.newRecovery = nil }.buttonStyle(MainButton()) }
        }.padding(28).frame(width: 460).background(Color.page).environment(\.colorScheme, .light).foregroundStyle(Color.ink)
    }
}
