// Building blocks for the Android look on every screen (Ui.java's tiles, buttons and type): a page with Volt's
// background and a Saira title, rounded surface cards, the red primary button, the icon square, the Simulation banner.
// Navigation, sheets, safe areas, Dynamic Type and permission prompts stay iOS's own.

import SwiftUI

/// A scrolling page in Volt's colours with a big Saira title, and an optional pinned bottom button (Android's
/// "Continue" / "Save and continue").
struct VoltPage<Content: View, Bottom: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let content: Content
    @ViewBuilder let bottom: Bottom

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(Saira.font(.bold, 34, relativeTo: .largeTitle))
                        .foregroundStyle(VoltPalette.text)
                        .accessibilityAddTraits(.isHeader)
                    if let subtitle {
                        Text(subtitle)
                            .font(Saira.font(.regular, 17, relativeTo: .body))
                            .foregroundStyle(VoltPalette.muted)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            bottom
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .background(VoltPalette.background.opacity(Bottom.self == EmptyView.self ? 0 : 1))
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .toolbarBackground(VoltPalette.background, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension VoltPage where Bottom == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
        self.bottom = EmptyView()
    }
}

/// The red full-width button (disabled: raised grey, as Android's).
struct VoltPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Saira.font(.bold, 19, relativeTo: .headline))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.vertical, 4)
            .foregroundStyle(enabled ? Color.white : VoltPalette.muted)
            .background(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(enabled ? VoltPalette.accent : VoltPalette.raised))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A rounded card on Volt's surface colour; `outlined` draws Android's hairline.
struct VoltCard<Content: View>: View {
    var padding: CGFloat = 18
    var outlined = false
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(VoltPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(outlined ? VoltPalette.outline : .clear, lineWidth: 1))
    }
}

/// Android's rounded icon square (raised fill, red glyph).
struct VoltIconSquare: View {
    let symbol: String
    var tint: Color = VoltPalette.accentText
    @ScaledMetric(relativeTo: .title3) private var side: CGFloat = 52

    var body: some View {
        Image(systemName: symbol)
            .font(.title3)
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.background))
            .accessibilityHidden(true)
    }
}

/// A small rounded label ("Current", "Recommended").
struct VoltPill: View {
    let text: String
    var tinted = false

    var body: some View {
        Text(text)
            .font(Saira.font(.semibold, 15, relativeTo: .subheadline))
            .padding(.horizontal, 12).padding(.vertical, 4)
            .foregroundStyle(tinted ? VoltPalette.accentText : VoltPalette.text)
            .background(Capsule().fill(tinted ? VoltPalette.accent.opacity(0.14) : VoltPalette.raised))
            .overlay(Capsule().strokeBorder(tinted ? .clear : VoltPalette.outline, lineWidth: 1))
    }
}

/// Android's red "Simulation · Exit" bar while the simulation runs (at the top of the page here, under the
/// navigation bar, so the bar's glass doesn't turn red).
struct SimulationBanner: View {
    let exit: () -> Void

    var body: some View {
        Button(action: exit) {
            Text(L.simulationBanner)
                .font(Saira.font(.bold, 17, relativeTo: .headline))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.accent))
        }
        .buttonStyle(.plain)
        // A banner, not reading text: it stops growing at the first accessibility size.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel(L.simulationBannerAccessibility)
    }
}
