// A page header's connection line (MainActivity.addConnectionLine / applyPageConnectionLine): above the page's title,
// 12.5 pt regular in the muted colour, shown only while the scooter isn't connected and never on Settings
// (HubPages.headerConnectionLine). A connection made or lost with the page open fades the line and lets the page glide
// to the title, as Motion.revealAbove does. A tap opens the connection's details, as Home's line does.

import SwiftUI
import VoltKit

struct PageConnectionLineView: View {
    let page: String
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if HubPages.appPage(HubPages.canonical(page)) {
            EmptyView()
        } else if let c = model.connection {
            Line(page: page, connection: c)
        } else {
            Words(rungs: PageConnectionLine.rungs(connecting: false, lastSeen: nil),
                  spoken: PageConnectionLine.spoken(connecting: false, lastSeenFull: nil), busy: false, opens: false)
        }
    }

    /// The words and the spinner, in the header's style.
    struct Words: View {
        let rungs: [String]
        let spoken: String
        let busy: Bool
        /// Whether a tap opens the connection's details: with no connection there are none, so the line isn't a button.
        var opens = true

        var body: some View {
            HStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(rungs.enumerated()), id: \.offset) { _, rung in Text(rung).lineLimit(1).fixedSize() }
                    Text(rungs.last ?? "").lineLimit(1).truncationMode(.tail)
                }
                if busy { ProgressView().controlSize(.mini).accessibilityHidden(true) }
            }
            // MainActivity's connectionTitle: 12.5 sp regular, muted (Home's line's size).
            .font(VoltType.homeStatus.font)
            .foregroundStyle(VoltPalette.muted)
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(PageConnectionLineView.traits(opens: opens))
            .accessibilityIdentifier("hub-page-connection")
        }
    }

    /// VoiceOver's traits: a button only where a tap opens something.
    static func traits(opens: Bool) -> AccessibilityTraits { opens ? .isButton : [] }

    private struct Line: View {
        let page: String
        @ObservedObject var connection: ScooterConnection
        @EnvironmentObject private var model: AppModel
        @State private var showingDetails = false

        var body: some View {
            let state = DashboardState(connection, profileLastConnectedMs: model.profileLastConnectedMs(connection))
            let shown = HubPages.headerConnectionLine(page, connected: state.live)
            VStack(alignment: .leading, spacing: 0) {
                if shown {
                    Button { showingDetails = true } label: {
                        if state.held {
                            // MainActivity.applyPageConnectionLine's held release: its three rungs, spoken in full.
                            Words(rungs: [SecurityText.heldLine, SecurityText.heldShort, TextCatalog.string("ble_status_disconnected_short")],
                                  spoken: SecurityText.heldLine, busy: false)
                        } else {
                            Words(rungs: PageConnectionLine.rungs(connecting: state.busy, lastSeen: seen(state)),
                                  spoken: PageConnectionLine.spoken(connecting: state.busy, lastSeenFull: seenFull(state)), busy: state.busy)
                        }
                    }
                    .buttonStyle(.voltRow)
                    .transition(.opacity)
                }
            }
            .voltAnimation(.easeInOut(duration: 0.22), value: shown)
            .sheet(isPresented: $showingDetails) {
                ConnectionDetailsSheet(connection: connection, connect: retry, allowBluetooth: openSettings)
            }
        }

        private func seen(_ state: DashboardState) -> String? {
            state.lastSeen.map { DashboardState.lastSeenText($0) }.flatMap { $0.isEmpty ? nil : $0 }
        }

        private func seenFull(_ state: DashboardState) -> String? {
            guard let date = state.lastSeen, let wall = DisplayTime.wallMs(date) else { return nil }
            return DisplayTime.dateTime(wallMs: wall, use24Hour: AppSettingsState.use24Hour, locale: AppSettingsState.displayLocale)
        }

        private func retry() {
            guard let id = connection.scooterID else { connection.start(); return }
            if case .waitingForBluetooth = connection.phase { connection.retryWaiting() } else { model.connect(id) }
        }

        private func openSettings() {
            if let url = URL(string: UIApplication.openSettingsURLString) { SubPageAway.shared.opened(url) }
        }
    }
}
