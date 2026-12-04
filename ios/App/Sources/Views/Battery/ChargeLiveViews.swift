// Scooter › Battery › Live charging (MainActivity.ChargeLiveRow and ChargeLiveSheet): the row with On or Off and its
// sub-line, and the sheet with the switch, what the lock screen shows, what the Dynamic Island shows, the permission
// line and Android's words about other apps. Everything saves at once under Android's keys (ChargeLiveHub); nothing
// here sends a scooter command.

import SwiftUI
import VoltKit

extension L {
    static var chargeLiveRow: String { TextCatalog.string("charge_live_row") }
    static var chargeLiveIntro: String { TextCatalog.string("charge_live_intro") }
    static var chargeLiveSwitchDetail: String { TextCatalog.string("charge_live_switch_detail") }
    static var chargeLiveLockTitle: String { TextCatalog.string("charge_live_lock_title") }
    static var chargeLiveLockDetails: String { TextCatalog.string("charge_live_lock_details") }
    static var chargeLiveLockLevel: String { TextCatalog.string("charge_live_lock_level") }
    static var chargeLiveLockHidden: String { TextCatalog.string("charge_live_lock_hidden") }
    static var chargeLiveChipTitle: String { TextCatalog.string("charge_live_chip_title") }
    static var chargeLiveChipFinish: String { TextCatalog.string("charge_live_chip_finish") }
    static var chargeLiveWhen: String { TextCatalog.string("charge_live_when") }
    /// iPhone: the card is a Live Activity, so what can stop it is Volt's Live Activities being off in Settings.
    static var chargeLiveActivitiesOff: String { TextCatalog.string("ios_charge_live_off") }
    static var chargeLivePerm: String { TextCatalog.string("ios_charge_live_perm") }
}

/// PageRows.liveSub: the warning first (on, but the card can't show), else "On the lock screen" while the card shows
/// there (its lock screen choice isn't Hidden), nothing while off.
enum ChargeLiveSub: Equatable {
    case none, blocked, lockScreen
    static func of(on: Bool, allowed: Bool, hiddenOnLock: Bool) -> ChargeLiveSub {
        if !on { return .none }
        if !allowed { return .blocked }
        return hiddenOnLock ? .none : .lockScreen
    }
}

struct ChargeLiveRow: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ChargeLiveRowContent(hub: model.chargeLive)
    }
}

private struct ChargeLiveRowContent: View {
    @ObservedObject var hub: ChargeLiveHub
    @State private var sheet = false

    var body: some View {
        let on = hub.enabled
        let value = on ? L.on : L.off
        let kind = ChargeLiveSub.of(on: on, allowed: hub.allowed, hiddenOnLock: hub.detail == .hidden)
        let sub: String? = kind == .blocked ? L.chargeLiveActivitiesOff : kind == .lockScreen ? L.chargeLiveLockTitle : nil
        VoltCard(padding: 0) {
            Button { sheet = true } label: {
                VStack(alignment: .leading, spacing: 0) {
                    ScheduleRowLayout(symbol: "bolt", title: L.chargeLiveRow, muted: false) {
                        Text(value)
                            .font(VoltType.rowValue.font)
                            .foregroundStyle(VoltPalette.muted)
                        Image(systemName: "chevron.right")
                            .voltSymbol(13, weight: .semibold)
                            .foregroundStyle(VoltPalette.muted)
                            .accessibilityHidden(true)
                    }
                    if let sub {
                        Text(sub)
                            .font(VoltType.caption.font)
                            .foregroundStyle(kind == .blocked ? VoltPalette.accentText : VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 2)
                            .padding(.bottom, 8)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sub.map { L.labelValueDetail(L.chargeLiveRow, value, $0) } ?? L.labelValue(L.chargeLiveRow, value))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("charge_live_row")
            // Live charging's search result lands here (charge_live, MainActivity's view tag).
            .searchAnchor(HubSearchTables.rowChargeLive)
        }
        .sheet(isPresented: $sheet) { ChargeLiveSheet(hub: hub) }
        #if DEBUG
        .onAppear { if ChargeLiveRenders.opensSheet { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { sheet = true } } }
        #endif
    }
}

/// Volt's own choices for live charging, saved as they change.
struct ChargeLiveSheet: View {
    @ObservedObject var hub: ChargeLiveHub
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let on = hub.enabled
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    Text(L.chargeLiveIntro)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    VoltCard(padding: 0) {
                        switchRow(on)
                            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                            .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
                    }
                    VoltSectionLabel(text: L.chargeLiveLockTitle)
                    Picker(L.chargeLiveLockTitle, selection: Binding(get: { hub.detail }, set: { hub.detail = $0 })) {
                        Text(L.chargeLiveLockDetails).tag(ChargeLiveState.Detail.details)
                        Text(L.chargeLiveLockLevel).tag(ChargeLiveState.Detail.level)
                        Text(L.chargeLiveLockHidden).tag(ChargeLiveState.Detail.hidden)
                    }
                    .pickerStyle(.segmented)
                    .opacity(on ? 1 : 0.5)
                    .accessibilityIdentifier("charge_live_lock")
                    // Android 16's status-bar chip: on the iPhone, the Dynamic Island's compact reading.
                    VoltSectionLabel(text: L.chargeLiveChipTitle)
                    Picker(L.chargeLiveChipTitle, selection: Binding(get: { hub.chip }, set: { hub.chip = $0 })) {
                        Text(L.chargeLiveLockLevel).tag(ChargeLiveState.Chip.level)
                        Text(L.chargeLiveChipFinish).tag(ChargeLiveState.Chip.finish)
                    }
                    .pickerStyle(.segmented)
                    .opacity(on ? 1 : 0.5)
                    .accessibilityIdentifier("charge_live_chip")
                    if on && !hub.allowed {
                        HStack(spacing: 12) {
                            Text(L.chargeLivePerm)
                                .font(VoltType.caption.font)
                                .foregroundStyle(VoltPalette.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(L.notificationsAllow) {
                                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                            }
                            .font(VoltType.caption.font.weight(.semibold))
                            .foregroundStyle(VoltPalette.accentText)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16).fill(VoltPalette.accent.opacity(0.12)))
                        .accessibilityIdentifier("charge_live_permission")
                    }
                    Text(L.chargeLiveWhen)
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.top, 8)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(L.chargeLiveRow)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    private func switchRow(_ on: Bool) -> some View {
        let binding = Binding<Bool>(get: { on }, set: { hub.enabled = $0 })
        return VStack(alignment: .leading, spacing: 0) {
            ScheduleRowLayout(symbol: "bolt", title: L.chargeLiveRow, muted: false) {
                Toggle(L.chargeLiveRow, isOn: binding).labelsHidden().tint(VoltPalette.accent)
            }
            Text(L.chargeLiveSwitchDetail)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 2)
                .padding(.bottom, 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.chargeLiveRow + ", " + L.chargeLiveSwitchDetail)
        .accessibilityValue(on ? L.on : L.off)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { hub.enabled = !on }
        .accessibilityIdentifier("charge_live_switch")
    }
}

#if DEBUG
/// Renders: the Battery page's sheet opens by itself (`-VoltRenderChargeLiveSheet`).
enum ChargeLiveRenders {
    static var opensSheet: Bool { ProcessInfo.processInfo.arguments.contains("-VoltRenderChargeLiveSheet") }
}
#endif
