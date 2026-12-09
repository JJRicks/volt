// Edit Home (CleanHomeScreen.showEdit, HomeQuickEditor.slots): the four quick actions as slots, each opening the
// picker with Clean's own actions first (Ride, Record, Battery alerts where offered) and then the Quick access
// catalogue in its order and groups, the controls this scooter offers. Picking saves this scooter's four
// (home_quick_v1_<profile id>); in a simulation they stay in memory. Above them, the style (HomeStylePicker: Clean or
// Widgets, as CleanHomeScreen.showEdit starts with it); a new style rebuilds Home, which closes the sheet as on Android.

import SwiftUI
import VoltKit

struct EditHomeSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var picking: Int?
    /// Clean Home's Edit (the style, then the four), or Settings › Home style's Quick actions (the four alone, titled so).
    let style: Bool

    init(picking: Int? = nil, style: Bool = true) {
        _picking = State(initialValue: picking)
        self.style = style
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    if style { stylePicker }
                    // Without a scooter there is nowhere to keep the four: the sheet doesn't offer them then (showEdit).
                    if HomeStylePage.showsScooterRows(model) {
                        if style { SettingsLabel(text: TextCatalog.string("home_edit_quick_actions")) }
                        SettingsGroup {
                            let ids = model.homeQuickIDs()
                            ForEach(Array(ids.enumerated()), id: \.offset) { index, id in
                                if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                                slot(index, id)
                            }
                        }
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.bottom, 24)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(TextCatalog.string(style ? "home_edit_title" : "home_edit_quick_actions"))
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

    /// HomeStylePicker, as Clean Home's Edit starts. A tap on either card is the owner's choice (HomeStylePrefs.markChosen),
    /// the same one too; a new style rebuilds Home, which closes the sheet.
    private var stylePicker: some View {
        HomeStylePicker(widgets: model.widgetsHome) { widgets in
            if EditHomeSheet.pickStyle(widgets, model) { dismiss() }
        }
    }

    /// A tap on a style card: always the owner's choice, the style already shown included (#943 F02); true when the style
    /// changed, which rebuilds Home and closes the sheet.
    @discardableResult
    static func pickStyle(_ widgets: Bool, _ model: AppModel) -> Bool {
        let changed = widgets != model.widgetsHome
        model.setWidgetsHome(widgets)
        return changed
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
        .buttonStyle(.voltRow)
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

    @State private var query = QuickActionPicker.renderQuery

    /// Renders only (-voltQuickSearch <words>): the picker opens with that search typed.
    static var renderQuery: String {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "voltQuickSearch") ?? ""
        #else
        return ""
        #endif
    }

    /// DashboardScreen.chooseQuickAction's search: the matches flat, in the sections' order, each with its own group
    /// (entry.groupLabel(): Battery alerts under Battery & charging, though it is listed with Clean's own under Ride;
    /// #943 F04); a name or group matches in the shown language or as stored, folded (SearchFold).
    static func matches(_ groups: [(String, [QuickAccessActions.Entry])], query raw: String) -> [(group: String, entry: QuickAccessActions.Entry)] {
        let q = SearchFold.fold(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return groups.flatMap { group in group.1.map { (group: $0.group, entry: $0) } }.filter { item in
            SearchFold.holds(item.entry.label, group: item.entry.group, q)
                || SearchFold.holds(EditHomeSheet.fullName(item.entry), group: item.group, q)
                || SearchFold.holdsShown(EditHomeSheet.fullName(item.entry), group: item.group, q)
        }
    }

    var body: some View {
        let groups = self.groups
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ScrollView {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                // The search box above the choices (Search settings), as Android's picker has.
                WidgetSearchField(hint: TextCatalog.string("dashboard_search_settings"), query: $query,
                                  spoken: TextCatalog.string("dashboard_search_quick_settings"))
                    .accessibilityIdentifier("quick-pick-search")
                if searching {
                    let found = QuickActionPicker.matches(groups, query: query)
                    if found.isEmpty {
                        Text(TextCatalog.string("dashboard_no_matching_settings"))
                            .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                            .padding(.horizontal, 4).padding(.vertical, 12)
                            .accessibilityIdentifier("quick-pick-none")
                    } else {
                        SettingsGroup {
                            ForEach(Array(found.enumerated()), id: \.element.entry.id) { index, item in
                                if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                                choice(item.entry, group: item.group, caption: true)
                            }
                        }
                    }
                } else {
                    ForEach(groups, id: \.0) { group in
                        SettingsLabel(text: group.0)
                        SettingsGroup {
                            ForEach(Array(group.1.enumerated()), id: \.element.id) { index, entry in
                                if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                                choice(entry, group: group.0, caption: false)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(VoltPalette.background.ignoresSafeArea())
    }

    /// One choice: its symbol and name (with its group under it in a search, as Android captions a match), a tick on
    /// the current one; one used in another slot is shown but can't be chosen.
    private func choice(_ entry: QuickAccessActions.Entry, group: String, caption: Bool) -> some View {
        Button { pick(entry.id) } label: {
            HStack(spacing: 12) {
                Image(systemName: CleanQuickActions.symbol(entry.icon, open: false))
                    .voltSymbol(18).foregroundStyle(VoltPalette.accentText).frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(EditHomeSheet.fullName(entry)).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                    if caption {
                        Text(group).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    }
                }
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
        .buttonStyle(.voltRow)
        .disabled(used.contains(entry.id))
        .opacity(used.contains(entry.id) ? 0.4 : 1)
        .modifier(QuickPickSpoken(words: own ? nil : Self.spoken(EditHomeSheet.fullName(entry), group: group,
                                                                selected: used.contains(entry.id) || entry.id == current,
                                                                toggle: QuickActionPicker.flips(entry, model.homeDescriptor))))
        // The Widgets sentence already ends "selected".
        .accessibilityAddTraits(own && entry.id == current ? .isSelected : [])
        .accessibilityIdentifier("quick-pick:" + entry.id)
    }
}

/// The Widgets picker's sentence for a choice (QuickActionPicker.spoken); Home style's own picker keeps the visible name.
private struct QuickPickSpoken: ViewModifier {
    let words: String?
    func body(content: Content) -> some View {
        if let words { content.accessibilityLabel(words) } else { content }
    }
}
