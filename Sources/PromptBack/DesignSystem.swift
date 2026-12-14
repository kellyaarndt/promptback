import AppKit
import SwiftUI

enum PromptBackDesign {
    // Median sRGB samples from the approved charcoal tile and cream mark.
    private static let charcoalHex: UInt32 = 0x272724 // the icon's tile as it renders (measured on screen 2026-12-13); an earlier #353531 was a mis-sample
    private static let creamHex: UInt32 = 0xFDF0DC
    static let charcoal = sRGB(charcoalHex)
    static let cream = sRGB(creamHex)

    // Cream and charcoal from the app icon (restored 2026-12-13 after trying pure black
    // and white). Light mode is cream with warm white cards and charcoal ink; dark mode is
    // charcoal with cream ink. The hub's hero card is charcoal with cream text in both.
    static let canvas = color(creamHex, charcoalHex)
    static let surface = color(0xFFFAF2, 0x1E1E1C)
    static let inset = color(0xEFE2CE, 0x37372F)
    static let text = Color(nsColor: readingInk)
    static let muted = Color(nsColor: readingMuted)
    static let border = color(0xDACBB4, 0x48473F)
    static let action = color(charcoalHex, creamHex)
    static let onAction = color(creamHex, charcoalHex)
    static let accent = color(charcoalHex, creamHex)
    static let accentSoft = color(0xEFE2CE, 0x37372F)
    static let heroFill = Color(nsColor: charcoal)
    static let heroInk = Color(nsColor: cream)
    /// The one bright color: marks a session with a reply you haven't heard.
    static let newReply = color(0xE0561B, 0xFF8A4C)
    static let success = color(0x345A48, 0xAED0B8)
    static let attention = color(0x804813, 0xF5BD84)
    static let danger = color(0x9A352F, 0xFFA79C)
    static let sentence = adaptive(0xF1E4CE, 0x454137)
    static let word = adaptive(0xE0C9A3, 0x696050)
    static let readingInk = adaptive(charcoalHex, creamHex)
    static let readingMuted = adaptive(0x5F584C, 0xD5C6AF)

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
    static let panelBarHeight: CGFloat = 60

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
    @State private var anchor = HoverAnchor()

    var body: some View {
        Button {
            HoverLabel.shared.hide()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: kind == .primary ? 15 : 12, weight: .semibold))
                .frame(width: size, height: size)
        }
        .buttonStyle(PromptBackButtonStyle(kind: kind == .quiet && hovered ? .secondary : kind))
        .background(HoverAnchorView(anchor: anchor))
        .onHover { inside in
            hovered = inside
            if inside { HoverLabel.shared.show(title, over: anchor.view) } else { HoverLabel.shared.hide(from: anchor.view) }
        }
        .onDisappear { HoverLabel.shared.hide(from: anchor.view) }
        .accessibilityLabel(title)
    }
}

/// Holds the AppKit view behind an icon button, so its label can be placed on screen.
final class HoverAnchor { weak var view: NSView? }

private struct HoverAnchorView: NSViewRepresentable {
    let anchor: HoverAnchor
    func makeNSView(context: Context) -> NSView { let v = NSView(); anchor.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { anchor.view = v }
}

/// A small dark label above the hovered icon button. macOS tooltips take about a second
/// and don't show in the non-activating player panel, so this uses its own little window,
/// which also keeps it from being clipped by a list's edge.
final class HoverLabel {
    static let shared = HoverLabel()
    private var panel: NSPanel?
    private weak var owner: NSView?
    private var pending: DispatchWorkItem?

    func show(_ text: String, over view: NSView?) {
        guard let view else { return }
        pending?.cancel()
        owner = view
        let work = DispatchWorkItem { [weak self, weak view] in
            guard let self, let view, self.owner === view else { return }
            self.present(text, over: view)
        }
        pending = work
        // Moving straight from one button to the next swaps the label at once.
        DispatchQueue.main.asyncAfter(deadline: .now() + (panel?.isVisible == true ? 0 : 0.25), execute: work)
    }

    /// Hides the label; with `from`, only if that button still owns it.
    func hide(from view: NSView? = nil) {
        if let view, owner !== view { return }
        pending?.cancel()
        owner = nil
        panel?.orderOut(nil)
    }

    private func present(_ text: String, over view: NSView) {
        guard let window = view.window, window.isVisible else { return }
        let host = NSHostingView(rootView:
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(PromptBackDesign.heroInk)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(PromptBackDesign.heroFill, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(PromptBackDesign.border) } // edge on dark backgrounds
                .fixedSize())
        let size = host.fittingSize
        let p = panel ?? makePanel()
        p.contentView = host
        let button = window.convertToScreen(view.convert(view.bounds, to: nil))
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? button
        var origin = NSPoint(x: button.midX - size.width / 2, y: button.maxY + 6)
        if origin.y + size.height > screen.maxY { origin.y = button.minY - 6 - size.height } // no room above
        origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
        p.setFrame(NSRect(origin: origin, size: size), display: true)
        p.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel = p
        return p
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

/// The unread dot for a session with a new reply.
struct NewReplyDot: View {
    var size: CGFloat = 9
    var body: some View {
        Circle().fill(PromptBackDesign.newReply).frame(width: size, height: size)
            .accessibilityLabel("New reply")
    }
}

/// "New reply" label: charcoal with cream text in light mode, the reverse in dark.
struct NewReplyPill: View {
    var body: some View {
        Text("New reply")
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(PromptBackDesign.onAction)
            .background(PromptBackDesign.action, in: Capsule())
            .fixedSize()
    }
}

/// A small count, like an unread badge.
struct CountBadge: View {
    let count: Int
    var body: some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .bold)).monospacedDigit()
            .padding(.horizontal, 6).padding(.vertical, 1)
            .foregroundStyle(.white)
            .background(PromptBackDesign.newReply, in: Capsule())
            .accessibilityLabel("\(count) new")
    }
}
