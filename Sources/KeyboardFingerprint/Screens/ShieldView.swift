import LocalAuthentication
import LocalAuthenticationEmbeddedUI
import SwiftUI

struct ShieldView: View {
    @ObservedObject var model: ShieldModel
    /// The controls are only on the first screen, the others are just covered.
    var main = true
    var body: some View {
        ZStack {
            Color.night
            RadialGradient(colors: [Color(hex: 0x24376B).opacity(0.75), .clear], center: UnitPoint(x: 0.5, y: 1.1), startRadius: 0, endRadius: 700)
            if main { VStack(spacing: 16) { content }.foregroundStyle(.white).frame(maxWidth: 460).multilineTextAlignment(.center) }
            if main { VStack(spacing: 6) {
                Spacer()
                if model.isTest { Button("Close the test") { model.close() }.buttonStyle(Night()) }
                if let at = model.releasesAt { TimelineView(.periodic(from: .now, by: 1)) { t in Text("Test build: goes away by itself in \(max(0, Int(at.timeIntervalSince(t.date)))) s").font(.small).foregroundStyle(.white.opacity(0.5)) } }
            }.padding(.bottom, 40) }
        }.ignoresSafeArea().environment(\.colorScheme, .dark)
    }
    private func text(_ t: String, _ d: String) -> some View { VStack(spacing: 10) { Text(t).font(.title(30)).accessibilityAddTraits(.isHeader); Text(d).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true) } }
    @ViewBuilder private var content: some View {
        switch model.mode {
        case .touchID:
            Group { if let c = model.context { TouchIDIcon(context: c).id(ObjectIdentifier(c)) } else { Image(systemName: "touchid").font(.system(size: 34, weight: .light)) } }.frame(width: 72, height: 72).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12)))
            if let k = model.newKeyboard { text("New keyboard connected", "Put your finger on Touch ID to use the \(k). The screen stays locked until then.") } else { text("This Mac is locked", "Put your finger on Touch ID to go on. The Mac password does not work here.") }
            Button("Use a code instead") { model.show(.authCode) }.buttonStyle(Night())
        case .authCode, .newFinger:
            if model.mode == .newFinger { Image(systemName: "exclamationmark.triangle").font(.system(size: 28)).foregroundStyle(Color(hex: 0xE9BE62)); text("Touch ID is off for now", "The fingerprints on this Mac were changed. Type the code from your auth app instead.") } else { text("Type the code", "Open the auth app on your phone and type the six digits.") }
            CodeBoxes(text: model.typed, dark: true).padding(.vertical, 6)
            status("Checked after the last digit.")
            HStack(spacing: 22) { if model.mode == .authCode, model.touchIDAllowed { Button("Use Touch ID") { model.show(.touchID) } }; Button("Use the recovery code") { model.show(.recovery) } }.buttonStyle(TextLink(color: .white))
        case .recovery:
            text("Type your recovery code", "The one you put on paper during setup. It works once, then you make a new one.")
            HStack(spacing: 10) { ForEach(0..<4, id: \.self) { i in
                let a = Array(model.typed), part = String(a[min(i * 4, a.count)..<min(i * 4 + 4, a.count)])
                Text(part.padding(toLength: 4, withPad: "·", startingAt: 0)).font(.system(size: 19, weight: .medium, design: .monospaced)).padding(.horizontal, 12).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.22)))
            } }.padding(.vertical, 6)
            status("Checked after the last letter.")
            Button("Use the auth app") { model.show(model.touchIDAllowed ? .authCode : .newFinger) }.buttonStyle(TextLink(color: .white))
        }
    }
    private func status(_ t: String) -> some View { Text(model.message.isEmpty ? t : model.message).font(.small).foregroundStyle(model.message.isEmpty ? .white.opacity(0.6) : Color(hex: 0xF0A9A3)) }
}
private struct Night: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.font(.strong).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 9).background(.white.opacity(c.isPressed ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.25))).contentShape(Rectangle()) }
}
/// Apple's own Touch ID symbol, inside our window, so no system dialog is needed.
private struct TouchIDIcon: NSViewRepresentable {
    var context: LAContext
    func makeNSView(context c: Context) -> LAAuthenticationView { LAAuthenticationView(context: context, controlSize: .large) }
    func updateNSView(_ v: LAAuthenticationView, context c: Context) {}
}
