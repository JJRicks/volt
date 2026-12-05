// The rides list's parts from parity lane P4 (RidesScreen): All rides' route thumbnail (RouteThumb) and the record card
// All rides keeps above Compare two rides (the red Start recording button, then Connect to record).

import SwiftUI
import VoltKit

/// RidesScreen.RouteThumb: a 52 x 40 rounded square in the raised colour with the route's outline in accent (2.2 wide,
/// round ends), a dot for a single fix, or Android's route glyph (18, dim) when the ride has no GPS route. A route that
/// arrives while the row shows draws in over the glyph (Motion.CHANGE_MS, FADE).
struct RouteThumbView: View {
    let route: [Float]?
    @State private var shown: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Ui.dim.
    static let dim = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x878982) : UIColor(hex: 0x7A7C76) })

    var body: some View {
        let outline = route ?? []
        let placeholder = outline.count < 4
        ZStack {
            RoundedRectangle(cornerRadius: CGFloat(RouteThumbnail.corner), style: .circular).fill(VoltPalette.raised)
            if placeholder || shown < 1 {
                VoltLineIcon(key: "route", size: CGFloat(RouteThumbnail.glyph))
                    .foregroundStyle(Self.dim)
                    .opacity(placeholder ? 1 : 1 - shown)
            }
            if !placeholder {
                Canvas { context, size in
                    switch RouteThumbnail.drawing(outline, width: size.width, height: size.height, inset: RouteThumbnail.inset) {
                    case .placeholder:
                        break
                    case let .dot(x, y):
                        let r = RouteThumbnail.dot
                        context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(VoltPalette.accent))
                    case let .line(points):
                        var path = Path()
                        for (i, p) in points.enumerated() {
                            if i == 0 { path.move(to: CGPoint(x: p.x, y: p.y)) } else { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
                        }
                        context.stroke(path, with: .color(VoltPalette.accent),
                                       style: StrokeStyle(lineWidth: CGFloat(RouteThumbnail.stroke), lineCap: .round, lineJoin: .round))
                    }
                }
                .opacity(shown)
            }
        }
        .frame(width: CGFloat(RouteThumbnail.width), height: CGFloat(RouteThumbnail.height))
        .accessibilityHidden(true)
        .onChange(of: outline.count >= 4) { had, has in
            // A route that loads while the row is on screen draws in over the placeholder icon.
            guard !had, has, !reduceMotion else { shown = 1; return }
            shown = 0
            withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 0.22)) { shown = 1 }
        }
    }
}

/// RidesScreen's record card on All rides (refresh, ALL mode): the red Start recording button with the record glyph
/// (Simulating · Exit while simulating: it looks disabled, but a tap leaves the simulation), then Connect to record while
/// the scooter isn't ready. The whole card goes while a ride records (the live card above takes its place). The iPhone
/// shows "Saving phone sensors…", disabled, while the last ride's phone files are still being written (#866 r1).
struct AllRidesRecordCard: View {
    @ObservedObject var rides: RideController
    let model: AppModel
    let ready: Bool
    let simulating: Bool
    /// The last ride's phone files are still being written (PhoneSensors.isSaving, read by the parent: #885 r1 F03).
    let saving: Bool
    @ObservedObject var bluetooth: BluetoothHub
    @State private var showingBluetoothHint = false
    #if DEBUG
    /// Tests: whether each draw's Start recording is enabled (#885 r1 F03).
    nonisolated(unsafe) static var drawn: ((Bool) -> Void)?
    #endif

    init(rides: RideController, model: AppModel, ready: Bool, simulating: Bool, saving: Bool) {
        self.rides = rides; self.model = model; self.ready = ready; self.simulating = simulating; self.saving = saving
        bluetooth = model.bluetooth
    }

    /// What Connect to record does (#775 r1 F02), as Android's host.connect and the iPhone's connection details: with
    /// Bluetooth not allowed, Settings (Allow Bluetooth); with it off, the hint saying where to turn it on (no app can);
    /// else the active scooter connects.
    enum ConnectAction: Equatable { case connect, allowBluetooth, turnOnBluetooth }
    static func connectAction(_ availability: BluetoothAvailability) -> ConnectAction {
        switch availability {
        case .unauthorized: return .allowBluetooth
        case .off: return .turnOnBluetooth
        default: return .connect
        }
    }

    private func connectTapped() {
        switch AllRidesRecordCard.connectAction(bluetooth.availability) {
        case .allowBluetooth: if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case .turnOnBluetooth: showingBluetoothHint = true
        case .connect: if let id = model.activeScooter?.id { model.connect(id) }
        }
    }

    var body: some View {
        #if DEBUG
        let _ = AllRidesRecordCard.drawn?(AllRidesRecordCard.enabled(simulating: simulating, storage: rides.storageReady, ready: ready,
                                                                     saving: saving))
        #endif
        if !rides.recording {
            VStack(spacing: 0) {
                Button(action: { RidePageContent.recordTapped(model) }) {
                    HStack(spacing: 8) {
                        VoltLineIcon(key: "record", size: 17)
                        Text(simulating ? L.rideSimulatingExit : saving ? L.ridesSavingSensors : L.ridesStartRecording)
                    }
                }
                .buttonStyle(AllRidesRecordButtonStyle(simulating: simulating))
                .disabled(!AllRidesRecordCard.enabled(simulating: simulating, storage: rides.storageReady, ready: ready, saving: saving))
                .accessibilityLabel(simulating ? L.rideSimulatingExitSpoken : saving ? L.ridesSavingSensors : L.ridesStartRecording)
                .accessibilityIdentifier("rides-start-recording")
                .padding(.bottom, 4)
                if !ready {
                    Button(L.rideConnectToRecord) { connectTapped() }
                        .buttonStyle(VoltSecondaryButtonStyle())
                        .padding(.vertical, 4)
                        .accessibilityIdentifier("rides-connect-to-record")
                }
            }
            // ui.card() with 12 dp sides, 10 dp above the button and 6 below the card's last button.
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
            .alert(TextCatalog.string("ios_connection_bluetooth_off_hint"), isPresented: $showingBluetoothHint) {
                Button(TextCatalog.string("common_ok")) {}
            }
        }
    }

    /// RidesScreen.refresh: recordButton.setEnabled(simulating || (rides != null && !saving && ready)).
    static func enabled(simulating: Bool, storage: Bool, ready: Bool, saving: Bool = false) -> Bool {
        simulating || (storage && !saving && ready)
    }

}

/// Ui.button for Start recording: the accent fill and white words; raised and muted while disabled, and while simulating
/// (when a tap still leaves the simulation).
private struct AllRidesRecordButtonStyle: ButtonStyle {
    let simulating: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let live = enabled && !simulating
        configuration.label
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(live ? Color.white : VoltPalette.muted)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                .fill(live ? VoltPalette.accent : VoltPalette.raised))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
