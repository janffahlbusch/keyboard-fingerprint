import KFCore
import KFSecurity
import SwiftUI

struct SetupView: View {
    @ObservedObject var e: Engine
    var step: SetupStep
    @State private var onPaper = false
    @State private var problem: String?
    private var s: Snapshot { e.now }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) { ForEach(SetupStep.allCases, id: \.self) { x in
                VStack(alignment: .leading, spacing: 7) { Capsule().fill(x.rawValue <= step.rawValue ? Color.ink : Color(hex: 0xDAD6CE)).frame(height: 3); Text(x.title).font(.system(size: 11.5, weight: x == step ? .semibold : .regular)).foregroundStyle(x == step ? Color.ink : .sub) }
            } }.padding(.bottom, 30).accessibilityElement(children: .ignore).accessibilityLabel("Step \(step.rawValue + 1) of 6: \(step.title)")
            ScrollView { VStack(alignment: .leading, spacing: 20) { content }.frame(maxWidth: .infinity, alignment: .leading).padding(1) }
            buttons.padding(.top, 16)
        }.padding(.horizontal, 70).padding(.top, 48).padding(.bottom, 34).frame(maxWidth: 700).frame(maxWidth: .infinity)
    }
    private func head(_ t: String, _ d: String) -> some View { VStack(alignment: .leading, spacing: 8) { Text(t).font(.title(28)).accessibilityAddTraits(.isHeader); Text(d).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true) } }

    @ViewBuilder private var content: some View {
        switch step {
        case .install:
            head("Your Mac learns how you type and move", "If someone else sits down and types, the screen locks. Even if they know your password.")
            Both(rhythm: Wave.example, path: Trail.example, tone: .blue, left: "How you type", right: "How you move").padding(22).glowCard(.blue)
            Card {
                Row("lock", "Runs from the moment the Mac starts", Signature.ownTeam() != nil ? "It is installed as a system service, so it cannot just be closed." : "It comes back if someone closes it."); Line()
                Row("person", "Best with a separate admin account", "Then your everyday password cannot remove the app."); Line()
                Row("doc.text", "Stays on this Mac", "No account, no server, no email.")
            }
            if let problem { Text(problem).font(.small).foregroundStyle(Tone.amber.ink) }
        case .permissions:
            head(s.usesGuard || !s.guardNeedsApproval ? "Allow two things" : "Allow three things", "macOS asks you for each. The app cannot work without them.")
            Card {
                // Accessibility first: it includes Input Monitoring, and macOS refuses that one while Accessibility is off.
                Row("macwindow", "Accessibility", "To cover the screen and block keys while it is locked") { allowed(s.accessibility) { e.askAccessibility() } }; Line()
                Row("keyboard", "Input Monitoring", "To see which keys you press and when. Usually comes with Accessibility") { allowed(s.inputMonitoring) { e.askInputMonitoring() } }
                if s.guardNeedsApproval { Line(); Row("lock.shield", "Background service", "To keep the app running and your data locked away") { allowed(false) { e.openLoginItems() } } }
            }
            Text("Is Keyboard Fingerprint missing in a list? Click + under the list and choose it from your Applications folder.").font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Tone.amber.ink)
                VStack(alignment: .leading, spacing: 4) { Text("What is saved").font(.strong); Text("Which keys you press and when, and how you move the pointer. In order, keys can reveal what you wrote. That is why it is saved encrypted and never leaves this Mac.").font(.small).fixedSize(horizontal: false, vertical: true) }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Tone.amber.pale, in: RoundedRectangle(cornerRadius: 12))
        case .fingers:
            head("Only your fingers?", "Everyone with a saved fingerprint can unlock the screen. Check that they are all yours.")
            Card {
                VStack(spacing: 12) {
                    Image(systemName: "touchid").font(.system(size: 38, weight: .light)).padding(.top, 10)
                    Text(!s.touchIDAvailable ? "Touch ID is not available" : s.fingerCount.map { "\($0) \($0 == 1 ? "fingerprint" : "fingerprints") on this Mac" } ?? "Your fingerprints on this Mac").font(.title(20))
                    Text(s.touchIDAvailable ? "The app remembers this set. If a finger is added later, Touch ID stops working in the app until you check it." : "You unlock with your auth app instead. You can add a fingerprint later.").font(.small).foregroundStyle(Color.sub).multilineTextAlignment(.center).frame(maxWidth: 340)
                }.frame(maxWidth: .infinity).padding(22)
            }
            HStack { Spacer(); Button("Look at them in System Settings") { e.open("x-apple.systempreferences:com.apple.Touch-ID-Settings.extension") }.buttonStyle(PlainOutline()); Spacer() }
        case .authApp:
            head("Add your auth app", "Your second way in, if Touch ID does not work. Keep it on your phone only, not on this Mac.")
            AuthAppCard(e: e) { e.newSecret = nil; if e.newRecovery == nil { e.makeRecovery() }; e.setup = .recovery }
        case .recovery:
            head("Put this code on paper", "It helps if you lose your phone and Touch ID does not work. You see it only this once.")
            RecoveryCard(code: e.newRecovery ?? "")
            Toggle("I have it on paper, and not next to this Mac", isOn: $onPaper).toggleStyle(.checkbox)
        case .test:
            head("See the lock screen once", "So you know what it looks like when it happens. Open it, then unlock it with your finger.")
            VStack(spacing: 10) { Image(systemName: "touchid").font(.system(size: 28, weight: .light)); Text("This Mac is locked").font(.title(18)) }.foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 170).background(Color.night, in: RoundedRectangle(cornerRadius: 12))
            Card { Row("waveform", "Then the learning starts", "Nothing locks during that time. Until it is done, nobody else should use this Mac.") }
        }
    }
    @ViewBuilder private func allowed(_ on: Bool, _ f: @escaping () -> Void) -> some View { if on { Badge(tone: .green, icon: "checkmark", text: "Allowed") } else { Button("Open settings", action: f).buttonStyle(PlainOutline()) } }

    private var buttons: some View {
        HStack {
            if step != .install { Button("Back") { e.setup = SetupStep(rawValue: step.rawValue - 1) }.buttonStyle(.plain).font(.strong) }
            Spacer()
            switch step {
            case .install: Button(problem == nil ? "Install" : "Continue anyway") { if problem == nil { problem = e.installServices(); e.refresh(); if problem != nil { return } }; e.setup = .permissions }.buttonStyle(MainButton())
            case .permissions: Button("Continue") { e.setup = .fingers }.buttonStyle(MainButton()).disabled(!s.inputMonitoring)
            case .fingers: Button { s.touchIDAvailable ? e.confirmSetupFingers() : (e.setup = .authApp) } label: { if s.touchIDAvailable { TouchLabel("Yes, all mine") } else { Text("Continue") } }.buttonStyle(MainButton())
            case .authApp: EmptyView()
            case .recovery: Button("Continue") { e.setup = .test }.buttonStyle(MainButton()).disabled(!onPaper)
            case .test: Button("Skip the test") { e.finishSetup() }.buttonStyle(PlainOutline()); Button("Show it") { e.testShield() }.buttonStyle(MainButton())
            }
        }
    }
}

struct AuthAppCard: View {
    @ObservedObject var e: Engine
    var done: () -> Void
    @State private var code = ""
    @State private var wrong = false
    @State private var byHand = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Card {
                HStack(spacing: 24) {
                    if let k = e.newSecret { QRCode(text: TOTP.provisioningURI(secret: k, account: Host.current().localizedName ?? "Mac")).padding(8).frame(width: 150, height: 150).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.hair)).accessibilityLabel("Code to scan with the auth app") }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("1. Scan the code with your auth app").font(.strong); Text("2. Type the six digits it shows").font(.strong)
                        CodeField(text: $code).onChange(of: code) { _, n in if n.count == 6 { if e.finishAuthApp(n) { done() } else { wrong = true; code = "" } } else if !n.isEmpty { wrong = false } }
                        Text(wrong ? "That code does not fit. Try the next one." : "Checked after the last digit.").font(.small).foregroundStyle(wrong ? Tone.red.ink : Color.sub)
                    }
                }.padding(20)
            }
            if byHand, let k = e.newSecret { Text(stride(from: 0, to: 32, by: 4).map { i in let b = Array(Base32.encode(k)); return String(b[i..<min(i + 4, b.count)]) }.joined(separator: " ")).font(.system(size: 13, design: .monospaced)).textSelection(.enabled) }
            else { Button("I cannot scan the code") { byHand = true }.buttonStyle(TextLink(color: .ink)) }
        }.onAppear { if e.newSecret == nil { e.makeSecret() } }
    }
}

struct RecoveryCard: View {
    var code: String
    private var lines: String { let p = code.split(separator: "-"); return p.count == 4 ? "\(p[0])-\(p[1])\n\(p[2])-\(p[3])" : code }
    var body: some View {
        Card {
            Text(lines).font(.system(size: 21, weight: .medium, design: .monospaced)).lineSpacing(6).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(26)
            Line()
            HStack { Spacer(); Button { printCode() } label: { Label("Print", systemImage: "printer") }.buttonStyle(PlainOutline()); Spacer() }.padding(12)
        }
    }
    private func printCode() {
        let v = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        v.string = "Keyboard Fingerprint\nRecovery code\n\n\(lines)\n\nKeep this away from the Mac. It works once."
        v.font = .monospacedSystemFont(ofSize: 16, weight: .regular)
        NSPrintOperation(view: v).run()
    }
}
