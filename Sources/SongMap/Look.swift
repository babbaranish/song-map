import SwiftUI

enum Look {
    private static func dual(_ light: NSColor, _ dark: NSColor) -> NSColor { NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light } }
    private static func hex(_ v: Int) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
    /// Muted on purpose: the owner found bright red with white text too harsh. Small areas only (play button, outlines), never a bar.
    static let red = dual(hex(0xB3202C), hex(0x9E2A33))
    static let onRed = Color(hex(0xF3E9E6))
    static let moveTime = 0.5
    static let move = Animation.timingCurve(0.16, 1, 0.3, 1, duration: moveTime)
    static let paper = Color(dual(hex(0xF7F5F2), hex(0x161616)))
    static let ink = Color(dual(hex(0x1E1C1B), hex(0xD6D1CC)))
    static let rule = Color(dual(hex(0xCFCAC4), hex(0x3A3836)))
    /// Hiragino Sans: the compact gothic of Japanese shop pages, on every Mac.
    static func nsFont(_ size: CGFloat, _ weight: String) -> NSFont { NSFont(name: "HiraginoSans-\(weight)", size: size) ?? .systemFont(ofSize: size, weight: weight == "W8" ? .black : .semibold) }
    static func font(_ size: CGFloat, _ weight: String = "W6") -> Font { Font(nsFont(size, weight)) }
}

/// Flat red (or ruled) rectangle, the only button shape in the app.
struct Block: ButtonStyle {
    var filled = true
    func makeBody(configuration c: Configuration) -> some View { Face(c: c, filled: filled) }
    struct Face: View {
        let c: Configuration, filled: Bool
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            c.label.font(Look.font(13)).lineLimit(1).padding(.horizontal, 14).frame(height: 32)
                .foregroundStyle(filled ? Look.onRed : Look.ink)
                .background(filled ? Color(Look.red) : Look.paper)
                .overlay { Rectangle().strokeBorder(filled ? .clear : (over ? Look.ink : Look.rule), lineWidth: 2) }
                .overlay { Color.black.opacity(c.isPressed ? 0.25 : filled && over ? 0.12 : 0) }
                .opacity(enabled ? 1 : 0.45).contentShape(.rect).onHover { over = $0 }
        }
    }
}

/// A titled sheet of paper over the wall, with a close button. Esc closes it too.
struct Panel<Content: View>: View {
    let title: String, width: CGFloat, close: () -> Void
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(Look.font(20, "W8")).lineLimit(1)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30).contentShape(.rect) }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Close")
            }
            .padding(.leading, 18).padding(.trailing, 8).frame(height: 48)
            Look.rule.frame(height: 1)
            content
        }
        .frame(width: width).background(Look.paper).foregroundStyle(Look.ink).overlay { Rectangle().strokeBorder(Look.rule, lineWidth: 2) }
    }
}
