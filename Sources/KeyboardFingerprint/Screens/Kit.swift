import AppKit
import KFBrain
import SwiftUI

// Colours, type and the small parts every screen is built from.

extension Color {
    init(hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    static let page = Color(hex: 0xFDFCFA), side = Color(hex: 0xF3F1EC), ink = Color(hex: 0x1C1B19), sub = Color(hex: 0x5E5A54), hair = Color(hex: 0xE4E1DB)
    static let picked = Color(hex: 0xE5E0D7), night = Color(hex: 0x12151A)
}
enum Tone {
    case blue, green, red, amber, grey
    var ink: Color { Color(hex: [.blue: 0x2A55B8, .green: 0x1B6E46, .red: 0xB3261E, .amber: 0x855200, .grey: 0x5E5A54][self]!) }
    var pale: Color { Color(hex: [.blue: 0xE8EEFB, .green: 0xE3F1E9, .red: 0xFBE9E7, .amber: 0xFBF0D9, .grey: 0xECE9E3][self]!) }
    var soft: Color { Color(hex: [.blue: 0x8FAEF0, .green: 0x7DBB9B, .red: 0xE9B4AF, .amber: 0xE5C27E, .grey: 0xB9B3A8][self]!) }
    var glow: Color { Color(hex: [.blue: 0xD5E1FB, .green: 0xCDE9D9, .red: 0xF7D9D5, .amber: 0xF8E6BF, .grey: 0xE7E3DB][self]!) }
}
extension Font {
    static func title(_ s: CGFloat) -> Font { .system(size: s, weight: .medium, design: .serif) }
    static let body13 = Font.system(size: 13), small = Font.system(size: 12), strong = Font.system(size: 13, weight: .semibold)
}

struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var on
    var wide = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.strong).foregroundStyle(on ? .white : Color.sub).padding(.horizontal, 16).padding(.vertical, 9).frame(maxWidth: wide ? .infinity : nil)
            .background(on ? Color.ink.opacity(c.isPressed ? 0.8 : 1) : Color(hex: 0xDEDAD2), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
    }
}
struct PlainOutline: ButtonStyle {
    var wide = false, tint = Color.ink
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.strong).foregroundStyle(tint).padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: wide ? .infinity : nil)
            .background(c.isPressed ? Color.side : .white, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(hex: 0xCFCAC1))).contentShape(Rectangle())
    }
}
struct TextLink: ButtonStyle {
    var color = Tone.blue.ink
    func makeBody(configuration c: Configuration) -> some View { c.label.font(.strong).foregroundStyle(color).underline().opacity(c.isPressed ? 0.6 : 1).contentShape(Rectangle()) }
}

struct Card<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hair))
    }
}
struct Line: View { var body: some View { Rectangle().fill(Color.hair).frame(height: 1) } }

/// Icon, title, one line of text, something on the right.
struct Row<T: View>: View {
    var icon: String?, title: String, text = "", tint = Color.ink, image: NSImage?
    @ViewBuilder var trailing: T
    init(_ icon: String? = nil, _ title: String, _ text: String = "", tint: Color = .ink, image: NSImage? = nil, @ViewBuilder trailing: () -> T) {
        self.icon = icon; self.title = title; self.text = text; self.tint = tint; self.image = image; self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 14) {
            if let image { Image(nsImage: image).resizable().frame(width: 24, height: 24) } else if let icon { Image(systemName: icon).font(.system(size: 15)).foregroundStyle(tint).frame(width: 22) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.strong).foregroundStyle(Color.ink)
                if !text.isEmpty { Text(text).font(.small).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 12)
            trailing
        }.padding(.horizontal, 16).padding(.vertical, 13)
    }
}
extension Row where T == EmptyView {
    init(_ icon: String? = nil, _ title: String, _ text: String = "", tint: Color = .ink) { self.init(icon, title, text, tint: tint) { EmptyView() } }
}

struct Badge: View {
    var tone: Tone, icon: String, text: String
    var body: some View {
        HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 9, weight: .bold)); Text(text).font(.system(size: 11.5, weight: .semibold)) }
            .foregroundStyle(tone.ink).padding(.horizontal, 9).padding(.vertical, 4).background(tone.pale, in: Capsule()).fixedSize()
    }
}
struct IconTile: View {
    var icon: String, tone: Tone, size: CGFloat = 46
    var body: some View { Image(systemName: icon).font(.system(size: size * 0.44, weight: .medium)).foregroundStyle(tone.ink).frame(width: size, height: size).background(tone.pale, in: RoundedRectangle(cornerRadius: size * 0.28)) }
}
struct Heading: View { var text: String; init(_ t: String) { text = t }; var body: some View { Text(text).font(.strong).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader) } }
struct Bar: View {
    var value: Double, color: Color
    var body: some View {
        GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color(hex: 0xE7E3DC)); Capsule().fill(color).frame(width: max(0, min(1, value)) * g.size.width) } }.frame(height: 5)
    }
}

/// The owner's last keys as a soft wave: tall = held longer, dots = pause.
struct Wave: View {
    var rhythm: [Double], tone: Tone
    static let example: [Double] = (0..<44).map { (k: Int) -> Double in
        guard k % 11 <= 8 else { return 0 }
        let x = Double(k), a: Double = abs(sin(x * 0.61)), b: Double = 0.75 + 0.25 * cos(x * 2.3)
        return 0.045 + 0.075 * a * b
    }
    var body: some View {
        Canvas { c, s in
            let n = 44, step = s.width / CGFloat(n), v = Array(repeating: 0, count: max(0, n - rhythm.count)) + rhythm.suffix(n)
            for (i, h) in v.enumerated() {
                let x: CGFloat = (CGFloat(i) + 0.5) / CGFloat(n), edge: CGFloat = min(x, 1 - x), fade: CGFloat = min(1, edge / 0.14)
                let part: CGFloat = min(1, CGFloat(h) / 0.14), hgt: CGFloat = h <= 0 ? 5 : max(6, part * s.height)
                let color = (x > 0.38 && x < 0.62 ? tone.ink : tone.soft).opacity(Double(fade) * (h <= 0 ? 0.55 : 1))
                c.fill(Path(roundedRect: CGRect(x: x * s.width - 2.5, y: (s.height - hgt) / 2, width: min(5, step * 0.6), height: hgt), cornerRadius: 2.5),
                       with: .color(color))
            }
        }.accessibilityHidden(true)
    }
}
/// A pointer path that ends in a small arrow.
struct Trail: View {
    var points: [Explanation.Point], tone: Tone
    static let example: [Explanation.Point] = (0...60).map { (i: Int) -> Explanation.Point in
        let t = Double(i) / 60, y: Double = 26 * sin(t * 6.6) * (1 - 0.25 * t)
        return Explanation.Point(x: t * 240, y: y)
    }
    var body: some View {
        Canvas { c, s in
            guard points.count > 2 else { return }
            let xs = points.map(\.x), ys = points.map(\.y), pad: Double = 12, sw = Double(s.width), sh = Double(s.height)
            let w = max(xs.max()! - xs.min()!, 1), h = max(ys.max()! - ys.min()!, 1)
            let k: Double = min((sw - 2 * pad) / w, (sh - 2 * pad) / h, 3)
            let ox: Double = (sw - w * k) / 2, oy: Double = (sh - h * k) / 2, x0 = xs.min()!, y0 = ys.min()!
            let p = points.map { (q: Explanation.Point) -> CGPoint in CGPoint(x: ox + (q.x - x0) * k, y: oy + (q.y - y0) * k) }
            var path = Path(); path.addLines(p)
            c.stroke(path, with: .linearGradient(Gradient(colors: [tone.soft.opacity(0.25), tone.soft, tone.ink]), startPoint: p.first!, endPoint: p.last!), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            let e = p.last!
            var a = Path(); a.addLines([e, CGPoint(x: e.x + 4, y: e.y + 15), CGPoint(x: e.x + 7.5, y: e.y + 9.5), CGPoint(x: e.x + 14, y: e.y + 8.5)]); a.closeSubpath()
            c.fill(a, with: .color(tone.ink))
        }.accessibilityHidden(true)
    }
}
struct Both: View {
    var rhythm: [Double], path: [Explanation.Point], tone: Tone, left: String, right: String
    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(spacing: 10) { Wave(rhythm: rhythm, tone: tone).frame(height: 52); Text(left) }.frame(maxWidth: .infinity)
            VStack(spacing: 10) { Trail(points: path, tone: tone).frame(height: 52); Text(right) }.frame(width: 170)
        }.font(.small.weight(.medium)).foregroundStyle(Color.sub)
    }
}
struct Glow: View {
    var tone: Tone
    var body: some View { RadialGradient(colors: [tone.glow, tone.glow.opacity(0.35), .white], center: UnitPoint(x: 0.5, y: 1.15), startRadius: 0, endRadius: 420) }
}
extension View {
    func glowCard(_ t: Tone) -> some View { background(Glow(tone: t)).clipShape(RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.hair)) }
}

struct TouchLabel: View { var text: String; init(_ t: String) { text = t }; var body: some View { HStack(spacing: 7) { Image(systemName: "touchid").font(.system(size: 13)); Text(text) } } }

/// Six boxes, checked after the last digit.
struct CodeField: View {
    @Binding var text: String
    var length = 6
    @FocusState private var focused: Bool
    var body: some View {
        ZStack {
            TextField("Code", text: $text).textFieldStyle(.plain).focused($focused).opacity(0.02).onChange(of: text) { _, n in let d = String(n.filter(\.isNumber).prefix(length)); if d != n { text = d } }
            CodeBoxes(text: text, dark: false).allowsHitTesting(false)
        }.frame(width: 232, height: 40).contentShape(Rectangle()).onTapGesture { focused = true }.onAppear { focused = true }
    }
}
struct CodeBoxes: View {
    var text: String, dark: Bool
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<6, id: \.self) { i in
                Text(i < text.count ? String(Array(text)[i]) : " ").font(.system(size: 17, weight: .semibold).monospacedDigit()).foregroundStyle(dark ? .white : Color.ink)
                    .frame(width: 32, height: 38).background(dark ? Color.white.opacity(0.07) : .white, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(dark ? Color.white.opacity(0.22) : Color(hex: 0xCFCAC1))).padding(.trailing, i == 2 ? 8 : 0)
            }
        }
    }
}
struct QRCode: View {
    var text: String
    var body: some View {
        if let f = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8), "inputCorrectionLevel": "M"]), let o = f.outputImage, let g = CIContext().createCGImage(o, from: o.extent) {
            Image(decorative: g, scale: 1).interpolation(.none).resizable().aspectRatio(1, contentMode: .fit)
        }
    }
}
func appImage(_ id: String) -> NSImage? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) } }
func appName(_ id: String) -> String { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id }
