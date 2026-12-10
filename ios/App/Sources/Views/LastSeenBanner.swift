// Android's disconnected banner at the top of a subject page (MainActivity.ControlsScreen, MainActivity.java:3043-3050,
// 3490-3492): a red-tinted card saying "Last seen (disconnected)", so the grey values read as the last seen settings,
// with a Connect pill; "Connecting…" and no pill while a connection is under way. Shared by Controls, Assists, Speed
// limits, Lights & sound and Security here, and by Battery & charging (LastSeenBannerHost).
//
// Sizes (read from the Java in ios/Parity/controls-ui-v1.json, "drawn"): 14 / 4 / 8 / 4 dp padding, 60 dp tall at least,
// a 16 dp corner, the accent at 22/255 (36/255 dark) with a 1 dp accent rim at 80/255 (100/255 dark); an 18 dp Bluetooth
// line icon, 10 dp to the 13 sp words; the pill (MainActivity.pill) 12.5 sp bold on the accent, 34 dp to see in a 48 dp
// target, 16 dp padding a side, 64 dp at least, beside the words while their longest word still fits (ActionBannerFit),
// else under them. On Security the lock bar above has its own Connect (ControlsPages.CONNECT_ABOVE), so no pill.

import SwiftUI
import VoltKit

extension VoltType {
    /// The banner's words (13 sp regular).
    static let bannerWords = VoltTypeSpec(.regular, 13, .subheadline)
    /// MainActivity.pill's label (12.5 sp bold).
    static let actionPill = VoltTypeSpec(.bold, 12.5, .subheadline)
}

/// The banner for a page, from the app's connection: shown while the scooter isn't connected and ready.
struct LastSeenBannerHost: View {
    /// The page it tops (HubPages id): Security keeps its Connect on the lock bar.
    let page: String
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    var body: some View {
        if let connection = model.connection {
            Watching(connection: connection, page: page, connect: { LastSeenBannerHost.connect(model, router) })
        } else {
            LastSeenBanner(connecting: false, connect: page == HubPages.security ? nil : { LastSeenBannerHost.connect(model, router) })
        }
    }

    private struct Watching: View {
        @ObservedObject var connection: ScooterConnection
        let page: String
        let connect: () -> Void
        var body: some View {
            let state = DashboardState(connection)
            if connection.phase != .ready {
                // A connection under way says so and offers nothing (Android: connected, connecting, authenticating,
                // scanning or waiting).
                LastSeenBanner(connecting: state.busy, connect: state.busy || page == HubPages.security ? nil : connect)
            }
        }
    }

    /// MainActivity.connect: a simulation reconnects itself; no scooter opens My scooters; a scooter without its owner
    /// key opens Settings; else the active scooter's connection (a Bluetooth wait tries again).
    static func connect(_ model: AppModel, _ router: Router) {
        // Bluetooth not allowed: a retry fails at once, so Connect opens Volt's Settings, as Home's Allow Bluetooth does.
        if case .waitingForBluetooth(.unauthorized)? = model.connection?.phase {
            if let url = URL(string: UIApplication.openSettingsURLString) { SubPageAway.shared.opened(url) }
            return
        }
        if let c = model.connection, let id = c.scooterID, AppModel.disconnected(c.phase) || isWaiting(c.phase) {
            if isWaiting(c.phase) { c.retryWaiting() } else { model.connect(id) }
            return
        }
        if let c = model.connection, c.isSimulated { c.start(); return }
        switch model.connectLast() {
        case .noScooter: router.path.append(Route(HubPages.settingsScooters))
        case .notConfigured: router.path.append(Route(HubPages.settings))
        default: break
        }
    }

    private static func isWaiting(_ phase: ScooterConnection.Phase) -> Bool {
        if case .waitingForBluetooth = phase { return true }
        return false
    }
}

/// The banner itself: its words and, when `connect` is given, the Connect pill.
struct LastSeenBanner: View {
    let connecting: Bool
    let connect: (() -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let words = connecting ? ControlsText.connectingBanner : ControlsText.lastSeenBanner
        let dark = scheme == .dark
        HStack(spacing: 10) {
            VoltLineIcon(key: "bluetooth", size: 18).foregroundStyle(VoltPalette.text).accessibilityHidden(true)
            BannerBody(words: words) {
                Text(words)
                    .font(VoltType.bannerWords.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
            } pill: {
                if let connect { ActionPill(title: ControlsText.connectAction, spoken: ControlsText.connectActionSpoken, action: connect) }
            }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.accent.opacity((dark ? 36 : 22) / 255.0)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(VoltPalette.accent.opacity((dark ? 100 : 80) / 255.0), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("controls-last-seen-banner")
    }
}

/// MainActivity.pill: a small red pill, 34 dp to see inside a 48 dp touch target.
struct ActionPill: View {
    let title: String
    let spoken: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(VoltType.actionPill.font)
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, ActionBannerFit.pillPad)
                .frame(minWidth: ActionBannerFit.pillMin, minHeight: 34)
                .background(Capsule().fill(VoltPalette.accent))
                .padding(.vertical, 7)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltPill(onAccent: true))
        .accessibilityLabel(spoken)
    }
}

/// BannerBody: the words, then the pill beside them while the words' longest word still fits on a line beside it
/// (ActionBannerFit.actionBelow), else the pill under the words. The order is the same either way.
private struct BannerBody<Words: View, Pill: View>: View {
    let words: String
    @ViewBuilder let content: Words
    @ViewBuilder let pill: Pill

    init(words: String, @ViewBuilder _ content: () -> Words, @ViewBuilder pill: () -> Pill) {
        self.words = words
        self.content = content()
        self.pill = pill()
    }

    var body: some View {
        BannerLayout {
            content
            // Always one subview, empty (zero wide) when there's no pill.
            ZStack { pill }
            // The words one by one, unseen: the layout measures the longest (ActionBannerFit.longestWord).
            ForEach(Array(words.split(whereSeparator: { $0.isWhitespace }).enumerated()), id: \.offset) { _, word in
                Text(String(word)).font(VoltType.bannerWords.font).fixedSize().hidden().accessibilityHidden(true)
            }
        }
    }
}

/// Lays out [words, pill, word probes…] by ActionBannerFit.
private struct BannerLayout: Layout {
    private func below(_ width: CGFloat, _ subviews: Subviews) -> Bool {
        guard subviews.count >= 2 else { return false }
        let pill = subviews[1].sizeThatFits(.unspecified).width
        if pill <= 0 { return false }
        let longest = subviews.dropFirst(2).map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return ActionBannerFit.actionBelow(room: Double(width), pill: Double(pill), longestWord: Double(longest))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 10_000
        guard subviews.count >= 2 else { return .zero }
        let pill = subviews[1].sizeThatFits(.unspecified)
        if below(width, subviews) {
            let words = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: width, height: words.height + pill.height)
        }
        let gap: CGFloat = pill.width > 0 ? CGFloat(ActionBannerFit.gap) : 0
        let words = subviews[0].sizeThatFits(ProposedViewSize(width: max(0, width - pill.width - gap), height: nil))
        return CGSize(width: width, height: max(words.height, pill.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 2 else { return }
        let pill = subviews[1].sizeThatFits(.unspecified)
        for probe in subviews.dropFirst(2) { probe.place(at: bounds.origin, proposal: .zero) }
        if below(bounds.width, subviews) {
            let words = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: words.height))
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + words.height), proposal: .unspecified)
            return
        }
        let gap: CGFloat = pill.width > 0 ? CGFloat(ActionBannerFit.gap) : 0
        let room = max(0, bounds.width - pill.width - gap)
        let words = subviews[0].sizeThatFits(ProposedViewSize(width: room, height: nil))
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY - words.height / 2),
                          proposal: ProposedViewSize(width: room, height: words.height))
        subviews[1].place(at: CGPoint(x: bounds.maxX - pill.width, y: bounds.midY - pill.height / 2), proposal: .unspecified)
    }
}
