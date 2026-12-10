// Settings › Home style's Overview readings (HomeReadingsEditor.Row): one row, its title over the two readings' names,
// opening a sheet with the two slots (each the reading's icon, the slot's name over the reading's name, a chevron) and,
// while an odometer carry-over exists, the way to its explanation (DashboardScreen.ReadingChooser.odometerCarry). A slot
// opens the reading picker (chooseOverviewReading): a search field over HomeReadings' catalogue under its two groups,
// each reading with its icon, its name and, under it, its latest value in the owner's units ("Not reported" where this
// scooter has none yet) or, for the reading the other slot holds, that slot's name; the slot's own is checked; "No
// matching readings" when the search finds none.

import SwiftUI
import VoltKit

enum HomeReadingsText {
    static var title: String { TextCatalog.string("dashboard_overview_readings") }
    static func slot(_ slot: Int) -> String { TextCatalog.string(slot == 0 ? "dashboard_overview_reading_first" : "dashboard_overview_reading_second") }
    static func slotSpoken(_ slot: String, _ reading: String) -> String { TextCatalog.string("dashboard_overview_reading_slot", slot, reading) }
    static var notReported: String { TextCatalog.string("common_not_reported") }

    /// A slot's reading as HomeReadingsEditor.slot names it: the card's full name (DashboardScreen.cardLabel: "Total
    /// odometer"), where the row's line keeps the short one.
    static func slotName(_ key: String) -> String { VoltDashboard.cardLabel(key) }

    /// The row's line: the two names as the card first shows them, joined by the language's list separator.
    static func summary(_ keys: [String]) -> String {
        keys.map(HomeStylePage.name).joined(separator: TextCatalog.string("hub_list_separator"))
    }

    /// DashboardScreen.readingMatches: the reading's name, group, key and shown name in one line, lowercased, holds the
    /// query; else the shown or full names with the shown group, folded as the query is (SearchFold: case and accents).
    static func matches(_ key: String, query raw: String) -> Bool {
        let query = fold(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if query.isEmpty { return true }
        let metric = Telemetry().metrics.first { $0.key == key }
        let label = metric?.label ?? HomeStylePage.name(key)
        let group = HomeReadings.group(key) ?? ""
        let line = (label + " " + group + " " + key + " " + ScooterReadingLabels.label(key, fallback: label)).lowercased()
        if line.contains(query) { return true }
        let shownGroup = ScooterReadingLabels.group(group)
        for name in [label + " " + group, ScooterReadingLabels.label(key, fallback: label) + " " + shownGroup,
                     ScooterReadingLabels.full(key, fallback: label) + " " + shownGroup] where fold(name).contains(query) {
            return true
        }
        return false
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// The two slots and the carry-over's row, in a sheet.
struct HomeReadingsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// The carry-over's explanation, opened once this sheet has closed.
    let openCarry: () -> Void
    @State private var picking: Int?

    var body: some View {
        let keys = model.homeReadingKeys()
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsGroup {
                        ForEach(0..<HomeReadings.count, id: \.self) { slot in
                            if slot > 0 { SettingsDivider() }
                            HomeReadingsSlotRow(icon: HomeReadingGlyph.key(keys[slot]), caption: HomeReadingsText.slot(slot),
                                                name: HomeReadingsText.slotName(keys[slot]),
                                                spoken: HomeReadingsText.slotSpoken(HomeReadingsText.slot(slot), HomeReadingsText.slotName(keys[slot])),
                                                identifier: "home-reading-slot-\(slot + 1)") { picking = slot }
                        }
                    }
                    if let carry = carryLine {
                        SettingsGroup {
                            HomeReadingsSlotRow(icon: HomeReadingGlyph.key(HomeReadings.odometer), caption: nil, name: carry.title, under: carry.includes,
                                                spoken: carry.title + ", " + carry.includes, identifier: "home-reading-carry") {
                                dismiss()
                                openCarry()
                            }
                        }
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.bottom, 24)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(HomeReadingsText.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(TextCatalog.string("common_close")) { dismiss() } } }
            #if DEBUG
            .onAppear {
                if RenderSetup.current?.screen == "home-readings-picker" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { picking = 1 }
                }
            }
            #endif
            .navigationDestination(item: $picking) { slot in
                HomeReadingPicker(slot: slot, keys: keys) { key in
                    model.chooseHomeReading(slot, key)
                    dismiss()
                }
            }
        }
    }

    /// "Odometer carried over" with what is carried over, while a carry-over exists (else none).
    private var carryLine: (title: String, includes: String)? {
        guard let record = model.odometerRecord, let last = record.last, record.carriedKm > 0 else { return nil }
        let carried = ReadingText.dashboard(key: "odometer_km", number: record.carriedKm, units: UnitPreferences.units(),
                                            temperature: UnitPreferences.temperature()) ?? JavaFormat.fixed(record.carriedKm, 1)
        let includes = record.carries.count == 1
            ? TextCatalog.string("dashboard_odometer_carry_includes", carried, OdometerCarrySheet.date(last.wall))
            : TextCatalog.string("dashboard_odometer_carry_includes_many", carried, OdometerCarrySheet.date(last.wall))
        return (TextCatalog.string("dashboard_odometer_carry_title"), includes)
    }
}

/// A sheet row: the 20 pt icon in the accent, a caption over the name (or the name over a caption), and the chevron;
/// at least 60 pt tall.
struct HomeReadingsSlotRow: View {
    let icon: String
    let caption: String?
    let name: String
    var under: String? = nil
    let spoken: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                HomeReadingGlyph.view(icon, size: 20).foregroundStyle(VoltPalette.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    if let caption { Text(caption).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
                    Text(name).font(VoltTypeSpec(.regular, 15, .body).font).foregroundStyle(VoltPalette.text)
                    if let under { Text(under).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12).padding(.trailing, 8)
                VoltLineIcon(key: "chevron", size: 15).foregroundStyle(VoltPalette.muted)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal + 4)
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }
}

/// The picker for one slot (chooseOverviewReading).
struct HomeReadingPicker: View {
    let slot: Int
    let keys: [String]
    let pick: (String) -> Void
    @EnvironmentObject private var model: AppModel
    @State private var query = ""

    var body: some View {
        let groups = HomeReadingPicker.groups(query: query)
        ScrollView {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                TextField(TextCatalog.string("dashboard_search_readings"), text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(VoltType.body.font)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
                    .accessibilityLabel(TextCatalog.string("dashboard_search_readings"))
                if groups.isEmpty {
                    Text(TextCatalog.string("dashboard_no_matching_readings"))
                        .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 12).padding(.vertical, 24)
                }
                ForEach(groups, id: \.0) { group in
                    SettingsLabel(text: L.group(group.0))
                    SettingsGroup {
                        ForEach(Array(group.1.enumerated()), id: \.element) { index, key in
                            if index > 0 { SettingsDivider() }
                            choice(key)
                        }
                    }
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.bottom, 24)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationTitle(HomeReadingsText.slot(slot))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ key: String) -> some View {
        let name = HomeStylePage.name(key)
        let below = HomeReadingPicker.below(key, slot: slot, keys: keys, value: value(key))
        let selected = key == keys[slot]
        return Button { pick(key) } label: {
            HStack(spacing: 0) {
                HomeReadingGlyph.view(HomeReadingGlyph.key(key), size: 20).foregroundStyle(VoltPalette.accentText)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(VoltTypeSpec(.regular, 14, .body).font).foregroundStyle(VoltPalette.text)
                    Text(below).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12)
                if selected {
                    VoltLineIcon(key: "check", size: 20).foregroundStyle(VoltPalette.accentText).padding(.leading, 8)
                }
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal + 4)
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name + ", " + below)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("overview-reading-choice:" + key)
    }

    /// The reading's latest value in the owner's units, or nil where this scooter has none yet.
    private func value(_ key: String) -> String? {
        // Odometer and Drive mode as the card shows them (in the units; the mode's name), every other as Data's readings.
        if let c = model.homeConnection, key == HomeReadings.driveMode || key == HomeReadings.odometer {
            let r = DashboardState(c).r
            if key == HomeReadings.driveMode { return r.driveMode }
            guard r.odometer.raw != nil else { return nil }
            return ValueText(r.odometer).joined
        }
        guard let readings = model.homeConnection?.readings,
              let metric = readings.groups.lazy.flatMap(\.metrics).first(where: { $0.key == key }), metric.value != nil else { return nil }
        return VoltDashboard.readingValue(metric, signed: readings.currentSigned)
    }

    /// The line under a reading: the other slot's name for the reading it holds, else the value or "Not reported".
    static func below(_ key: String, slot: Int, keys: [String], value: String?) -> String {
        if key == keys[1 - slot] { return HomeReadingsText.slot(1 - slot) }
        return value ?? HomeReadingsText.notReported
    }

    /// The catalogue by group, only the readings the search finds; a group with none is left out.
    static func groups(query: String) -> [(String, [String])] {
        var out: [(String, [String])] = []
        for key in HomeReadings.catalog where HomeReadingsText.matches(key, query: query) {
            let group = HomeReadings.group(key) ?? ""
            if let i = out.firstIndex(where: { $0.0 == group }) { out[i].1.append(key) } else { out.append((group, [key])) }
        }
        return out
    }
}
