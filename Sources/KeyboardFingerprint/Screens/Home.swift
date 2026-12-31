import KFBrain
import KFCore
import SwiftUI

struct RootView: View {
    @ObservedObject var e: Engine
    var body: some View {
        Group {
            if let q = e.question { QuestionView(e: e, q: q) }
            else if let s = e.setup { SetupView(e: e, step: s) }
            else {
                HStack(spacing: 0) {
                    Sidebar(e: e)
                    ScrollView { pageView.frame(maxWidth: 560).padding(.horizontal, 40).padding(.vertical, 40).frame(maxWidth: .infinity) }
                        .background(Color.page, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.hair)).padding([.vertical, .trailing], 6)
                }.background(Color.side)
            }
        }
        .foregroundStyle(Color.ink).font(.body13).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.page).ignoresSafeArea()
        .environment(\.colorScheme, .light)
        .sheet(item: $e.askCode) { AskCode(e: e, q: $0) }
        .sheet(isPresented: Binding(get: { e.setup == nil && e.newSecret != nil }, set: { if !$0 { e.newSecret = nil } })) { NewAuthApp(e: e) }
        .sheet(isPresented: Binding(get: { e.setup == nil && e.newRecovery != nil }, set: { if !$0 { e.newRecovery = nil } })) { NewRecovery(e: e) }
        .alert(e.note ?? "", isPresented: Binding(get: { e.note != nil }, set: { if !$0 { e.note = nil } })) { Button("OK") { e.note = nil } }
    }
    @ViewBuilder private var pageView: some View {
        switch e.page {
        case .home: HomeView(e: e)
        case .training: TrainingView(e: e)
        case .activity: ActivityView(e: e)
        case .settings: SettingsView(e: e)
        }
    }
}

struct Sidebar: View {
    @ObservedObject var e: Engine
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) { Image(systemName: "waveform").font(.system(size: 15, weight: .semibold)); Text("Keyboard\nFingerprint").font(.strong) }.padding(.leading, 10).padding(.top, 46).padding(.bottom, 14)
            item(.home, "Home", "house"); item(.training, "Training", "waveform"); item(.activity, "Activity", "list.bullet"); item(.settings, "Settings", "slider.horizontal.3")
            Spacer()
            StateBadge(state: e.now.state).padding(10)
        }.padding(.horizontal, 8).padding(.bottom, 8).frame(width: 184)
    }
    private func item(_ p: Page, _ t: String, _ i: String) -> some View {
        Button { e.page = p; e.openEntry = nil } label: {
            HStack(spacing: 10) { Image(systemName: i).frame(width: 18); Text(t).fontWeight(.medium); Spacer() }
                .padding(.horizontal, 10).padding(.vertical, 8).background(e.page == p ? Color.picked : .clear, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(e.page == p ? .isSelected : [])
    }
}

struct StateBadge: View {
    var state: Snapshot.State
    var body: some View {
        switch state {
        case .learning: Badge(tone: .blue, icon: "waveform", text: "Learning")
        case .protected: Badge(tone: .green, icon: "checkmark", text: "Protected")
        case .paused: Badge(tone: .grey, icon: "pause.fill", text: "Paused")
        case .problem(.accessibility): Badge(tone: .amber, icon: "exclamationmark", text: "Needs attention")
        case .problem: Badge(tone: .amber, icon: "exclamationmark", text: "Not protected")
        }
    }
}

// MARK: Home

struct HomeView: View {
    @ObservedObject var e: Engine
    private var s: Snapshot { e.now }
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            hero
            switch s.state {
            case .learning: progress; first
            case .protected: todo; apps; devices
            case .paused: pausedCard; devices; apps
            case .problem: devices
            }
        }
    }
    private func header(_ icon: String, _ tone: Tone, _ title: String, _ text: String) -> some View {
        HStack(spacing: 16) {
            IconTile(icon: icon, tone: tone)
            VStack(alignment: .leading, spacing: 4) { Text(title).font(.title(25)).accessibilityAddTraits(.isHeader); Text(text).font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private func wave(_ t: Tone) -> some View { Both(rhythm: s.rhythm, path: s.path, tone: t, left: "Your last keys", right: "Your last move") }

    @ViewBuilder private var hero: some View {
        switch s.state {
        case .protected:
            VStack(alignment: .leading, spacing: 20) {
                HStack { header("checkmark.shield", .green, "You're protected", "If someone else starts typing here, the screen locks."); Spacer(); PauseMenu(e: e) }
                wave(.green)
            }.padding(20).glowCard(.green)
        case .learning:
            VStack(alignment: .leading, spacing: 20) { header("waveform", .blue, "Getting to know you", "Just use your Mac as always. Nothing locks yet, so nobody else should use it."); wave(.blue) }.frame(maxWidth: .infinity, alignment: .leading).padding(20).glowCard(.blue)
        case .paused(let until):
            HStack { header("pause", .grey, until.map { "Paused until \(timeText($0))" } ?? "Paused until you lock the Mac", "Anyone can use this Mac now. Nothing is recorded, so other people cannot mix into your data."); Spacer(); Button("Protect again") { e.resume() }.buttonStyle(MainButton()) }.padding(20).glowCard(.grey)
        case .problem(let p):
            VStack(alignment: .leading, spacing: 18) {
                switch p {
                case .inputMonitoring: header("exclamationmark.triangle", .amber, "You are not protected", "The app is not allowed to see the keyboard."); fix("Input Monitoring is off", "Turn it on for Keyboard Fingerprint, then come back here.", "Open settings") { e.askInputMonitoring() }
                case .accessibility: header("exclamationmark.triangle", .amber, "The lock screen is weaker", "The app still locks, but it cannot block Spotlight and other keys then."); fix("Accessibility is off", "Turn it on for Keyboard Fingerprint, then come back here.", "Open settings") { e.askAccessibility(); e.open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") }
                case .capture: header("exclamationmark.triangle", .amber, "You are not protected", "The permission is on, but macOS only uses it after a restart of the app."); fix("Restart the app", "Takes a second. Nothing is lost.", "Restart") { e.restart() }
                case .vaultRemoved: header("exclamationmark.triangle", .red, "Someone removed the key", "Your recordings are still here, but their key was deleted, so nobody can open them. This does not happen by itself."); fix("Start again", "Deletes the old recordings and learns you again.", "Start again") { e.startOver() }
                case .vaultUnreadable: header("exclamationmark.triangle", .amber, "You are not protected", "The app cannot reach its background service or the keychain."); fix("Check the background service", "Keyboard Fingerprint must be on under Login Items.", "Open settings") { e.openLoginItems() }
                }
            }.padding(20).glowCard(.amber)
        }
    }
    private func fix(_ t: String, _ d: String, _ b: String, _ f: @escaping () -> Void) -> some View { Card { Row("wrench.adjustable", t, d) { Button(b, action: f).buttonStyle(MainButton()) } } }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading("Recorded so far")
            Card {
                HStack(alignment: .top, spacing: 22) {
                    goal("keyboard", "Typing", hoursText(s.typingHours), "of \(Int(Goals.typingHours))h", s.typingHours / Goals.typingHours, togo(Goals.typingHours - s.typingHours))
                    goal("rectangle.and.hand.point.up.left", "Movement", hoursText(s.movementHours), "of \(Int(Goals.movementHours))h", s.movementHours / Goals.movementHours, togo(Goals.movementHours - s.movementHours))
                    goal("clock", "Days", "\(s.days)", "of \(Goals.days)", Double(s.days) / Double(Goals.days), "So it knows good and bad days")
                }.padding(18)
            }
        }
    }
    private func togo(_ h: Double) -> String { h > 0 ? "\(hoursText(h)) to go" : "Enough" }
    private func goal(_ icon: String, _ t: String, _ v: String, _ of: String, _ part: Double, _ foot: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(t, systemImage: icon).font(.small.weight(.medium))
            HStack(alignment: .firstTextBaseline, spacing: 6) { Text(v).font(.title(24)).lineLimit(1).fixedSize(); Text(of).font(.small).foregroundStyle(Color.sub).fixedSize() }
            Bar(value: part, color: Tone.blue.ink)
            Text(foot).font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var first: some View {
        Card { Row(nil, "First training", "When there is enough, you press Train and confirm with Touch ID. After that you are protected.") { Button("Train") { e.page = .training; e.review() }.buttonStyle(MainButton()).disabled(!s.canTrain) } }
    }

    @ViewBuilder private var todo: some View {
        let open = s.devices.filter { $0.kind == .keyboard && !$0.isTrained }
        if s.canTrain || !open.isEmpty || s.recoveryMade == nil || s.guardNeedsApproval {
            VStack(alignment: .leading, spacing: 10) {
                Heading("To do")
                Card {
                    if s.canTrain { Row("waveform", "Train with your new typing", "\(hoursText(s.newTypingHours)) since the last training") { Button("Train") { e.page = .training; e.review() }.buttonStyle(MainButton()) } }
                    ForEach(open) { d in
                        if s.canTrain || d != open.first { Line() }
                        Row("keyboard", "Type more on the \(d.name)", d.hours < Goals.typingHours ? "\(hoursText(Goals.typingHours - d.hours)) to go until it is protected too" : "Enough for a training") { Button("Show") { e.page = .training }.buttonStyle(PlainOutline()) }
                    }
                    if s.recoveryMade == nil { if s.canTrain || !open.isEmpty { Line() }; Row("doc.text", "Make a new recovery code", "The old one is used up") { Button("New code") { e.replaceRecovery() }.buttonStyle(PlainOutline()) } }
                    if s.guardNeedsApproval { if s.canTrain || !open.isEmpty || s.recoveryMade == nil { Line() }; Row("lock.shield", "Allow the background service", "Without it, someone who knows your password can stop the app") { Button("Open settings") { e.openLoginItems() }.buttonStyle(PlainOutline()) } }
                }
            }
        }
    }

    private var apps: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Heading("Your apps"); Spacer(); Button("Change") { e.page = .settings; e.settingsTab = .protection }.buttonStyle(TextLink()) }
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 14) { if s.state == .protected { Badge(tone: .green, icon: "checkmark", text: "Protected") } else { Badge(tone: .grey, icon: "pause.fill", text: "Paused") }; icons(s.recentApps) }
                        Spacer()
                        if !s.settings.ignoredApps.isEmpty { VStack(alignment: .trailing, spacing: 14) { Badge(tone: .grey, icon: "xmark", text: "Ignored"); icons(Array(s.settings.ignoredApps.keys.sorted().prefix(3))) } }
                    }
                    Text(s.recentApps.isEmpty ? "Every app you use" : "And every other app").font(.small).foregroundStyle(Color.sub)
                }.padding(16)
            }
        }
    }
    private func icons(_ ids: [String]) -> some View {
        HStack(alignment: .top, spacing: 14) { ForEach(ids, id: \.self) { id in VStack(spacing: 5) { if let i = appImage(id) { Image(nsImage: i).resizable().frame(width: 34, height: 34) } else { Image(systemName: "app").font(.system(size: 26)).frame(width: 34, height: 34) }; Text(appName(id)).font(.system(size: 11)).lineLimit(1) }.frame(minWidth: 44) } }
    }

    private var devices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Heading("Your devices")
            Card { ForEach(s.devices) { d in if d != s.devices.first { Line() }; DeviceRow(d: d, s: s) } }
        }
    }
    @ViewBuilder private var pausedCard: some View {
        if let until = s.settings.pausedUntil {
            Card { Row("clock", "\(max(1, Int(until.timeIntervalSinceNow / 60))) minutes left", "Then protection starts again by itself") { Button { e.pauseLonger() } label: { TouchLabel("Add 15 min") }.buttonStyle(PlainOutline()) } }
        }
    }
}

struct PauseMenu: View {
    @ObservedObject var e: Engine
    var body: some View {
        Menu { Button("For 15 minutes") { e.pause(15) }; Button("For 1 hour") { e.pause(60) }; Button("Until I lock the Mac") { e.pause(nil) } } label: { TouchLabel("Pause") }
            .menuStyle(.button).buttonStyle(PlainOutline()).menuIndicator(.hidden).fixedSize()
    }
}

struct DeviceRow: View {
    var d: Snapshot.Device, s: Snapshot
    private var icon: String { d.kind == .keyboard ? "keyboard" : d.kind == .trackpad ? "rectangle.and.hand.point.up.left" : "computermouse" }
    private var text: String {
        if d.kind == .keyboard { return d.trainedHours.map { "Trained on \(hoursText($0)) of typing" } ?? "Needs its own learning time: \(hoursText(d.hours)) of \(Int(Goals.typingHours))h so far" }
        guard d.isTrained else { return "\(hoursText(d.hours)) of movement recorded" }
        return s.settings.movementCounts ? "Makes the lock faster, but never locks alone" : "Compared with yours, but does not count for the lock yet"
    }
    var body: some View {
        Row(icon, d.name, text) {
            switch s.state {
            case .paused: Badge(tone: .grey, icon: "pause.fill", text: "Paused")
            case .problem(let p) where p != .accessibility: Badge(tone: .amber, icon: "exclamationmark", text: d.kind == .keyboard ? "Not protected" : "Not recording")
            default:
                if d.kind == .keyboard, d.isTrained, s.isProtecting { Badge(tone: .green, icon: "checkmark", text: "Protected") }
                else if d.kind != .keyboard, d.isTrained { Badge(tone: .grey, icon: s.settings.movementCounts ? "plus" : "eye", text: s.settings.movementCounts ? "Helps typing" : "Only watching") }
                else { Badge(tone: .blue, icon: "waveform", text: "Learning") }
            }
        }
    }
}
