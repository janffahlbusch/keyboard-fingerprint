import KFCore
import SwiftUI

/// One question that fills the window until it is answered.
struct QuestionView: View {
    @ObservedObject var e: Engine
    var q: Question
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            switch q {
            case .wasThatYou(let id): wasThatYou(id)
            case .someoneElse: someoneElse
            case .newFinger: newFinger
            case .newKeyboard(let id, let name): newKeyboard(id, name)
            }
        }.frame(maxWidth: 440, maxHeight: .infinity, alignment: .topLeading).padding(.top, 60).padding(.bottom, 34).frame(maxWidth: .infinity)
    }
    private func head(_ i: String, _ t: Tone, _ a: String, _ b: String) -> some View { VStack(alignment: .leading, spacing: 18) { IconTile(icon: i, tone: t, size: 50); VStack(alignment: .leading, spacing: 8) { Text(a).font(.title(28)).accessibilityAddTraits(.isHeader); Text(b).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true) } } }
    private func fact(_ a: String, _ b: String) -> some View { HStack { Text(a).foregroundStyle(Color.sub); Spacer(); Text(b).font(.strong) }.padding(16) }

    @ViewBuilder private func wasThatYou(_ id: UUID) -> some View {
        let x = e.now.activity.first { $0.id == id }
        head("touchid", .grey, "Was that you typing?", "Just before the screen locked. Your answer decides what the app learns.")
        Card {
            fact("When", x.map { "\(dayText($0.date)), \(timeText(Date(timeIntervalSince1970: $0.from ?? 0))) to \(timeText(Date(timeIntervalSince1970: $0.to ?? 0)))" } ?? ""); Line()
            fact("App", x?.app ?? ""); Line()
            fact("Keyboard", e.now.settings.keyboards[x?.keyboard ?? ""] ?? "")
        }
        Text("If it was you, the app learns from it and is a bit slower to lock. If not, it is never used for training.").font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
        Button("See what was different") { e.question = nil; e.page = .activity; e.openEntry = id }.buttonStyle(TextLink())
        Spacer()
        HStack(spacing: 12) { Button("No, someone else") { e.answer(id, .someoneElse) }.buttonStyle(PlainOutline(wide: true)); Button("Yes, that was me") { e.answer(id, .owner) }.buttonStyle(MainButton(wide: true)) }
    }
    @ViewBuilder private var someoneElse: some View {
        head("lock", .red, "Someone else used your Mac", "That typing is kept in your activity and never used for training.")
        Card {
            Row("lock", "Change your Mac password", "They got past the login screen, so they may know it.") { Button("Open") { e.open("x-apple.systempreferences:com.apple.Users-Groups-Settings.extension") }.buttonStyle(PlainOutline()) }; Line()
            Row("touchid", "Check your fingerprints", "Make sure nobody added one.") { Button("Open") { e.open("x-apple.systempreferences:com.apple.Touch-ID-Settings.extension") }.buttonStyle(PlainOutline()) }
        }
        Spacer()
        Button("Done") { e.question = nil }.buttonStyle(MainButton(wide: true))
    }
    @ViewBuilder private var newFinger: some View {
        head("exclamationmark.triangle", .amber, "The fingerprints changed", "Someone added or removed one. Touch ID stays off in this app until you have checked it.")
        Card { VStack(alignment: .leading, spacing: 12) { Text("1. Open Touch ID in System Settings."); Text("2. Delete every finger that is not yours. Not sure? Delete all and add yours again.").fixedSize(horizontal: false, vertical: true); Text("3. Come back and confirm with your auth app.") }.padding(18) }
        Button("Open System Settings") { e.open("x-apple.systempreferences:com.apple.Touch-ID-Settings.extension") }.buttonStyle(PlainOutline())
        Spacer()
        HStack(spacing: 12) { Button("Later") { e.question = nil }.buttonStyle(PlainOutline(wide: true)); Button("All fingers are mine now") { e.confirmFingers() }.buttonStyle(MainButton(wide: true)) }
    }
    @ViewBuilder private func newKeyboard(_ id: String, _ name: String) -> some View {
        head("keyboard", .blue, "Is the \(name) yours?", "The app does not know how you type on it yet, so nobody is checked on this keyboard.")
        Card { Row("plus", "Add it", "It learns your typing on it. After about \(Int(Goals.typingHours)) hours you can train."); Line(); Row("clock", "Use it once", "Nothing is recorded. It asks again next time.") }
        Spacer()
        HStack(spacing: 12) { Button("Use it once") { e.allowOnce(id) }.buttonStyle(PlainOutline(wide: true)); Button { e.addKeyboard(id, name) } label: { TouchLabel("Add keyboard") }.buttonStyle(MainButton(wide: true)) }
    }
}
