import AppKit
import ShotkeeperCore
import SwiftUI

/// Where the preview column is, so the consent card is centered over it and only it is dimmed (design §6).
struct PreviewAreaAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// The consent card over the preview (wave 2 design §6, ticket 09): Analyze Again on a destination that is not
/// allowed asks Settings' question here, inside the non-activating panel, so Shotkeeper never activates and the
/// panel stays key. It never takes the keyboard: the search field keeps it, and `SearchPanelController` routes ↩
/// (Allow) and Esc (Cancel) to the card. With Full Keyboard Access, Tab reaches Cancel, then Allow.
struct SearchConsentCardView: View {
    static let width: CGFloat = 380

    let card: AnalyzeAgainConsentCard
    let allow: () -> Void
    let cancel: () -> Void

    /// Opaque, so the text is crisp over any screenshot: #FFFFFF light, #2C2C2E dark (design §10).
    private static let backgroundNSColor = NSColor(name: "ShotkeeperConsentCard") { appearance in
        appearance.isDark ? NSColor(srgbHex: 0x2C2C2E) : NSColor(srgbHex: 0xFFFFFF)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // The symbol of Settings' consent row, so it reads as the same question.
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 20))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(card.title)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(AnalyzeAgainConsentCard.message)
                    .font(.system(size: 12))
                    .foregroundStyle(Brand.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button("Cancel", action: cancel)
                        .buttonStyle(PanelSecondaryButtonStyle())
                        .help("Send nothing (esc)")
                    Button("Allow", action: allow)
                        .buttonStyle(BrandPrimaryButtonStyle())
                        .help("Allow Shotkeeper to send screenshots there, starting with this one (↩)")
                }
                .padding(.top, 4)
            }
        }
        .padding(EdgeInsets(top: 16, leading: 16, bottom: 14, trailing: 16))
        .frame(width: Self.width, alignment: .leading)
        .background(Color(nsColor: Self.backgroundNSColor),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: 15, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(card.title)
        .accessibilityAddTraits(.isModal)
    }
}

/// Over the whole panel while the card is open: the preview dims (black 30% light, 40% dark), the card sits centered
/// on it, and a click anywhere outside the card counts as Cancel (design §6). The list stays as it is, so the user
/// sees which screenshot is meant.
struct SearchConsentOverlay: View {
    let card: AnalyzeAgainConsentCard
    /// The preview column, from `PreviewAreaAnchorKey`; nil draws the card over the middle of the panel.
    let previewArea: Anchor<CGRect>?
    let allow: () -> Void
    let cancel: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let area = previewArea.map { proxy[$0] } ?? CGRect(origin: .zero, size: proxy.size)
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: cancel)
                    .accessibilityHidden(true)
                Color.black.opacity(colorScheme == .dark ? 0.4 : 0.3)
                    .frame(width: area.width, height: area.height)
                    .position(x: area.midX, y: area.midY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                SearchConsentCardView(card: card, allow: allow, cancel: cancel)
                    .frame(maxWidth: max(0, area.width - 24))
                    .position(x: area.midX, y: area.midY)
            }
        }
    }
}
