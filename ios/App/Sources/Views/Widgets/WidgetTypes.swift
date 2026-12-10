// Each Widgets Home card's content (DashboardScreen.Tile.build and the classes it builds), drawn as Android draws it.

import SwiftUI
import VoltKit

// MARK: Scooter overview (OverviewCard): Battery, the percentage, the range line, the photo, the bar, the readings.

struct OverviewWidget: View {
    let readings: WidgetReadings
    let keys: [String]
    let descriptor: DeviceDescriptor?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    /// OverviewCard.fit: the photo only takes width the percentage and range can spare: it shows where the card, less
    /// the photo's min(150, 42% of the card) and its 10 pt gap, still leaves 116 pt times the text size. At a narrow card
    /// with large text it gives way, so "Battery" keeps its line (never broken inside the word). 0 (not measured yet):
    /// shown, as before.
    static func photoFits(width: CGFloat, textScale: CGFloat) -> Bool {
        guard width > 0 else { return true }
        let photo: CGFloat = min(150, (width * 0.42).rounded())
        return width - photo - 10 >= 116 * max(1, textScale)
    }

    var body: some View {
        let r = readings.state.r
        let photoFits = OverviewWidget.photoFits(width: width, textScale: WidgetsGrid.textScale(typeSize))
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(TextCatalog.string("dashboard_battery")).font(VoltType.cardCaption.font).foregroundStyle(VoltPalette.muted)
                    BatteryPercentText(percent: r.batteryPercent, live: r.batteryLive)
                    if let range = r.rangeLeftText {
                        Text(range).font(VoltType.rangeLine.font).foregroundStyle(VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true) // wraps between words, never cut
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if photoFits, let image = ParkedPhoto.image(for: descriptor) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 120, maxHeight: 120).accessibilityHidden(true)
                }
            }
            WidgetBar(fraction: Double(r.batteryPercent ?? 0) / 100, live: r.batteryLive).padding(.top, 12)
            if !keys.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(keys, id: \.self) { key in
                        let value = readings.value(key)
                        VStack(alignment: .leading, spacing: 2) {
                            WidgetLabel(rungs: readings.rungs(key), glyph: WidgetReadings.glyph(key))
                            WidgetValueText(value: value, size: 20, accent: key == "driving_mode")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(readings.label(key) + ", " + value.spoken)
                        .widgetTooltip(readings.tooltip(key), short: readings.rungs(key).last)
                    }
                }
                .padding(.top, 12)
            }
        }
        .onGeometryChange(for: CGFloat.self) { (p: GeometryProxy) -> CGFloat in p.size.width } action: { (w: CGFloat) in width = w }
    }
}

/// The battery's big percentage with its small %, muted while last known.
struct BatteryPercentText: View {
    let percent: Int?
    let live: Bool
    var size: CGFloat = 58

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(percent.map(String.init) ?? L.noReading).font(VoltTypeSpec(.bold, size, .largeTitle).font)
            if percent != nil { Text("%").font(VoltTypeSpec(.bold, (size * 0.42).rounded(), .title).font) }
        }
        .foregroundStyle(live || percent == nil ? VoltPalette.text : VoltPalette.stale)
        .lineLimit(1)
        .minimumScaleFactor(24 / size)
        .accessibilityLabel(percent.map { String($0) + "%" + (live ? "" : ", " + L.lastKnown) } ?? L.noReading)
    }
}

/// The battery bar: 8 pt, the accent over the track, muted while last known.
struct WidgetBar: View {
    let fraction: Double
    let live: Bool
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(VoltPalette.track)
                Capsule().fill(live ? VoltPalette.accent : VoltPalette.stale).frame(width: max(0, min(1, fraction)) * g.size.width)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

// MARK: Reading tiles (ReadingTiles): small separate cards, icon, name, value.

struct ReadingTilesWidget: View {
    let readings: WidgetReadings
    let keys: [String]
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The card's room, for the one cell width every tile's mode follows.
    @State private var room: CGSize = .zero

    var body: some View {
        // ReadingTiles.textFactor: Volt's text size times the system's, never under 1.
        let factor: CGFloat = max(1, WidgetsGrid.textScale(typeSize))
        let cramped = ReadingTilesLayout.cramped(count: keys.count, room: room, factor: factor)
        ReadingTilesLayout(factor: factor) {
            ForEach(keys, id: \.self) { key in
                ReadingTileCell(readings: readings, key: key, cramped: cramped)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
    }
}

/// ReadingTiles.onMeasure: the tiles across the card, wrapping to two per row (or one) before a tile becomes narrower
/// than about 88 points of text, but only into rows the card's height holds (a 44-point label and value each); three
/// thin pillars in a tall card wrap 2 + 1 (ReadingSpan.splitThree). A part-filled last row: the last tile takes the
/// empty cells (ReadingSpan.last). Each row shares the card's height.
struct ReadingTilesLayout: Layout {
    let factor: CGFloat

    static let minimumDp: CGFloat = 88
    static let rowDp: CGFloat = 44
    /// ReadingTiles.FULL_TILE_DP: a full tile's height at 1x text.
    static let fullTileDp: CGFloat = 96

    /// The column count, Android's ints: width and budget (0: no height limit) in points, at text factor `factor`.
    static func columns(count: Int, width: Int, budget: Int, gap: Int, factor: CGFloat) -> Int {
        guard count > 0 else { return 1 }
        let minimum = Int((minimumDp * factor).rounded())
        let row = Int((rowDp * factor).rounded())
        let maxRows = budget > 0 ? max(1, (budget + gap) / (row + gap)) : count
        var columns = count
        while columns > 1 && (width - (columns - 1) * gap) / columns < minimum {
            let next = columns == 4 ? 2 : columns - 1
            if (count + next - 1) / next > maxRows { break }
            columns = next
        }
        let full = Int((fullTileDp * factor).rounded())
        if ReadingSpan.splitThree(count: count, columns: columns, width: width, budget: budget, gap: gap, fullTile: full) { columns = 2 }
        return columns
    }

    /// ReadingTiles.onMeasure's cramped: one cell (not the last tile's span: every tile shares the mode) narrower than
    /// the text's minimum. Its tiles start at values only and keep 6 points at their sides.
    static func cramped(count: Int, room: CGSize, factor: CGFloat) -> Bool {
        guard count > 0, room.width > 0 else { return false }
        let gap = Int(WidgetsGrid.gap)
        let columns = Self.columns(count: count, width: Int(room.width), budget: Int(room.height), gap: gap, factor: factor)
        let cell: Int = (Int(room.width) - (columns - 1) * gap) / columns
        return cell < Int((minimumDp * factor).rounded())
    }

    private func grid(_ bounds: CGSize, count: Int) -> (columns: Int, rows: Int, cell: CGFloat, row: CGFloat) {
        let gap = Int(WidgetsGrid.gap)
        let columns = Self.columns(count: count, width: Int(bounds.width), budget: Int(bounds.height), gap: gap, factor: factor)
        let rows = (count + columns - 1) / max(1, columns)
        let cell = max(1, (bounds.width - CGFloat(columns - 1) * WidgetsGrid.gap) / CGFloat(columns))
        let row = max(1, (bounds.height - CGFloat(rows - 1) * WidgetsGrid.gap) / CGFloat(max(1, rows)))
        return (columns, rows, cell, row)
    }

    /// The card's room; asked without one, the tiles' own sizes (one row across, or each row as tall as its tallest).
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let gaps = CGFloat(max(0, subviews.count - 1)) * WidgetsGrid.gap
        let width: CGFloat = proposal.width ?? subviews.reduce(gaps) { $0 + $1.sizeThatFits(.unspecified).width }
        if let height = proposal.height { return CGSize(width: width, height: height) }
        let g = grid(CGSize(width: width, height: 0), count: subviews.count)
        let tallest = subviews.map { $0.sizeThatFits(ProposedViewSize(width: g.cell, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: CGFloat(g.rows) * tallest + CGFloat(max(0, g.rows - 1)) * WidgetsGrid.gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let count = subviews.count
        guard count > 0 else { return }
        let g = grid(bounds.size, count: count)
        let span = ReadingSpan.last(count: count, columns: g.columns)
        for (index, subview) in subviews.enumerated() {
            let column = index % g.columns, row = index / g.columns
            let cells = index == count - 1 ? span : 1
            let width = CGFloat(cells) * g.cell + CGFloat(cells - 1) * WidgetsGrid.gap
            let x = bounds.minX + CGFloat(column) * (g.cell + WidgetsGrid.gap)
            let y = bounds.minY + CGFloat(row) * (g.row + WidgetsGrid.gap)
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: g.row))
        }
    }
}

/// One reading tile (ReadingTiles' cell): its icon, name and value, in the first of Android's modes that fits the
/// row's height: full (the icon over the name), inline (a smaller icon beside the name), the name alone, the value
/// alone. While the tile draws its icon (full, inline) the name never falls back to drawing it again
/// (DashboardCaption.iconBeside); the name alone does. A cramped tile (a cell narrower than its text's minimum) starts at
/// the value alone, as Android's search does (from = VALUE), and keeps 6 points at its sides instead of 14.
private struct ReadingTileCell: View {
    let readings: WidgetReadings
    let key: String
    let cramped: Bool

    var body: some View {
        let side: CGFloat = cramped ? 6 : 14
        Group {
            if cramped {
                valueOnly(side)
            } else {
                ViewThatFits(in: .vertical) {
                    full(side)
                    inline(side)
                    plain(side)
                    valueOnly(side)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(VoltPalette.surface))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(readings.label(key) + ", " + readings.value(key).spoken)
        .widgetTooltip(readings.tooltip(key), short: readings.rungs(key).last)
    }

    private var value: some View { WidgetValueText(value: readings.value(key), size: 19) }
    private var glyph: String { WidgetReadings.glyph(key) }

    private func name(iconBeside: Bool) -> some View {
        WidgetLabel(rungs: readings.rungs(key), glyph: glyph, iconBeside: iconBeside)
    }

    private func full(_ side: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetGlyph(key: glyph, size: 18).foregroundStyle(VoltPalette.accentText)
            Spacer(minLength: 0)
            name(iconBeside: true)
            value
        }
        .padding(.horizontal, side).padding(.vertical, 12)
    }

    private func inline(_ side: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                WidgetGlyph(key: glyph, size: 15).foregroundStyle(VoltPalette.accentText)
                name(iconBeside: true)
            }
            Spacer(minLength: 0)
            value
        }
        .padding(.horizontal, side).padding(.vertical, 4)
    }

    private func plain(_ side: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            name(iconBeside: false)
            Spacer(minLength: 0)
            value
        }
        .padding(.horizontal, side).padding(.vertical, 4)
    }

    private func valueOnly(_ side: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            value
            Spacer(minLength: 0)
        }
        .padding(.horizontal, side).padding(.vertical, 4)
    }
}

// MARK: Setting tiles (QuickAccessGrid, tiles): the lead tile filled while live; toggles show their power cue.

struct SettingTilesWidget: View {
    let ids: [String]
    @ObservedObject var connection: ScooterConnection
    let actions: WidgetActions
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: WidgetsGrid.gap) {
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                if let entry = QuickAccessActions.find(id) {
                    SettingTile(entry: entry, lead: index == 0, connection: connection, alerts: model.chargeAlerts,
                                tap: { actions.quick(id) })
                }
            }
        }
    }
}

/// A Lock Setting tile's words: Updating while a change waits, else Locked or Unlocked, a dash when unknown.
enum SettingTileWords {
    static func lock(_ bar: ControlPanel.LockBar) -> String {
        bar.pending ? TextCatalog.string("dashboard_model_tile_updating") : confirmedLock(bar)
    }

    /// The confirmed state's word: Locked, Unlocked, or the dash (never guessed).
    static func confirmedLock(_ bar: ControlPanel.LockBar) -> String {
        bar.state == .locked ? L.locked : bar.state == .unlocked ? L.unlocked : L.noReading
    }

    /// What VoiceOver says for a lock shortcut (the Setting tile, Clean's quick action) while a change waits: the
    /// confirmed state, then Updating ("Locked, Updating"), as the lock switch says it (its label, then its value; #1066
    /// F02). With no live link the state is the last known one, said so (#1068: never a stale state as current). nil when
    /// nothing waits.
    static func lockWaitingSpoken(_ bar: ControlPanel.LockBar) -> String? {
        guard bar.pending else { return nil }
        let state = confirmedLock(bar)
        let said = bar.live || bar.state == .unknown ? state : ControlsText.lastKnownValue(state)
        return said + TextCatalog.string("dashboard_model_tile_desc_part", ControlsText.updatingAccessibility)
    }
}

struct SettingTile: View {
    let entry: QuickAccessActions.Entry
    let lead: Bool
    @ObservedObject var connection: ScooterConnection
    /// The Battery alerts tile redraws when the alerts change, as Clean Home's action does (#813 r2 F09).
    @ObservedObject var alerts: ChargeAlertHub
    let tap: () -> Void
    @EnvironmentObject private var model: AppModel
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The tile's own width, for its cue (SettingTile.showsCue).
    @State private var width: CGFloat = 0
    /// Each tile's last drawn value by id, for the tests (as LimitedModelBanner.appearances).
    nonisolated(unsafe) static var drawn: [String: String] = [:]
    static func note(_ id: String, _ value: String) { drawn[id] = value }

    /// QuickAccessGrid.tileLabel: Top speed's and Charge schedule's own short names, the control's tile rung, else the
    /// shortcut's short name.
    static func label(_ entry: QuickAccessActions.Entry) -> String {
        if entry.id == "feature:maximum_speed" { return TextCatalog.string("dashboard_model_tile_top_speed") }
        if entry.id == "feature:timed_charging" { return TextCatalog.string("dashboard_model_tile_charge_schedule_short") }
        return HomeRoundNames.rung(entry.featureKey) ?? entry.shortLabel
    }

    /// QuickAccessGrid.tileSpokenName.
    static func spokenName(_ entry: QuickAccessActions.Entry) -> String {
        entry.id == "feature:timed_charging" ? TextCatalog.string("dashboard_model_tile_charge_schedule") : entry.label
    }

    struct Look: Equatable {
        var value: String; var live: Bool; var toggle: Bool; var on: Bool; var available: Bool
        /// The shorter whole value the tile falls back to when the full one doesn't fit even at its smallest size.
        var short: String? = nil
        /// Its readback has no words: VoiceOver hears ", unreadable value" after its name (#941 F02).
        var unreadable = false
        /// A labelled sentinel the resolver won't change from (#979 F06, QuickAccessActions.sentinelRefused): muted words, no
        /// lead accent, and VoiceOver hears the Controls row's words after the value (refusedNote).
        var refusedNote: String? = nil
        var refused: Bool { refusedNote != nil }
        /// What VoiceOver says in place of the value, where it differs from the drawn words (a lock change waiting:
        /// SettingTileWords.lockWaitingSpoken).
        var spoken: String? = nil
    }

    private func look() -> Look {
        if let kind = HomeChargeQuick.kind(entry.id) {
            // A charge control reads Volt's charge schedule (QuickAccessGrid's chargeControl), as Clean's actions do.
            let plan = model.chargeSchedule.view.map(HomeChargeQuick.Plan.init)
            let ready = connection.phase == .ready, measuring = model.chargeSchedule.measuring
            let words = HomeChargeQuick.stateWords(kind, plan: plan, measuring: measuring, clock: CleanHomeQuickLogic.clockText,
                                                   minuteClock: CleanHomeQuickLogic.minuteText) ?? L.noReading
            let live = HomeChargeQuick.available(kind, plan: plan, live: ready, measuring: measuring) == true
            return Look(value: words, live: live, toggle: kind == .manual, on: plan?.manualEnabled == true, available: live)
        }
        if let own = ownLook() { return own }
        let variant = entry.featureKey.flatMap { connection.controlVariant($0) }
        let decision = entry.featureKey.flatMap { connection.session?.decision($0) }
        return SettingTile.controlLook(CleanHomeQuickLogic.row(connection, entry.featureKey), connection.controls, units: units,
                                       variant: variant, decision: decision)
    }

    /// A control tile's look: live by Clean Home's own rule (CleanHomeQuickLogic.valueLive: QuickAccessGrid's
    /// featureLive, so a status past its 7 s window dims the tile and its circle together; #933 F04).
    /// An unreadable readback (CleanHomeQuickLogic.unreadable) shows no value, a dash, as Android's tile does (#941 F02).
    /// A labelled sentinel has a short form for a narrow tile ("80%" for "Default (80%)"; #979 F05), and while the live
    /// `decision` refuses changes from it (#979 F06) the tile is muted and says the Controls row's words.
    static func controlLook(_ row: ControlPanel.Row?, _ controls: ControlPanel.Snapshot, units: String,
                            variant: FeatureVariant? = nil, decision: CapabilityResolver.Decision? = nil) -> Look {
        let live = CleanHomeQuickLogic.valueLive(row, controls)
        let unknown = CleanHomeQuickLogic.unreadable(row, variant) && row?.pending != true
        let value = unknown ? L.noReading : SettingTile.valueText(row, units: units)
        let short = unknown ? nil : SettingTile.sentinelShortText(row, variant) ?? SettingTile.shortValueText(row, units: units)
        let toggle = row?.kind == .toggle
        let on = toggle && row?.current != nil && row?.current == row?.onValue
        var look = Look(value: value, live: live, toggle: toggle, on: on, available: live && row?.pending == false, short: short)
        look.unreadable = unknown
        if !unknown, let current = row?.current, let decision, QuickAccessActions.sentinelRefused(decision, current) {
            look.refusedNote = QuickAccessActions.refusedNote(decision)
        }
        return look
    }

    /// QuickAccessGrid: a labelled sentinel's short form, the narrow-label ladder's second rung (full, then short, never
    /// cut; #979 F05); nil while a change waits ("Updating") or for any other value.
    static func sentinelShortText(_ row: ControlPanel.Row?, _ variant: FeatureVariant?) -> String? {
        guard let row, !row.pending, let current = row.current else { return nil }
        return QuickAccessActions.sentinelShort(variant, current)
    }

    /// What VoiceOver says of a tile's value: the value, or that it's the last known one; a refused sentinel's then says
    /// why it can't be changed (QuickAccessGrid: dashboard_model_tile_desc_part with the row's words).
    /// The Lock tile's look from Home's lock bar: its word (Updating… while a change waits), and VoiceOver the confirmed
    /// state then Updating meanwhile (#1066 F02).
    static func lockLook(_ bar: ControlPanel.LockBar) -> Look {
        Look(value: SettingTileWords.lock(bar), live: bar.live, toggle: false, on: false, available: bar.live && !bar.pending,
             spoken: SettingTileWords.lockWaitingSpoken(bar))
    }

    static func spokenValue(_ l: Look) -> String {
        if let spoken = l.spoken { return spoken }
        let value = l.live ? l.value : ControlsText.lastKnownValue(l.value)
        guard let note = l.refusedNote else { return value }
        return value + TextCatalog.string("dashboard_model_tile_desc_part", note)
    }

    /// A control tile's value: Updating while a change waits; no current value (a short status frame left it out) is
    /// no state at all, never Off (QuickAccessGrid: value null); otherwise the full option name (DisplayUnits.
    /// featureValueText, "6 hours"), not the phone row's short form, a speed in the rider's units (Row.shown: a UT5 MAX
    /// speed cap reads mph with miles set, as Android's tile; #924 r1 F04).
    static func valueText(_ row: ControlPanel.Row?, units: String) -> String {
        guard let row else { return L.noReading }
        if row.pending { return TextCatalog.string("dashboard_model_tile_updating") }
        guard let current = row.current else { return L.noReading }
        let shown = row.shown(units: units)
        return shown.options.first { $0.value == current }?.label ?? shown.currentText ?? L.noReading
    }

    /// The value's sizes, largest first: Android's 18 sp down to its 12 sp floor, at the tile's 19 pt (12 sp is 12.67 pt
    /// here; #941 F03: a value such as "Dual motor" gets that last step before anything is cut).
    static let valueSizes: [CGFloat] = [19, 17.5, 16, 14.5, 13.5, 19 * 12 / 18]

    /// QuickAccessGrid.measureTile: a tile narrower than cueMinWidth (times the text scale, at least 1) has no cue, its
    /// chevron or power cue (Android's icon GONE), so at 320 pt with four tiles a value such as the charge limit's "80%"
    /// gets the room instead of an ellipsis (P4, port I). A wider toggle tile's power cue gives way when its value (full,
    /// else short) doesn't fit at the floor size beside it, so the words get the room before an ellipsis does (#941
    /// F03); a wider chevron tile keeps its chevron. `width` is the tile's own width (0 before it's measured: the cue stays).
    static func showsCue(width: CGFloat, toggle: Bool, full: String, short: String?, type: DynamicTypeSize) -> Bool {
        guard width > 0 else { return true }
        if width < cueMinWidth * max(1, WidgetsGrid.textScale(type)) { return false }
        guard toggle else { return true }
        let font = VoltTypeSpec(.bold, valueSizes.last!, .title3).uiFont(type)
        let room = width - 2 * 14 - 28 - 8
        let words = [full] + (short.map { [$0] } ?? [])
        return words.contains { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) <= room }
    }
    /// QuickAccessGrid.measureTile: a tile shows its cue from 110 dp wide (times max(1, ui.textScale × fontScale)).
    static let cueMinWidth: CGFloat = 110
    struct Rung: Hashable { let words: String; let size: CGFloat }
    /// Every size of the full value, then every size of the short one.
    static func rungs(_ full: String, _ short: String?) -> [Rung] {
        valueSizes.map { Rung(words: full, size: $0) } + (short.map { s in valueSizes.map { Rung(words: s, size: $0) } } ?? [])
    }

    /// The narrow-label ladder's second rung for a speed in both units ("31.1 mph / 50 km/h"): the rider's first unit
    /// alone ("31.1 mph"), never a cut word or tiny text; nil where there's no shorter whole value (#929 r1 F04).
    static func shortValueText(_ row: ControlPanel.Row?, units: String) -> String? {
        guard units == "dual", let row, !row.pending, row.current != nil else { return nil }
        let first = valueText(row, units: "mi")
        return first == valueText(row, units: units) ? nil : first
    }

    /// The tiles that aren't control rows (QuickAccessGrid): Lock from the lock bar (Locked or Unlocked, a dash when
    /// unknown, never guessed; #813 r1 F11), Range estimate as Volt's own Range source, and Battery alerts as Volt's own
    /// saved alerts, which never wait for a connection (#813 r1 F10).
    private func ownLook() -> Look? {
        if entry.featureKey == "lock" {
            // Updating while a change waits, a tap Home's queue holds included (LockWaitLook); the tap itself is unchanged.
            return SettingTile.lockLook(connection.homeLockBar)
        }
        if entry.featureKey == "range_algorithm" {
            // The saved Range source whenever a scooter is chosen, connected or not (Clean Home's item; #813 r2 F07).
            let chosen = model.activeScooter != nil
            let words = TextCatalog.string(chosen && model.usesLearnedRange ? "dashboard_model_tile_range_learned" : "dashboard_model_tile_range_scooter")
            return Look(value: words, live: chosen, toggle: false, on: false, available: chosen)
        }
        if entry.id == QuickAccessActions.chargeAlertsId {
            let offered = alerts.offered
            let words = CleanHomeQuickLogic.alertsState(offered: offered, alerts.settings).1 ?? L.noReading
            return Look(value: words, live: offered, toggle: false, on: false, available: offered)
        }
        return nil
    }

    var body: some View {
        let l = look()
        let _ = SettingTile.note(entry.id, l.value)
        // A refused sentinel has no lead accent and is greyed, as the Controls row's name is (#979 F06).
        let highlight = lead && l.live && !l.refused
        let ink: Color = highlight ? .white : l.live && !l.refused ? VoltPalette.text : VoltPalette.muted
        Button(action: tap) {
            // QuickAccessGrid.measureTiles: a tile keeps to its row (the card's cell, so the grid's 10 pt gap stays around
            // it). 8 pt above and below where the row holds that; a shorter row (a one-row card at the default text size)
            // takes 3 (tileCompact), and the value steps down its ladder to the room left under the label.
            ViewThatFits(in: .vertical) {
                tileBody(l, highlight: highlight, ink: ink, vertical: SettingTile.verticalPadding)
                tileBody(l, highlight: highlight, ink: ink, vertical: SettingTile.compactVerticalPadding)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(highlight ? Color(red: 0.72, green: 0.09, blue: 0.12) : l.on ? VoltPalette.accent.opacity(0.10) : VoltPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(l.on && !highlight ? VoltPalette.accent.opacity(0.4) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        // A refused tile is drawn whole, its words muted (above): QuickAccessGrid's tiles never take the 65% that its
        // circles and squares take (#1018 review).
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SettingTile.spokenName(entry) + (l.unreadable ? TextCatalog.string("dashboard_model_tile_desc_unreadable") : ""))
        .accessibilityValue(SettingTile.spokenValue(l))
        .accessibilityAddTraits(.isButton)
    }

    /// QuickAccessGrid.measureTile's padding above and below: 8, or 3 in a row too short for that (tileCompact).
    static let verticalPadding: CGFloat = 8
    static let compactVerticalPadding: CGFloat = 3

    /// The name over the value, and the toggle's cue or the chevron, at `vertical` above and below. The name at a
    /// reading's name size (QuickAccessGrid's tile label: 12.5 sp, as a reading tile's), straight above the value with no
    /// gap between the two lines (the label and the value in one LinearLayout).
    private func tileBody(_ l: Look, highlight: Bool, ink: Color, vertical: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    Text(SettingTile.label(entry)).lineLimit(1).fixedSize()
                    WidgetGlyph(key: entry.icon, size: 15)
                }
                .font(VoltType.readingLabel.font)
                .foregroundStyle(highlight ? Color.white.opacity(0.86) : VoltPalette.muted)
                SettingTileValue(full: l.value, short: l.short).foregroundStyle(ink)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            let cue = SettingTile.showsCue(width: width, toggle: l.toggle, full: l.value, short: l.short, type: typeSize)
            if cue && l.toggle {
                Image(systemName: "power").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(l.on && l.available ? VoltPalette.accentText : VoltPalette.muted)
                    .frame(width: 28, height: 28).overlay(Circle().strokeBorder(VoltPalette.muted.opacity(0.6), lineWidth: 1))
            } else if cue {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, vertical)
    }
}

/// A setting tile's value line (QuickAccessGrid.measureTile): the full value shrinks to fit (19 down to the 12.67 pt
/// floor, Android's 12 sp), then the shorter whole value. Past that the last rung stays at its floor and ends in an
/// ellipsis, as Android's floor size with TruncateAt.END: never tiny text (#933 F05).
struct SettingTileValue: View {
    let full: String
    let short: String?

    var body: some View {
        // Across and down: the largest rung as wide as the line and as tall as the room under the name (measureTile's
        // room: the row less the padding and the label).
        ViewThatFits(in: [.horizontal, .vertical]) {
            ForEach(SettingTile.rungs(full, short), id: \.self) { rung in
                Text(rung.words).font(VoltTypeSpec(.bold, rung.size, .title3).font).lineLimit(1).fixedSize()
            }
            SettingTileValue.last(short ?? full)
        }
    }

    /// The last rung: the floor size, one line, cut at its end, never scaled under the floor.
    static func last(_ words: String) -> some View {
        Text(words).font(VoltTypeSpec(.bold, SettingTile.valueSizes.last!, .title3).font).lineLimit(1).truncationMode(.tail)
    }
}

// MARK: Shortcuts (QuickAccessGrid): raised squares with the shortcut's icon and name, two to eight.

struct ShortcutsWidget: View {
    let ids: [String]
    @ObservedObject var connection: ScooterConnection
    let actions: WidgetActions
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    /// QuickAccessGrid.onMeasure: a column per 72 pt of text (at most four, four in two rows rather than three and one).
    static func columns(count: Int, width: CGFloat, textScale: CGFloat) -> Int {
        var columns = min(min(4, count), max(1, Int((width + 6) / max(1, 72 * textScale + 6))))
        if count == 4 && columns == 3 { columns = 2 }
        return max(1, columns)
    }

    var body: some View {
        let entries = ids.compactMap { QuickAccessActions.find($0) }
        let scale = WidgetsGrid.textScale(typeSize)
        let shownRows = max(1, (entries.count + ShortcutsWidget.columns(count: entries.count, width: width, textScale: scale) - 1)
            / ShortcutsWidget.columns(count: entries.count, width: width, textScale: scale))
        let required = CGFloat(shownRows) * 48 + CGFloat(shownRows - 1) * 6
        GeometryReader { proxy in
            let columns = ShortcutsWidget.columns(count: entries.count, width: proxy.size.width, textScale: scale)
            let rows = max(1, (entries.count + columns - 1) / columns)
            // The rows share the card's height, never under 48 pt; a short row puts the name beside the icon, and a
            // narrow card (under 100 pt) shows the icons alone (iconsOnly; VoiceOver keeps the names).
            let rowHeight = max(48, (proxy.size.height - CGFloat(rows - 1) * 6) / CGFloat(rows))
            let iconsOnly = proxy.size.width < 100
            let stacked = rowHeight >= 56 * max(1, scale)
            VStack(spacing: 6) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(Array(entries.enumerated()).filter { $0.offset / columns == row }, id: \.offset) { _, entry in
                            cell(entry, iconsOnly: iconsOnly, stacked: stacked).frame(height: rowHeight)
                        }
                        if row == rows - 1 {
                            ForEach(0..<(rows * columns - entries.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                }
            }
        }
        // The rows fill the card (the card's viewport), or scroll in it at 48 pt each (Tile's viewport).
        .containerRelativeFrame(.vertical) { length, _ in max(length, required) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// A toggle shortcut's state (QuickAccessGrid.refresh): on while its control is live and switched on; nil for the rest.
    /// Live by Clean Home's rule (CleanHomeQuickLogic.valueLive: a status within its 7 s window), as the setting tiles and
    /// circles beside it (#941 F04).
    static func switchedOn(_ entry: QuickAccessActions.Entry, _ connection: ScooterConnection) -> Bool? {
        guard let row = CleanHomeQuickLogic.row(connection, entry.featureKey), row.kind == .toggle else { return nil }
        // Only a live, reported value is a state; otherwise there's none to show or say (never Off by default).
        guard CleanHomeQuickLogic.valueLive(row, connection.controls), let current = row.current else { return nil }
        return current == row.onValue
    }

    /// QuickAccessGrid's square for a control with no live value (not connected, never read, last known, a status past
    /// its window): drawn at 65%, and VoiceOver hears ", last seen" after its name (feature != null && !featureLive;
    /// #941 F04). The lock by its bar's own live look. A page or menu shortcut, Range estimate (Volt's own source) and the
    /// charge controls (Volt's schedule, its own blocked rule) keep full strength here.
    static func stale(_ entry: QuickAccessActions.Entry, _ connection: ScooterConnection) -> Bool {
        guard let key = entry.featureKey, key != "range_algorithm", HomeChargeQuick.kind(entry.id) == nil else { return false }
        if key == "lock" { return !connection.controls.lock.live }
        // Proximity unlock has no Controls row: the security reading, as Clean's circle (#949 F04).
        if key == "proximity_key" {
            return !CleanHomeQuickLogic.proximityLive(connection.security, fresh: CleanHomeQuickLogic.statusLive(connection.controls))
        }
        return !CleanHomeQuickLogic.controlLive(connection, key)
    }

    /// QuickAccessGrid's refused (#979 F06): a square showing a labelled sentinel the live decision won't change from
    /// (the charge limit's "Default (80%)") is at 65% and VoiceOver hears its value and the Controls row's words
    /// ("Default (80%), unknown value · can't change safely"); nil for any other.
    static func refusedWords(_ entry: QuickAccessActions.Entry, _ connection: ScooterConnection) -> String? {
        guard let key = entry.featureKey, let row = CleanHomeQuickLogic.row(connection, key),
              let note = CleanHomeQuickLogic.refusedNote(row, connection.session?.decision(key)),
              let words = CleanHomeQuickLogic.valueWords(row, connection.controlVariant(key)) else { return nil }
        return words + TextCatalog.string("dashboard_model_tile_desc_part", note)
    }

    private func cell(_ entry: QuickAccessActions.Entry, iconsOnly: Bool, stacked: Bool) -> some View {
        let on = ShortcutsWidget.switchedOn(entry, connection)
        let stale = ShortcutsWidget.stale(entry, connection)
        let refused = ShortcutsWidget.refusedWords(entry, connection)
        return Button { actions.quick(entry.id) } label: {
            Group {
                if iconsOnly {
                    WidgetGlyph(key: entry.icon, size: 20).foregroundStyle(VoltPalette.accentText)
                } else if stacked {
                    VStack(spacing: 4) {
                        WidgetGlyph(key: entry.icon, size: 20).foregroundStyle(VoltPalette.accentText)
                        name(entry)
                    }
                } else {
                    HStack(spacing: 6) {
                        WidgetGlyph(key: entry.icon, size: 18).foregroundStyle(VoltPalette.accentText)
                        name(entry)
                    }
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Switched on: an accent wash and edge (QuickAccessGrid.updateBackground's selected cell).
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on == true ? VoltPalette.accent.opacity(35 / 255) : VoltPalette.raised))
            .overlay { if on == true { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(VoltPalette.accent.opacity(100 / 255), lineWidth: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .opacity(stale || refused != nil ? 0.65 : 1)
        .accessibilityLabel(entry.label + (stale ? TextCatalog.string("dashboard_model_tile_desc_last_seen") : ""))
        .accessibilityValue(refused ?? on.map { $0 ? L.on : L.off } ?? "")
    }

    /// The name's ladder: the full name, the short one, the short one on two lines (between words).
    private func name(_ entry: QuickAccessActions.Entry) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(entry.label).lineLimit(1).fixedSize()
            Text(entry.shortLabel).lineLimit(1).fixedSize()
            WordWrapText(text: entry.shortLabel, lines: 2, alignment: .center)
            Color.clear.frame(width: 0, height: 0) // the icon alone (QuickAccessGrid's iconsOnly)
        }
        .font(VoltTypeSpec(.regular, 12, .footnote).font).foregroundStyle(VoltPalette.text)
    }
}

// MARK: Ride recorder words (the card itself: WidgetRecorderCard.swift).

/// DashboardScreen.recordIdleSpoken.
enum DashboardRecorderWords {
    /// The recorder's clock (refreshRecorder): m:ss, or h:mm:ss from an hour.
    static func clock(_ elapsedMs: Int64) -> String {
        let seconds = max(0, elapsedMs / 1000)
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func idle(saving: Bool = false, ready: Bool, connecting: Bool) -> String {
        TextCatalog.string(saving ? "dashboard_record_saving" : ready ? "dashboard_start_recording"
                           : connecting ? "dashboard_record_connecting" : "dashboard_record_connect")
    }
}

// MARK: Note, Single reading, Gauge, Readings, Trip overview

struct NoteWidget: View {
    let widget: DashboardConfig.Widget
    /// The note as it is now: the widget is a class changed in place, so the note is compared to know it changed.
    let note: String
    init(widget: DashboardConfig.Widget) {
        self.widget = widget
        note = widget.note
    }

    var body: some View {
        text
            // The note's place, for its tap target while editing (WidgetsGrid: the card itself takes no touches then).
            .anchorPreference(key: WidgetNoteTarget.self, value: .bounds) { WidgetNoteTarget.Value(note: $0) }
            // While editing (the card is disabled then) the target over the note says it, "<note>. Edit note": the note's
            // own words aren't read a second time (#927 r1 F03).
            .accessibilityHidden(!isEnabled)
    }

    @Environment(\.isEnabled) private var isEnabled

    @ViewBuilder private var text: some View {
        if note.isEmpty {
            HStack(spacing: 8) {
                WidgetGlyph(key: "note", size: 18)
                Text(TextCatalog.string("dashboard_empty_note"))
            }
            .font(VoltType.body.font).foregroundStyle(VoltPalette.muted).frame(minHeight: 48)
        } else {
            Text(DashboardConfig.displayNote(widget)).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                .frame(minHeight: 48, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The note's name while editing (its subtitle's content description in edit mode): "<note>. Edit note", the shipped
    /// example's note as shown, or "Empty note. Edit note".
    static func editSpoken(_ widget: DashboardConfig.Widget) -> String {
        widget.note.isEmpty ? TextCatalog.string("dashboard_empty_note_edit")
            : TextCatalog.string("dashboard_edit_note", DashboardConfig.displayNote(widget))
    }
}

/// Where a note card's note is drawn (Android's subtitle, tagged EDIT_ACTION): while editing, a tap there opens the note's
/// editor, the one control of a card's content that stays on (Tile.disableInputs). With it, where the editor's controls
/// are drawn (their squares and the corner's L, not their larger touch areas): over the note only those keep their taps
/// (#927 r1 F01), and the card's scrolling body, the only part of a long note that shows (#932 F02).
struct WidgetNoteTarget: PreferenceKey {
    struct Value {
        var note: Anchor<CGRect>? = nil
        /// The editor bar's drawn squares and the resize corner's L (WidgetCornerHandle.drawn).
        var drawn: [Anchor<CGRect>] = []
        /// The card's scrolling body (Tile's viewport), where the note shows.
        var viewport: Anchor<CGRect>? = nil
    }
    static let defaultValue = Value()
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        if value.note == nil { value.note = next.note }
        if value.viewport == nil { value.viewport = next.viewport }
        value.drawn += next.drawn
    }

    /// The note's tap area in the card (`card`: its bounds): the note at least 48 pt wide (#927 r1 F02), within the card,
    /// and within the card's scrolling body (`viewport`) where there is one: a long note's lines scrolled out of sight,
    /// and the card's padding around the body, are never the note's (#932 F02).
    static func place(_ note: CGRect, card: CGRect, viewport: CGRect? = nil) -> CGRect {
        let bound: CGRect = viewport.map { $0.intersection(card) }.flatMap { $0.isNull || $0.isEmpty ? nil : $0 } ?? card
        var r = note
        if r.width < 48 { r.size.width = 48 }
        if r.maxX > bound.maxX { r.origin.x = max(bound.minX, bound.maxX - r.width) }
        return r.intersection(bound)
    }

    /// The target's shape in its own coordinates (`place`'s origin at zero): the whole place but a square hole where each
    /// control is drawn over it, so a tap on a drawn control goes to that control and any other tap on the note opens the
    /// note.
    /// Each hole is cut to the place first, a hair inside its edge, and wound the other way round from the place's
    /// outline, so the even-odd and the non-zero rule both leave it out.
    static func shape(place: CGRect, drawn: [CGRect]) -> Path {
        let local = CGRect(origin: .zero, size: place.size)
        let room = local.insetBy(dx: holeMargin, dy: holeMargin)
        // The place clockwise on screen (y down): top left, top right, bottom right, bottom left.
        var path = Path()
        path.addLines([CGPoint(x: local.minX, y: local.minY), CGPoint(x: local.maxX, y: local.minY),
                       CGPoint(x: local.maxX, y: local.maxY), CGPoint(x: local.minX, y: local.maxY)])
        path.closeSubpath()
        guard !room.isNull, !room.isEmpty else { return path }
        for d in drawn {
            let hole = d.offsetBy(dx: -place.minX, dy: -place.minY).intersection(room)
            guard !hole.isNull, !hole.isEmpty else { continue }
            // Anticlockwise: top left, bottom left, bottom right, top right.
            path.addLines([CGPoint(x: hole.minX, y: hole.minY), CGPoint(x: hole.minX, y: hole.maxY),
                           CGPoint(x: hole.maxX, y: hole.maxY), CGPoint(x: hole.maxX, y: hole.minY)])
            path.closeSubpath()
        }
        return path
    }

    /// How far inside the place's edge a hole stops (pt): far below a finger's size.
    static let holeMargin: CGFloat = 0.25
}

struct MetricWidget: View {
    let value: WidgetReadings.Value
    let label: String
    var rungs: [String] = []
    /// WidgetReadings.spoken: the card's sentence.
    let spoken: String
    /// The caption's tooltip: the reading's full name (readingCaption: DashboardCaption.setLabels).
    var tooltip: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            WidgetValueText(value: value, size: 34, minimum: 14, lines: 2)
            WidgetLabel(rungs: rungs.isEmpty ? [label] : rungs, glyph: nil, lines: 2)
                // The compact rung as the short form, as the reading tiles pass it (#921 r1 F04).
                .widgetTooltip(optional: tooltip, short: rungs.last)
        }
        .frame(maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// Gauge: a 270° arc from the widget's minimum to its maximum, the value in its middle.
struct GaugeWidget: View {
    /// The arc's share: the reading in its metric unit against the saved bounds, which are metric too (a speed gauge
    /// saved as 0 to 50 km/h fills to the same place whatever units are shown).
    static func fraction(_ metric: Double?, minimum: Double, maximum: Double) -> Double {
        guard let metric, metric.isFinite else { return 0 }
        return max(0, min(1, (metric - minimum) / max(maximum - minimum, 0.000_001)))
    }

    let widget: DashboardConfig.Widget
    let value: WidgetReadings.Value
    let label: String
    var rungs: [String] = []
    /// WidgetReadings.spoken: the card's sentence.
    let spoken: String
    /// The caption's tooltip: the reading's full name (readingCaption).
    var tooltip: String? = nil

    var body: some View {
        let fraction = GaugeWidget.fraction(value.has ? value.metric : nil, minimum: widget.minimum, maximum: widget.maximum)
        VStack(spacing: 2) {
            ZStack {
                Circle().trim(from: 0, to: 0.75).stroke(VoltPalette.track, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: 0.75 * fraction).stroke(value.live ? WidgetCard.ink(widget) : VoltPalette.stale, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(135))
                WidgetValueText(value: value, size: 26, minimum: 12)
            }
            .frame(maxWidth: 140, maxHeight: 140)
            .padding(6)
            WidgetLabel(rungs: rungs.isEmpty ? [label] : rungs, glyph: nil, alignment: .center, lines: 2)
                // The compact rung as the short form, as the reading tiles pass it (#921 r1 F04).
                .widgetTooltip(optional: tooltip, short: rungs.last)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// Readings (InfoTiles, DashboardScreen's "readings" card): InfoCells of the chosen readings, two to a row from 280 pt
/// times the text size, else one; a lone last tile takes the row. Each is its icon and name's ladder over the value
/// (FittedValue 12–26). Rows taller than the card drop the values' 48 pt minimum (fitHeight); past that it scrolls.
struct InfoTilesWidget: View {
    let readings: WidgetReadings
    let keys: [String]
    /// The card's viewport height (0 before it is measured: no fitting).
    var budget: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    var body: some View {
        let columns = WidgetInfoTilesLayout.columns(width: width, textScale: WidgetsGrid.textScale(typeSize))
        FitHeightLayout(budget: budget) {
            ViewThatFits(in: .vertical) {
                tiles(columns, tight: false)
                tiles(columns, tight: true)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// InfoTiles.addReading's caption: ScooterReadingLabels' short name, then its compact one (the full name is what
    /// VoiceOver and the tooltip say, as Android's DashboardCaption keeps it for the description).
    static func rungs(_ readings: WidgetReadings, _ key: String) -> [String] {
        let normal = ScooterReadingLabels.label(key, fallback: readings.label(key))
        let compact = ScooterReadingLabels.compact(key, fallback: normal)
        return compact == normal ? [normal] : [normal, compact]
    }

    private func tiles(_ columns: Int, tight: Bool) -> some View {
        let rows: [[String]] = stride(from: 0, to: keys.count, by: columns).map { Array(keys[$0..<min($0 + columns, keys.count)]) }
        return VStack(spacing: 8) {
            ForEach(rows, id: \.self) { row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(row, id: \.self) { key in cell(key, tight: tight) }
                }
            }
        }
    }

    private func cell(_ key: String, tight: Bool) -> some View {
        let value = readings.value(key)
        return WidgetInfoCell(icon: WidgetReadings.glyph(key), rungs: InfoTilesWidget.rungs(readings, key), values: [value.text],
                              ink: value.live || !value.has ? VoltPalette.text : VoltPalette.stale, tag: nil,
                              spoken: readings.label(key) + ", " + value.spoken, tight: tight)
    }
}

/// Trip overview (IconReadingStrip.STATS): speed, trip distance, trip time, top speed and odometer. Cells of 92 pt times
/// the text size, at most three to a row, each its value (12–20 pt on up to two lines) over its name. Where the rows
/// are taller than the card, the cells close up (fitHeight's 1 pt insets); past that it scrolls.
struct TripWidget: View {
    let readings: WidgetReadings
    /// The card's viewport height (0 before it is measured: no fitting).
    var budget: CGFloat = 0
    static let keys = ["speed_kmh", "trip_km", "trip_minutes", "maximum_speed_kmh", "odometer_km"]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    /// IconReadingStrip.onMeasure (STATS): as many 92 pt × text-size cells as fit, at most three and no more than the
    /// readings; four readings never stand three over one.
    static func columns(width: CGFloat, textScale: CGFloat, count: Int) -> Int {
        let fit = max(1, Int(width / max(1, 92 * textScale)))
        let next = min(min(3, count), fit)
        return count == 4 && next == 3 ? 2 : next
    }

    var body: some View {
        let columns = TripWidget.columns(width: width, textScale: WidgetsGrid.textScale(typeSize), count: TripWidget.keys.count)
        FitHeightLayout(budget: budget) {
            ViewThatFits(in: .vertical) {
                strip(columns, tight: false)
                strip(columns, tight: true)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// Rows of `columns` equal cells, top-aligned; a short last row keeps the cells' width.
    private func strip(_ columns: Int, tight: Bool) -> some View {
        let rows: [[String]] = stride(from: 0, to: TripWidget.keys.count, by: columns).map {
            Array(TripWidget.keys[$0..<min($0 + columns, TripWidget.keys.count)])
        }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows, id: \.self) { row in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(row, id: \.self) { key in cell(key, tight: tight) }
                    ForEach(row.count..<columns, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
            }
        }
    }

    private func cell(_ key: String, tight: Bool) -> some View {
        let value = readings.value(key)
        return VStack(alignment: .leading, spacing: 0) {
            WidgetValueText(value: value, size: 20, minimum: 12, lines: 2)
            WidgetLabel(rungs: readings.rungs(key), glyph: WidgetReadings.glyph(key), lines: 2)
        }
        .padding(.top, tight ? 1 : 4).padding(.bottom, tight ? 1 : 4).padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(readings.label(key) + ", " + value.spoken)
        // IconReadingStrip's caption keeps the full name as its tooltip (#839 r1).
        .widgetTooltip(readings.tooltip(key), short: readings.rungs(key).last)
    }
}

/// Proposes the card's viewport height to its content, so a ViewThatFits(in: .vertical) inside can pick the arrangement
/// that fits the card (DashboardScreen's fitHeight budget), while reporting the content's own height so a taller one
/// still scrolls. No budget yet (0): no height is proposed.
struct FitHeightLayout: Layout {
    let budget: CGFloat
    private func proposal(_ width: CGFloat?) -> ProposedViewSize { ProposedViewSize(width: width, height: budget > 0 ? budget : nil) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(self.proposal(proposal.width))
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: self.proposal(bounds.width))
    }
}

// MARK: Your scooter: the photo beside its readings.

struct ScooterWidget: View {
    let readings: WidgetReadings
    let keys: [String]
    let descriptor: DeviceDescriptor?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    /// DashboardScreen.arrangeScooter: the photo only where 36 pt of it, the 10 pt gap and a 106 pt column of readings
    /// (times the text size) fit, at most 45% of the card and never eating the readings' column; the readings in two
    /// columns where more than two have 180 pt (times the text size) beside the photo.
    struct Arrangement: Equatable {
        let photoWidth: CGFloat?
        let columns: Int
    }

    static func arrangement(width: CGFloat, textScale: CGFloat, count: Int) -> Arrangement {
        let scale = max(1, textScale)
        let showPhoto = width >= (36 + 10 + 106) * scale
        let photo = max(36, min((width * 0.45).rounded(), width - 10 - 106 * scale))
        let available = showPhoto ? width - photo - 10 : width
        return Arrangement(photoWidth: showPhoto ? photo : nil, columns: count > 2 && available >= 180 * scale ? 2 : 1)
    }

    /// The picture as said (DashboardScreen's scooter card): the model's photo as ScooterPhotos names it ("NAVEE UT5 MAX
    /// scooter"), or without one the scooter glyph.
    static func pictureSpoken(photo: Bool, _ descriptor: DeviceDescriptor?) -> String {
        photo ? ParkedPhoto.label(for: descriptor) : TextCatalog.string("dashboard_scooter")
    }

    var body: some View {
        let shape = ScooterWidget.arrangement(width: width, textScale: WidgetsGrid.textScale(typeSize), count: keys.count)
        HStack(alignment: .center, spacing: 10) {
            if let photoWidth = shape.photoWidth {
                Group {
                    if let image = ParkedPhoto.image(for: descriptor) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        WidgetGlyph(key: "scooter", size: 40).foregroundStyle(VoltPalette.muted)
                    }
                }
                .frame(width: photoWidth, height: 100)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ScooterWidget.pictureSpoken(photo: ParkedPhoto.image(for: descriptor) != nil, descriptor))
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(rows(shape.columns), id: \.self) { row in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(row, id: \.self) { key in item(key) }
                        if row.count < shape.columns { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func rows(_ columns: Int) -> [[String]] {
        stride(from: 0, to: keys.count, by: columns).map { Array(keys[$0..<min($0 + columns, keys.count)]) }
    }

    /// A reading: its name over its value (14–32 pt, or 28 with more than two readings, on two lines; drive mode one).
    private func item(_ key: String) -> some View {
        let value = readings.value(key)
        return VStack(alignment: .leading, spacing: 1) {
            WidgetLabel(rungs: readings.rungs(key), glyph: WidgetReadings.glyph(key), lines: 2)
            WidgetValueText(value: value, size: keys.count <= 2 ? 32 : 28, minimum: 14, accent: key == "driving_mode",
                            lines: key == "driving_mode" ? 1 : 2)
        }
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(readings.spoken(key))
        .widgetTooltip(readings.tooltip(key), short: readings.rungs(key).last)
    }
}

// MARK: Battery overview (BatteryCell and its strips).

struct BatteryWidget: View {
    let readings: WidgetReadings
    let keys: [String]
    let state: DashboardState
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let r = state.r
        let detail: [String] = keys.contains("remaining_range_km") ? (r.range.text.map(BatteryCellLook.rangeRungs) ?? []) : []
        // Android's rule: the cell says Charging only for a live charging_state of 1.
        let charging: Bool = r.charging == true
        // The reported level unrounded, so the cell's half-up rounding matches Android's (41.5 shows 42; #838 r1 F08).
        let percent: Double? = r.batteryPercent == nil ? nil : (readings.number("battery_percent") ?? r.batteryPercent.map(Double.init))
        let minimum: CGFloat = BatteryCellLook.minimumHeight(textScale: WidgetsGrid.textScale(typeSize),
                                                              hasLine: charging || !detail.isEmpty)
        VStack(spacing: 8) {
            // The cell fills the card above the readings (DashboardScreen's battery measure).
            BatteryCellView(percent: percent, detail: detail, charging: charging, live: r.batteryLive, detailLive: r.range.live)
                .frame(minHeight: minimum, maxHeight: .infinity)
            let cells: [BatteryReadingStrip.Cell] = state.charging.map { BatteryWidget.chargingCells($0, readings: readings) }
                ?? BatteryWidget.readingCells(keys, readings)
            if !cells.isEmpty { BatteryReadingStrip(cells: cells) }
        }
    }

    /// The readings strip: every chosen reading but the range (the cell says it), icon over value.
    static func readingCells(_ keys: [String], _ readings: WidgetReadings) -> [BatteryReadingStrip.Cell] {
        keys.filter { $0 != "remaining_range_km" }.map { key in
            let value = readings.value(key), label = readings.label(key)
            return BatteryReadingStrip.Cell(id: key, icon: WidgetReadings.glyph(key), value: value.text, live: value.live,
                                            spoken: value.has ? label + ", " + value.spoken
                                                : TextCatalog.string("dashboard_not_reported_named", readings.tooltip(key)),
                                            tint: key == "power_w" ? BatteryWidget.powerTint(live: value.live, watts: value.metric,
                                                                                               signed: readings.connection.readings.currentSigned) : nil)
        }
    }

    /// The card's live Power by direction (DashboardScreen: green while it charges the battery, red while it draws),
    /// only when the scooter's current carries its direction (`signed`): an unsigned one (a GT3 Max's sign state 254)
    /// says nothing about it (#850 r1).
    enum Tint { case ok, danger }
    static func powerTint(live: Bool, watts: Double?, signed: Bool) -> Tint? {
        guard live, signed, let watts else { return nil }
        return watts < 0 ? .ok : watts > 0 ? .danger : nil
    }

    /// refreshCharging's strip while the scooter charges: charging power (green when known), the time (to the limit or
    /// to full) with its low-current chip, and the battery temperature; each spoken as Android describes it.
    static func chargingCells(_ c: ChargingDisplay, readings: WidgetReadings) -> [BatteryReadingStrip.Cell] {
        let powerName = TextCatalog.string("dashboard_charging_power")
        let watts = c.watts ?? L.noReading
        var cells = [BatteryReadingStrip.Cell(id: "power", icon: "bolt", value: watts, live: c.watts != nil,
                                              spoken: TextCatalog.string("dashboard_charging_description_detail", powerName, watts,
                                                                         TextCatalog.string("dashboard_battery_side_power")),
                                              tint: c.watts != nil ? .ok : nil)]
        if let time = BatteryWidget.chargeTime(c) {
            // No chip slot here (IconReadingStrip): a state such as Low current replaces the dash, on up to two lines
            // (#838 r1 F04); spoken with its name and the estimate's status.
            let name = time.labels.first ?? TextCatalog.string("dashboard_time_to_full")
            let shown = time.tag ?? time.value
            let spoken = time.status.map { TextCatalog.string("dashboard_charging_description_detail", name, shown, $0) }
                ?? TextCatalog.string("dashboard_charging_description", name, shown)
            cells.append(BatteryReadingStrip.Cell(id: "time", icon: "clock", value: shown, live: !time.muted, spoken: spoken))
        }
        let temperature = readings.value("temperature_c")
        // Spoken with its last-known qualifier when it's old, as it's drawn muted (#838 r1 F11).
        cells.append(BatteryReadingStrip.Cell(id: "temperature", icon: "temperature", value: temperature.text, live: temperature.live,
                                              spoken: TextCatalog.string("dashboard_charging_description",
                                                                         TextCatalog.string("dashboard_battery_temperature"), temperature.spoken)))
        return cells
    }

    /// The card's clock: the time to the scooter's own limit, else to full; never a charge alert's countdown, which
    /// the readings put first on a model without a limit (#838 r1, first).
    static func chargeTime(_ c: ChargingDisplay) -> ChargeTimeReading? {
        c.limit != nil ? c.readings.first : c.readings.last
    }
}

