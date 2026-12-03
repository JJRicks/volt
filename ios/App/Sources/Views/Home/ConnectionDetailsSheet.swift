// The connection's details, from a tap on Home's status line (MainActivity.showConnectionDetails, census conn-line):
// the state with its mark, what to do while the scooter is off, when it last connected, the stop's reason, the owner
// check the link passed (the words Home's line no longer carries), and the main action (Disconnect, Connect, Allow
// Bluetooth, Add scooter) beside Close.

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
        let state = DashboardState(connection)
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
                    if let seen = state.lastSeen.map({ DashboardState.lastSeenText($0) }), !seen.isEmpty {
                        row(TextCatalog.string("main_connection_last_connected")) { value(seen) }
                    }
                    if link == .ready && !connection.isSimulated {
                        // The iPhone's addition: the owner check this link passed (Home's line said it before).
                        row(TextCatalog.string("ios_connection_owner_check")) { value(state.ownerCheck) }
                    }
                    if !ConnectionDetails.active(link), let reason = state.stoppedReason {
                        Text(reason).font(VoltType.body.font).foregroundStyle(VoltPalette.accentText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10).padding(.bottom, 2)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 4)
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button(ConnectionDetails.title(action)) { perform(action) }
                        .buttonStyle(.bordered)
                        .tint(ConnectionDetails.active(link) ? VoltPalette.text : VoltPalette.accent)
                    Spacer()
                    Button(TextCatalog.string("common_close")) { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .tint(VoltPalette.accent)
                }
                .font(VoltType.button.font)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
            .navigationTitle(TextCatalog.string("main_connection_title"))
            .navigationBarTitleDisplayMode(.inline)
            .background(VoltPalette.background.ignoresSafeArea())
        }
        .presentationDetents([.medium, .large])
    }

    private func perform(_ action: ConnectionDetails.Action) {
        dismiss()
        switch action {
        case .disconnect: connection.isSimulated ? model.exitSimulation() : model.disconnect()
        case .allowBluetooth, .turnOnBluetooth: allowBluetooth()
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
        HStack {
            Text(label).font(VoltType.body.font).foregroundStyle(VoltPalette.muted)
            Spacer(minLength: 12)
            shown()
        }
        .frame(minHeight: 40)
        .accessibilityElement(children: .combine)
    }

    private func value(_ text: String) -> some View {
        Text(text).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.text).multilineTextAlignment(.trailing)
    }
}
