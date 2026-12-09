// Settings' setup checklist (MoreScreen.onboarding), shown until a scooter is set up: "Your scooter. Your data." over
// Import my owner setup, Allow Bluetooth (Android's Nearby devices), Connect and Owner setup guide, each with its step
// number or a check. And the card that asks for Bluetooth when it was refused (MainActivity's LoadingScreen card, which
// Android leads Settings with: MoreScreen.lead), shown atop Settings and My scooters.

import CoreBluetooth
import SwiftUI
import VoltKit

/// The checklist's rules, as MoreScreen.refresh sets them.
enum SetupChecklist {
    /// The card shows until the active scooter has its owner key (Profile.configured).
    static func shown(_ model: AppModel) -> Bool { !configured(model) }

    static func configured(_ model: AppModel) -> Bool {
        guard let active = model.activeScooter else { return false }
        return model.keys.hasKey(for: active.id)
    }

    /// Step 2 is done once Bluetooth is allowed (BleController.permissions): iOS says so, and the hub hasn't been
    /// refused it.
    static func bluetoothAllowed(_ availability: BluetoothAvailability) -> Bool {
        availability != .unauthorized && CBManager.authorization == .allowedAlways
    }

    /// Bluetooth refused, as the rows that need it and the Allow card read it (#875 r1): the hub says so, or iOS does
    /// when the hub hasn't started (a relaunch with no saved scooter never starts the central, so the hub stays unknown).
    static func bluetoothRefused(_ availability: BluetoothAvailability,
                                 authorization: CBManagerAuthorization = CBManager.authorization) -> Bool {
        availability == .unauthorized || authorization == .denied || authorization == .restricted
    }

    /// The same for a row that works offline while simulating (My scooters, About's Connect): the simulation has no
    /// radio, so nothing is refused then (#875 r1, #886 r1).
    static func bluetoothRefused(_ availability: BluetoothAvailability, simulating: Bool,
                                 authorization: CBManagerAuthorization = CBManager.authorization) -> Bool {
        !simulating && bluetoothRefused(availability, authorization: authorization)
    }

    /// Allow Bluetooth: asked once by iOS's own prompt (the central's first start), then only the Settings app can
    /// change it.
    @MainActor static func allowBluetooth(_ model: AppModel) {
        if CBManager.authorization == .notDetermined { model.bluetooth.start(); return }
        // Through SubPageAway, so the page that sent the owner to Settings is kept for the return (launchedAt).
        if let url = URL(string: UIApplication.openSettingsURLString) { SubPageAway.shared.opened(url) }
    }
}

struct SetupChecklistCard: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    /// The model's hub (not an environment object: Settings is drawn without one in places, e.g. tests).
    @ObservedObject var hub: BluetoothHub

    var body: some View {
        if SetupChecklist.shown(model) {
            let configured = SetupChecklist.configured(model)
            VStack(alignment: .leading, spacing: 0) {
                Text(TextCatalog.string("more_onboarding_title"))
                    .font(VoltTypeSpec(.bold, 19, .title3).font)
                    .foregroundStyle(VoltPalette.text)
                    .padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                // Import needs Bluetooth (MoreScreen.needsService): without it, drawn as off and a tap asks for it.
                let refused = SetupChecklist.bluetoothRefused(hub.availability)
                SettingsChecklistRow(icon: "download", title: TextCatalog.string("more_onboarding_import"), step: 1, done: configured,
                                     enabled: !refused) {
                    if refused { SetupChecklist.allowBluetooth(model); return }
                    SetupSession.open(router: router, rerun: true, then: .ownerFile, path: .ownerFile)
                }
                // VoiceOver hears what a tap does while it's drawn as off (#875 r1).
                .accessibilityHint(refused ? L.allowBluetooth : "")
                Divider().overlay(VoltPalette.outline)
                SettingsChecklistRow(icon: "bluetooth", title: L.allowBluetooth, step: 2, done: SetupChecklist.bluetoothAllowed(hub.availability)) {
                    SetupChecklist.allowBluetooth(model)
                }
                Divider().overlay(VoltPalette.outline)
                SettingsChecklistRow(icon: "scooter", title: TextCatalog.string("more_connect"), step: 3,
                                  done: model.connection?.phase == .ready, enabled: configured) {
                    guard configured, let active = model.activeScooter else {
                        model.rides.notify(TextCatalog.string("more_onboarding_import_first")); return
                    }
                    _ = model.connect(active.id)
                }
                Divider().overlay(VoltPalette.outline)
                SettingsChecklistRow(icon: "info", title: TextCatalog.string("more_onboarding_guide"), step: nil, done: false) {
                    SetupSession.open(router: router, rerun: true)
                }
            }
            .padding(VoltMetrics.cardPadding)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
            .accessibilityIdentifier("settings-setup-checklist")
        }
    }
}

/// MoreScreen.row in the checklist: the 34 dp icon tile, the 15 sp title, the step pill (checklistStep: the number,
/// or a check in Ui's ok once done), the chevron; 58 dp tall at least, 9 dp above and below.
struct SettingsChecklistRow: View {
    let icon: String
    let title: String
    let step: Int?
    let done: Bool
    var enabled = true
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                VoltLineIcon(key: icon, size: 34 * 0.54)
                    .foregroundStyle(enabled ? VoltPalette.accent : VoltPalette.muted)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: VoltMetrics.rowIconRadius, style: .continuous)
                        .fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised))
                    .padding(.trailing, 12)
                Text(title)
                    .font(VoltType.body.font)
                    .foregroundStyle(enabled ? VoltPalette.text : VoltPalette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let step { pill(step).padding(.leading, 8) }
                VoltLineIcon(key: "chevron", size: 15)
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.leading, 8)
            }
            .padding(.vertical, 9)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .combine)
        .accessibilityValue(step == nil ? "" : done ? TextCatalog.string("common_done") : TextCatalog.string("more_step", step ?? 0))
    }

    /// MoreScreen.pill: 11.5 sp semibold, 8 by 2 dp, a capsule; done in Ui's ok on its tint, else muted on raised.
    private func pill(_ n: Int) -> some View {
        Group {
            if done {
                VoltLineIcon(key: "check", size: 12).foregroundStyle(VoltPalette.ok)
            } else {
                Text(verbatim: String(n))
                    .font(VoltTypeSpec(.semibold, 11.5, .caption).font)
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(Capsule().fill(done ? VoltPalette.ok.opacity((scheme == .dark ? 46 : 34) / 255) : VoltPalette.raised))
        .accessibilityHidden(true)
    }
}

/// The card that grants Bluetooth (MainActivity.LoadingScreen without the permission): Allow with the Bluetooth glyph,
/// wrapped to its words, over "Needed to connect"; centred in a card 18/22/18/18 dp in, 12 dp from the top. Shown only
/// once iOS says Bluetooth was refused; its button opens Volt's page in the Settings app (iOS asks only once).
struct BluetoothAllowCard: View {
    @ObservedObject var hub: BluetoothHub

    var body: some View {
        if SetupChecklist.bluetoothRefused(hub.availability) {
            VStack(spacing: 6) {
                Button {
                    // On My scooters and Settings: the page is kept for the return (SubPageAway.opened).
                    if let url = URL(string: UIApplication.openSettingsURLString) { SubPageAway.shared.opened(url) }
                } label: {
                    HStack(spacing: 8) {
                        VoltLineIcon(key: "bluetooth", size: 18)
                        Text(L.allowBluetooth)
                    }
                }
                .buttonStyle(BluetoothAllowButtonStyle())
                .accessibilityIdentifier("nearby-allow")
                Text(TextCatalog.string("main_loading_needed"))
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 18)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
            .accessibilityIdentifier("nearby-card")
        }
    }
}

/// Ui.button wrapped to its content (the card's Allow).
private struct BluetoothAllowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltType.button.font)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(Color.white)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.accent))
            .voltPress(configuration.isPressed, tint: VoltPress.primaryTint)
    }
}
