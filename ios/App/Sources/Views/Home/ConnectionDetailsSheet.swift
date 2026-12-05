// The connection's details, from a tap on Home's status line (MainActivity.showConnectionDetails, census conn-line):
// the state with its mark, what to do while the scooter is off, when it last connected (date and time), the stop's
// reason in red with "Check owner setup" after a refused owner key, and the main action (Disconnect, Connect, Allow
// Bluetooth, Add scooter) beside Close, as the dialog's two text buttons: the main action in red unless the link is
// active, Close in the text colour.

import SwiftUI
import VoltKit

struct ConnectionDetailsSheet: View {
    @ObservedObject var connection: ScooterConnection
    /// Connect (or try again) and Allow Bluetooth, as Home's lock card does them.
    let connect: () -> Void
    let allowBluetooth: () -> Void
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @Environment(\.dismiss) private var dismiss
    @State private var showingBluetoothHint = false

    static func link(_ c: ScooterConnection) -> ConnectionDetails.Link {
        switch c.phase {
        case .waitingForBluetooth(.unauthorized): return .noPermission
        case .waitingForBluetooth(.off): return .bluetoothOff
        case .waitingForBluetooth: return .starting
        case .ready: return .ready
        case .reconnecting: return .retrying
        case .searching: return .searching
        case .checkingOwner: return .checkingOwner
        case .connecting, .opening: return .connecting
        case .idle, .stopped, .closed: return .notConnected
        }
    }

    var body: some View {
        let state = DashboardState(connection, profileLastConnectedMs: model.profileLastConnectedMs(connection))
        let link = ConnectionDetailsSheet.link(connection)
        let shown = ConnectionDetails.state(link, simulated: connection.isSimulated, scooterOff: state.scooterOff)
        let action = ConnectionDetails.action(link, savedScooter: connection.scooterID != nil, simulated: connection.isSimulated)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    row(TextCatalog.string("main_connection_state")) {
                        HStack(spacing: 8) {
                            VoltLineIcon(key: link == .ready && !state.scooterOff ? "check" : "bluetooth", size: 16,
                                         fallback: "dot.radiowaves.left.and.right")
                                .foregroundStyle(color(shown.tone))
                            Text(shown.word).font(VoltType.body.weight(.semibold).font)
                                .foregroundStyle(link == .ready ? VoltPalette.text : VoltPalette.muted)
                        }
                    }
                    if link == .ready && state.scooterOff {
                        Text(TextCatalog.string("ble_scooter_off_detail")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                            .padding(.top, 4).padding(.bottom, 6)
                    }
                    if let seen = state.lastSeen.map(ConnectionDetailsSheet.lastConnected), !seen.isEmpty {
                        row(TextCatalog.string("main_connection_last_connected")) { value(seen) }
                    }
                    if !ConnectionDetails.active(link), let reason = state.stoppedReason {
                        Text(reason).font(VoltType.body.font).foregroundStyle(VoltPalette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10).padding(.bottom, 2)
                        if ConnectionDetailsSheet.ownerRefused(connection) {
                            // OWNER_REJECTED: the owner-key link to My scooters.
                            Button(TextCatalog.string("main_connection_check_owner")) {
                                dismiss()
                                router.path = [.settings, .scooters]
                            }
                            .font(VoltType.body.weight(.bold).font)
                            .foregroundStyle(VoltPalette.accentText)
                            .frame(minHeight: 48)
                            .accessibilityIdentifier("connection-check-owner")
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 4)
            }
            .safeAreaInset(edge: .bottom) {
                // One line per button: side by side where both fit, else stacked, full width (never a word broken).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        mainButton(action, link: link, full: false)
                        Spacer()
                        closeButton(full: false)
                    }
                    VStack(spacing: 10) {
                        mainButton(action, link: link, full: true)
                        closeButton(full: true)
                    }
                }
                .font(VoltType.button.font)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                // The rows scroll under the buttons when they don't all fit (the largest sizes on a small phone): the bar
                // keeps the sheet's own colour, so a row never shows through its words.
                .background(VoltPalette.background)
            }
            .alert(TextCatalog.string("ios_connection_bluetooth_off_hint"), isPresented: $showingBluetoothHint) {
                Button(TextCatalog.string("common_ok")) {}
            }
            .navigationTitle(TextCatalog.string("main_connection_title"))
            .navigationBarTitleDisplayMode(.inline)
            .background(VoltPalette.background.ignoresSafeArea())
        }
        .presentationDetents([.medium, .large])
    }

    /// The dialog's negative button (styleDialog's primary when the link isn't active: red text; else the text colour).
    private func mainButton(_ action: ConnectionDetails.Action, link: ConnectionDetails.Link, full: Bool) -> some View {
        Button { perform(action) } label: {
            Text(ConnectionDetails.title(action)).lineLimit(1).fixedSize(horizontal: !full, vertical: false)
                .frame(maxWidth: full ? .infinity : nil, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(ConnectionDetailsSheet.mainFilled(link) ? VoltPalette.accentText : VoltPalette.text)
        .accessibilityIdentifier("connection-main")
    }

    /// The dialog's positive button, Close: never the primary, so the text colour.
    private func closeButton(full: Bool) -> some View {
        Button { dismiss() } label: {
            Text(TextCatalog.string("common_close")).lineLimit(1).fixedSize(horizontal: !full, vertical: false)
                .frame(maxWidth: full ? .infinity : nil, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(VoltPalette.text)
    }

    /// styleDialog(controlDialog, active ? 0 : BUTTON_NEGATIVE): the main action is the dialog's primary (red) only when
    /// the link isn't active.
    static func mainFilled(_ link: ConnectionDetails.Link) -> Bool { !ConnectionDetails.active(link) }

    /// DisplayTime.dateTime, as MainActivity's Last connected row: "Dec 2, 2026 · 3:05 PM" in Settings' time format.
    static func lastConnected(_ date: Date) -> String {
        guard let wall = DisplayTime.wallMs(date), DisplayTime.shows(wall) else { return "" }
        return DisplayTime.dateTime(wallMs: wall, use24Hour: AppSettingsState.use24Hour, locale: AppSettingsState.displayLocale)
    }

    /// The stop was the scooter refusing the owner key (BleController.OWNER_REJECTED): "Check owner setup" follows.
    static func ownerRefused(_ c: ScooterConnection) -> Bool {
        guard case .stopped = c.phase, case .ownerRejected? = c.stopFailure else { return false }
        return true
    }

    private func perform(_ action: ConnectionDetails.Action) {
        // The phone's Bluetooth is off: no app can turn it on, and Volt's own settings page can't either. Say where.
        if action == .turnOnBluetooth { showingBluetoothHint = true; return }
        dismiss()
        switch action {
        case .disconnect: connection.isSimulated ? model.exitSimulation() : model.disconnect()
        case .allowBluetooth: allowBluetooth()
        case .turnOnBluetooth: break
        case .addScooter: router.path = [.settings, .scooters]
        case .connect: connect()
        }
    }

    private func color(_ tone: ConnectionDetails.Tone) -> Color {
        switch tone {
        case .dim: return VoltPalette.muted
        case .muted: return VoltPalette.muted
        case .ok: return VoltPalette.ok
        case .orange: return VoltPalette.lab
        }
    }

    private func row<V: View>(_ label: String, @ViewBuilder _ shown: () -> V) -> some View {
        ConnectionDetailRow(label: label, shown: shown())
    }

    private func value(_ text: String) -> some View {
        // One line beside its label; under it, a plain Text wraps between the date's and time's words.
        Text(text).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.text)
    }
}

/// MainActivity.connectionRow: the label, then its value at the row's end. Where both don't fit on one line (the largest
/// text sizes), the value goes under the label, which wraps only between words: "Last connected" never breaks as
/// "connect-ed" (#sheets G01; the owner's narrow-label rule).
struct ConnectionDetailRow<V: View>: View {
    let label: String
    let shown: V

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(label).font(VoltType.body.font).foregroundStyle(VoltPalette.muted).lineLimit(1).fixedSize()
                Spacer(minLength: 12)
                shown.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                WholeWordText(text: label).font(VoltType.body.font).foregroundStyle(VoltPalette.muted)
                shown
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .combine)
    }
}
