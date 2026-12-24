import SwiftUI

extension Color {
    private static func pair(_ light: UInt32, _ dark: UInt32, _ la: Double = 1, _ da: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let d = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let v = d ? dark : light
            return NSColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: d ? da : la)
        })
    }
    static let bg = pair(0xFFFFFF, 0x1C1C1E)
    static let side = pair(0xF5F5F7, 0x262628)
    static let ink = pair(0x1D1D1F, 0xF2F2F5)
    static let muted = pair(0x6E6E73, 0xA1A1A8)
    static let edge = pair(0xE1E1E5, 0x37373A)
    static let hairline = pair(0x000026, 0xF5F5FF, 0.08, 0.08)
    static let hover = pair(0x000000, 0xFFFFFF, 0.05, 0.07)
    static let field = pair(0x000000, 0xFFFFFF, 0.05, 0.08)
    static let chosen = pair(0x000000, 0xFFFFFF, 0.08, 0.12)
    static let up = pair(0x1B8040, 0x4CD673)
    static let down = pair(0xD0021B, 0xFF7B74)

    static func trend(_ v: Double?) -> Color { (v ?? 0) > 0 ? .up : (v ?? 0) < 0 ? .down : .muted }
}

/// A borderless button that shows a soft fill under the pointer.
struct SoftButton: ButtonStyle {
    var on = false
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(on ? Color.ink : .muted)
            .background(on || configuration.isPressed ? Color.chosen : over ? .hover : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect(cornerRadius: 6))
            .onHover { over = $0 }
    }
}

struct IconButton: View {
    var icon: String, help: String, on = false
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 13, weight: .medium)).frame(width: 28, height: 28) }
            .buttonStyle(SoftButton(on: on)).help(help).accessibilityLabel(help)
    }
}

let barHeight: CGFloat = 52
