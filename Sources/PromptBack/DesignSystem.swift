import AppKit
import SwiftUI

enum PromptBackDesign {
    // Median sRGB samples from the approved charcoal tile and cream mark.
    private static let charcoalHex: UInt32 = 0x353531
    private static let creamHex: UInt32 = 0xFDF0DC
    static let charcoal = sRGB(charcoalHex)
    static let cream = sRGB(creamHex)

    // Neutral black and white (2026-12-13, Kelly's preference over warm grays and cream), with a
    // soft black (#1C1C1C) rather than pure black: white cards on a light neutral gray in light
    // mode, charcoal surfaces with off-white text in dark. Highlights stay neutral gray.
    static let softBlack = Color(nsColor: sRGB(0x1C1C1C))
    static let canvas = color(0xF5F5F5, 0x181818)
    static let surface = color(0xFFFFFF, 0x202020)
    static let inset = color(0xEDEDED, 0x2B2B2B)
    static let text = Color(nsColor: readingInk)
    static let muted = Color(nsColor: readingMuted)
    static let border = color(0xE3E3E3, 0x343434)
    static let action = color(0x1C1C1C, 0xF0F0F0)
    static let onAction = color(0xFFFFFF, 0x1C1C1C)
    static let accent = color(0x1C1C1C, 0xF0F0F0)
    static let accentSoft = color(0xEDEDED, 0x2B2B2B)
    static let success = color(0x1F6B4F, 0x7FD1B6)
    static let attention = color(0x9A5B13, 0xF2C27C)
    static let danger = color(0xB3261E, 0xFF9A92)
    static let sentence = adaptive(0xEDEDED, 0x2E2E2E)
    static let word = adaptive(0xCFCFCF, 0x505050)
    static let readingInk = adaptive(0x1C1C1C, 0xF0F0F0)
    static let readingMuted = adaptive(0x737373, 0x9E9E9E)

    enum Space {
        static let xSmall: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let xLarge: CGFloat = 24
        static let xxLarge: CGFloat = 32
    }

    enum Radius {
        static let chip: CGFloat = 6
        static let control: CGFloat = 9
        static let card: CGFloat = 14
    }

    static let display = Font.system(size: 27, weight: .semibold, design: .serif)
    static let section = Font.system(.headline)
    static let body = Font.system(.callout)
    static let detail = Font.system(.caption)
    static let readerSize: CGFloat = 15
    static let readerLineSpacing: CGFloat = 5
    static let panelWidth: CGFloat = 444
    static let panelMinHeight: CGFloat = 520

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: adaptive(light, dark))
    }

    private static func adaptive(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            sRGB(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
    }

    private static func sRGB(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xff) / 255,
            green: CGFloat((value >> 8) & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255,
            alpha: 1
        )
    }
}

struct PromptBackCard: ViewModifier {
    let fill: Color

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: PromptBackDesign.Radius.card))
            .overlay {
                RoundedRectangle(cornerRadius: PromptBackDesign.Radius.card)
                    .strokeBorder(PromptBackDesign.border)
                    .allowsHitTesting(false)
            }
    }
}

struct PromptBackButtonStyle: ButtonStyle {
    enum Kind: Equatable { case primary, secondary, quiet }

    var kind: Kind = .secondary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let design = PromptBackDesign.self
        let shape = RoundedRectangle(cornerRadius: design.Radius.control)
        return configuration.label
            .foregroundStyle(kind == .primary ? design.onAction : design.text)
            .background(kind == .primary ? design.action : kind == .secondary ? design.inset : .clear, in: shape)
            .overlay {
                if configuration.isPressed {
                    shape.fill((kind == .primary ? design.onAction : design.text).opacity(0.14))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.42)
    }
}

struct PromptBackIconButton: View {
    let symbol: String
    let title: String
    var kind: PromptBackButtonStyle.Kind = .quiet
    var size: CGFloat = 30
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: kind == .primary ? 15 : 12, weight: .semibold))
                .frame(width: size, height: size)
        }
        .buttonStyle(PromptBackButtonStyle(kind: kind == .quiet && hovered ? .secondary : kind))
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

struct PromptBackNotice<Accessory: View>: View {
    let symbol: String
    let title: String
    let detail: String
    var tone = PromptBackDesign.muted
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .top, spacing: PromptBackDesign.Space.medium) {
            Image(systemName: symbol)
                .foregroundStyle(tone)
                .frame(width: 17)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PromptBackDesign.Space.xSmall) {
                Text(title).font(PromptBackDesign.body.weight(.semibold))
                Text(detail).font(PromptBackDesign.detail).foregroundStyle(PromptBackDesign.muted)
                accessory()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(PromptBackDesign.Space.medium)
        .modifier(PromptBackCard(fill: PromptBackDesign.surface))
    }
}

struct PromptBackBrandMark: View {
    private static let icon = Bundle.main.url(forResource: "PromptBack", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Group {
            if let icon = Self.icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(nsColor: PromptBackDesign.cream))
                    .frame(width: 31, height: 31)
                    .background(Color(nsColor: PromptBackDesign.charcoal), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .frame(width: 39, height: 39)
        .accessibilityHidden(true)
    }
}
