import AppKit
import SwiftUI

/// The mascot's colours, laid out like Hadès: dark ground, rounded cards, pill buttons.
enum Theme {
    /// Same black as the background of the mascot pictures, so they blend in.
    static let background = Color(hex: 0x101010)
    static let card = Color(hex: 0x1C2038)
    static let raised = Color(hex: 0x272C4A)
    static let border = Color.white.opacity(0.10)
    static let accent = Color(hex: 0xF0BD45)
    /// Text on the accent colour.
    static let ink = Color(hex: 0x1C1608)
    static let cyan = Color(hex: 0x5CCBDB)
    static let warning = Color(hex: 0xF29A56)
    static let danger = Color(hex: 0xF0736A)

    static func picture(_ name: String) -> NSImage {
        Bundle.main.url(forResource: name, withExtension: "jpg").flatMap(NSImage.init(contentsOf:))
            ?? NSImage()
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

extension View {
    func card(padding: CGFloat = 20) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.border))
    }

    /// Coloured banner above the content.
    func notice(_ color: Color) -> some View {
        self.padding(.horizontal, 16).padding(.vertical, 10)
            .background(color.opacity(0.12), in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(color.opacity(0.35)))
    }

    /// Ground of the window and of every sheet.
    func themed() -> some View {
        self.buttonStyle(PillButtonStyle())
            .tint(Theme.accent)
            .background(Theme.background)
            .preferredColorScheme(.dark)
    }

    func pageTitle() -> some View {
        self.font(.system(size: 28, weight: .semibold)).tracking(-0.6)
    }
}

struct PillButtonStyle: ButtonStyle {
    var primary = false
    var color: Color?

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, primary: primary, color: color)
    }

    private struct Pill: View {
        let configuration: Configuration
        let primary: Bool
        let color: Color?
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(primary ? Theme.ink : color ?? .white)
                .background(primary ? Theme.accent : Color.white.opacity(0.06), in: .capsule)
                .overlay(Capsule().strokeBorder(primary ? .clear : Theme.border))
                .contentShape(.capsule)
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
        }
    }
}
