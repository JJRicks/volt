// Edit Home (CleanHomeScreen.showEdit, HomeQuickEditor.slots): the four quick actions as slots, each opening the
// picker with Clean's own actions first (Ride, Record, Battery alerts where offered) and then the Quick access
// catalogue in its order and groups, the controls this scooter offers. Picking saves this scooter's four
// (home_quick_v1_<profile id>); in a simulation they stay in memory. The style choice (Clean or Widgets) stays hidden
// until Widgets exists on the iPhone.

import SwiftUI
import VoltKit

struct EditHomeSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var picking: Int?

    init(picking: Int? = nil) { _picking = State(initialValue: picking) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    SettingsLabel(text: TextCatalog.string("home_edit_quick_actions"))
                    SettingsGroup {
                        let ids = model.homeQuickIDs()
                        ForEach(Array(ids.enumerated()), id: \.offset) { index, id in
                            if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                            slot(index, id)
                        }
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.bottom, 24)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(TextCatalog.string("home_edit_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
            .navigationDestination(item: $picking) { index in
                QuickActionPicker(current: model.homeQuickIDs()[index], used: EditHomeSheet.usedElsewhere(model.homeQuickIDs(), index)) { picked in
                    var next = model.homeQuickIDs()
                    next[index] = picked
                    model.saveHomeQuick(next)
                    dismiss()
                }
            }
        }
        .accessibilityIdentifier("home-edit")
    }

    /// HomeQuickEditor.fullName: the entry's own name, with the Widgets pill's capitals ("RIDE") read as the name Clean
    /// shows ("Ride").
    static func fullName(_ entry: QuickAccessActions.Entry) -> String {
        let round = HomeRoundNames.ladder(entry).compactMap { $0 }.first(where: { !$0.isEmpty })
        if let round, round != entry.label, round.lowercased() == entry.label.lowercased() { return round }
        return entry.label
    }

    private func slot(_ index: Int, _ id: String) -> some View {
        let entry = HomeQuickActions.entry(id)
        let name = entry.map(EditHomeSheet.fullName) ?? id
        return Button { picking = index } label: {
            HStack(spacing: 12) {
                Image(systemName: CleanQuickActions.symbol(entry?.icon ?? "tune", open: false))
                    .voltSymbol(20).foregroundStyle(VoltPalette.accent).frame(width: 28).accessibilityHidden(true)
                Text(name).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TextCatalog.string("home_edit_quick_slot", index + 1, name))
        .accessibilityIdentifier("home-edit-slot-\(index + 1)")
    }
}

extension EditHomeSheet {
    /// The actions in the other slots (HomeQuickEditor: an action used elsewhere is disabled in the picker).
    static func usedElsewhere(_ ids: [String], _ index: Int) -> Set<String> {
        Set(ids.enumerated().filter { $0.offset != index }.map(\.element))
    }
}

/// The quick-action picker: Clean's own, then the catalogue by group, the controls this scooter offers. An action
/// already in another slot is shown but can't be chosen (Android disables it). A widget's picker (`own` false) has no
/// Clean actions of its own, as Android's chooseQuickAction gives a widget none.
struct QuickActionPicker: View {
    /// A Widgets Quick settings card's choice as said (DashboardScreen.quickChoice): its name and group, "toggle" for a
    /// control flipped in place, "selected" for one already on the card.
    static func spoken(_ name: String, group: String, selected: Bool, toggle: Bool) -> String {
        if selected { return TextCatalog.string("dashboard_shortcut_selected", name, group) }
        return TextCatalog.string(toggle ? "dashboard_shortcut_toggle" : "dashboard_shortcut", name, group)
    }

    let current: String
    let used: Set<String>
    var own = true
    let pick: (String) -> Void
    @EnvironmentObject private var model: AppModel

    private var groups: [(String, [QuickAccessActions.Entry])] {
        let d = model.homeDescriptor
        var out: [(String, [QuickAccessActions.Entry])] = []
        let lab = d.map(ControlPanel.experimentalKeys)
        let own = self.own ? HomeQuickActions.ownEntries(chargeAlertsOffered: d.map { ChargeAlertPolicy.offered($0) } ?? false) : []
        if !own.isEmpty { out.append((TextCatalog.string("hub_subject_ride"), own)) }
        for entry in QuickAccessActions.catalog() where !(own.contains { $0.id == entry.id }) {
            // A control the model offers only as an Experimental try (K100 cruise) stays: its shortcut opens the try,
            // as Android's picker keeps every catalogue control (#887 r1 F02).
            if let key = entry.featureKey, let d, !HomeQuickActions.offered(d, key), lab?.contains(key) != true { continue }
            // A control the iPhone never offers as a try (ControlPanel.triedOnAndroidOnly) has no tile either.
            if let key = entry.featureKey, let d, ControlPanel.triedOnAndroidOnly(key, d) { continue }
            // A shortcut to a page the iPhone doesn't have yet (Search, Experimental controls, Data storage) isn't offered.
            if let page = HubRoutes.pageFor(entry.id), !AreaRegistry.shared.hasPage(page) { continue }
            // A control that opens a page the iPhone doesn't have yet (an Experimental control's Service › Experimental
            // controls) isn't offered either: it would open Service instead (#813 r1 F04).
            // Experimental is the model's own call, connected or not (#813 r2 F01); a live row only without a model.
            if let feature = entry.feature {
                let row = model.homeConnection.flatMap { CleanHomeQuickLogic.row($0, feature.key) }
                let lab = lab?.contains(feature.key) ?? (row?.kind == .experimental)
                if let page = HubRoutes.forFeature(feature, lab: lab), !AreaRegistry.shared.hasPage(page) { continue }
            }
            if let i = out.firstIndex(where: { $0.0 == entry.group }) { out[i].1.append(entry) } else { out.append((entry.group, [entry])) }
        }
        return out
    }

    /// Whether a choice is said as flipped in place ("toggle"): a direct on/off control, never one this model offers only
    /// as an Experimental try (K100 cruise opens its try; #924 r1 F01).
    static func flips(_ entry: QuickAccessActions.Entry, _ d: DeviceDescriptor?) -> Bool {
        guard entry.directToggle else { return false }
        guard let key = entry.featureKey, let d else { return true }
        return !ControlPanel.experimentalKeys(d).contains(key)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                ForEach(groups, id: \.0) { group in
                    SettingsLabel(text: group.0)
                    SettingsGroup {
                        ForEach(Array(group.1.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                            Button { pick(entry.id) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: CleanQuickActions.symbol(entry.icon, open: false))
                                        .voltSymbol(18).foregroundStyle(VoltPalette.accentText).frame(width: 28)
                                        .accessibilityHidden(true)
                                    Text(EditHomeSheet.fullName(entry)).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if entry.id == current {
                                        Image(systemName: "checkmark").foregroundStyle(VoltPalette.accentText).accessibilityHidden(true)
                                    }
                                }
                                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                                .padding(.vertical, VoltMetrics.rowPaddingVertical)
                                .frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(used.contains(entry.id))
                            .opacity(used.contains(entry.id) ? 0.4 : 1)
                            .modifier(QuickPickSpoken(words: own ? nil : Self.spoken(EditHomeSheet.fullName(entry), group: group.0,
                                                                                    selected: used.contains(entry.id) || entry.id == current,
                                                                                    toggle: QuickActionPicker.flips(entry, model.homeDescriptor))))
                            // The Widgets sentence already ends "selected".
                            .accessibilityAddTraits(own && entry.id == current ? .isSelected : [])
                            .accessibilityIdentifier("quick-pick:" + entry.id)
                        }
                    }
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.bottom, 24)
        }
        .background(VoltPalette.background.ignoresSafeArea())
    }
}

/// The Widgets picker's sentence for a choice (QuickActionPicker.spoken); Home style's own picker keeps the visible name.
private struct QuickPickSpoken: ViewModifier {
    let words: String?
    func body(content: Content) -> some View {
        if let words { content.accessibilityLabel(words) } else { content }
    }
}
