// One Widgets Home card (DashboardScreen.Tile and its build()): Volt's surface with 20 pt corners (reading tiles,
// setting tiles and the lock bar are frameless), 14 pt sides and 12 pt top and bottom (the battery card 8), the title
// 13 pt medium muted on up to two lines (none on the lock, battery, scooter, recorder, Usable ride energy and the Home
// cards), then the type's content. Readings come from the connection as Home's other cards read them: live, else last
// known drawn muted and spoken "last known", else a dash. A card's content that doesn't fit its rows scrolls inside it.

import SwiftUI
import VoltKit

struct WidgetCard: View {
    let widget: DashboardConfig.Widget
    let state: DashboardState
    @ObservedObject var connection: ScooterConnection
    let actions: WidgetActions
    let size: CGSize

    /// DashboardScreen.color: the widget's colour (accent, blue, orange, danger), as its gauge arc, heading icon and
    /// chart line draw it (#813 r1 F07).
    static func ink(_ widget: DashboardConfig.Widget) -> Color {
        let i = Int(widget.color)
        return WidgetOptionsSheet.swatches[i >= 0 && i < WidgetOptionsSheet.swatches.count ? i : 0].color
    }

    static func untitled(_ type: String) -> Bool {
        ["lock", "battery", "scooter", "ride", "capacity", "lockbar", "overview", "tiles", "shortcuts"].contains(type)
    }

    static func frameless(_ type: String) -> Bool { ["tiles", "shortcuts", "lockbar"].contains(type) }

    /// Reported health's tooltip on its title and value (DashboardScreen: dashboard_controller_reported). Android sets it
    /// on the chart too, but its ChartView never shows it on touch, so the iPhone's chart has none (#921 r1 F02).
    static func healthTooltip(_ type: String) -> String? {
        type == "health" ? TextCatalog.string("dashboard_controller_reported") : nil
    }

    var body: some View {
        if WidgetCard.frameless(widget.type) {
            content
        } else {
            let tight = widget.type == "battery"
            VStack(alignment: .leading, spacing: 0) {
                if !WidgetCard.untitled(widget.type) { heading.padding(.bottom, 6) }
                // Tile's viewport fills the card; the lock, a reading, a gauge and the recorder sit centred in it.
                ScrollView(.vertical) {
                    content.frame(maxWidth: .infinity, minHeight: centred || fills ? viewport : 0, alignment: .leading)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
                // Where a note shows: its tap target while editing stays inside (WidgetNoteTarget, #932 F02). Added to
                // the note's own anchor from inside, never in its place.
                .transformAnchorPreference(key: WidgetNoteTarget.self, value: .bounds) { (value: inout WidgetNoteTarget.Value, bounds: Anchor<CGRect>) in
                    value.viewport = bounds
                }
                    .scrollBounceBehavior(.basedOnSize)
                    // Android keeps a card's scrollbar shown; the iPhone flashes it so more below is seen.
                    .scrollIndicatorsFlash(onAppear: true)
                // The stale-age footer (Tile's footer) at the card's foot, under its scrolling body.
                footer
            }
            .padding(.horizontal, tight ? 8 : 14)
            .padding(.vertical, WidgetCard.verticalPadding(widget.type, height: size.height, textScale: WidgetsGrid.textScale(typeSize)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(background))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(stroke, lineWidth: 1))
            .modifier(WidgetCardTap(action: widget.type == "ride" ? RecorderWidget.cardTap(actions: actions, live: state.live, busy: state.busy) : nil))
        }
    }

    /// The footer ages on its own while Home sits idle: a tick each minute of the oldest reading's own age, so "5 min"
    /// becomes "6 min" the moment it is six (#858 r1), never a clock minute up to 59 s later (#849 r1: no 1 s redraw),
    /// and one at each midnight, so the spoken "last seen" gains its date when the day changes (#884 r1).
    private var footer: some View {
        let start: Date = WidgetCard.footerStart(widget, connection) ?? Date()
        return TimelineView(WidgetFooterSchedule(start: start)) { tick in
            if let age = WidgetCard.age(widget, connection, state, now: WidgetCard.footerNow(tick.date)) {
                WidgetAgeFooterLine(shown: age.shown, spoken: age.spoken)
            }
        }
    }

    /// When the footer's age started: the oldest last-known reading the card shows (nil: no footer to age).
    static func footerStart(_ widget: DashboardConfig.Widget, _ connection: ScooterConnection) -> Date? {
        WidgetAgeFooter.oldestStale(WidgetAgeFooter.keys(widget), footerReading(connection))
            .map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }

    /// The readings the footer dates: Data's, with a range on Volt's learned estimate dated by the battery reading it
    /// follows (#849 r1).
    static func footerReading(_ connection: ScooterConnection) -> (String) -> HistoryReading? {
        let readings = DataReadings(connection)
        let learned = connection.rangeLearned
        return { key in learned && key == "remaining_range_km" ? readings["battery_percent"] : readings[key] }
    }

    /// The time the footer is aged to: a tick only says when to look again. Its date is when it was due, which can be
    /// behind the clock (a late or first tick), and would show "4 h" for a reading five hours old, so the clock's own time
    /// when later.
    static func footerNow(_ tick: Date, clock: Date = Date()) -> Date { max(tick, clock) }

    /// The footer for this card at `now` (WidgetAgeFooter), against the header's "last seen" only while the header shows
    /// it: not live and not connecting (Android's headerSeenMs is 0 while connecting; #849 r1). A range on Volt's learned
    /// estimate is dated by the battery reading it follows (#849 r1).
    static func age(_ widget: DashboardConfig.Widget, _ connection: ScooterConnection, _ state: DashboardState, now: Date = Date())
        -> (shown: String, spoken: String)? {
        WidgetAgeFooter.text(widget, reading: footerReading(connection), headerSeen: state.live || state.busy ? nil : state.lastSeen,
                                    charging: state.charging != nil, now: now)
    }

    @State private var viewport: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The card's padding above and below: 8 for the battery card, else 12, but 2 for a compact recorder (DashboardScreen's
    /// recorder measure: under 100 pt times the text size), so its 48 pt control fits a one-row 54 pt card (#910 r1 F05).
    static func verticalPadding(_ type: String, height: CGFloat, textScale: CGFloat) -> CGFloat {
        if type == "battery" { return 8 }
        return type == "ride" && height < 100 * max(1, textScale) ? 2 : 12
    }
    /// Tile's body gravity: centred vertically for the lock, a reading, a gauge and the recorder.
    private var centred: Bool { ["lock", "lockbar", "metric", "gauge", "ride"].contains(widget.type) }
    /// The battery card's cell fills the card above its readings (DashboardScreen's battery measure).
    private var fills: Bool { widget.type == "battery" }

    /// The recorder's card is tinted while a ride records (Tile.chrome).
    private var recording: Bool { widget.type == "ride" && actions.recording }
    private var background: AnyShapeStyle {
        recording ? AnyShapeStyle(LinearGradient(colors: [VoltPalette.accent.opacity(0.14), VoltPalette.surface], startPoint: .topLeading, endPoint: .bottomTrailing))
            : AnyShapeStyle(VoltPalette.surface)
    }
    private var stroke: Color { recording ? VoltPalette.accent.opacity(0.32) : .clear }

    private var heading: some View {
        HStack(spacing: 8) {
            if widget.type == "note" { VoltLineIcon(key: "note", size: 15, fallback: "note.text").foregroundStyle(VoltPalette.muted) }
            // Reported health: the title says "Reported health"; the controller caveat stays on long press, also where a
            // narrow card shows the type's icon for the title (#921 r1 F01).
            WidgetCardTitle(text: DashboardConfig.displayTitle(widget),
                            icon: ["note", "metric"].contains(widget.type) ? nil : WidgetsPaletteSheet.icon(widget.type),
                            tooltip: WidgetCard.healthTooltip(widget.type))
                .foregroundStyle(VoltPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .widgetTooltip(optional: WidgetCard.healthTooltip(widget.type))
            if widget.type == "metric" {
                // headingIcon: the widget's colour while the reading is live, dim otherwise.
                let live = WidgetReadings(connection: connection, state: state).value(widget.metric).live
                WidgetGlyph(key: WidgetReadings.glyph(widget.metric), size: 19).foregroundStyle(live ? WidgetCard.ink(widget) : VoltPalette.muted)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var content: some View {
        let readings = WidgetReadings(connection: connection, state: state)
        switch widget.type {
        case "lockbar":
            // makeCompactLock: connected, the widget's Disconnect option puts Disconnect beside the slider, 10 pt from it;
            // where its word doesn't fit it becomes a 48 pt icon button (CompactLockRow), its name kept for VoiceOver.
            HStack(spacing: 10) {
                LockBarView(bar: state.lockBar, connect: actions.connect, connectTitle: actions.connectTitle, toggle: actions.lock,
                            cancel: actions.cancel, connectingTo: state.busy ? state.title : nil, compact: true)
                if state.live, widget.showDisconnect, let disconnect = actions.disconnect {
                    Button(action: disconnect) {
                        ViewThatFits(in: .horizontal) {
                            Text(L.disconnect).font(VoltType.button.font).lineLimit(1).fixedSize().padding(.horizontal, 16)
                            Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 48)
                        }
                        .frame(minWidth: 48, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
                        .foregroundStyle(VoltPalette.text)
                    }
                    .buttonStyle(.voltRow)
                    .frame(maxWidth: 140)
                    .accessibilityLabel(TextCatalog.string("main_action_disconnect_description"))
                    .accessibilityIdentifier("widget-lockbar-disconnect")
                }
            }
            .frame(maxHeight: .infinity)
        case "lock":
            // MainActivity.makeDashboardLock: the state on one line over the 58 pt slider (LockHeading), or the offline row.
            // The queued tap shows on the card (DashboardState.lockBar: Home's lock queue), as on Clean's bar.
            let bar = state.lockBar
            VStack(alignment: .leading, spacing: 10) {
                if bar.live || bar.pending {
                    // Android's lockTitle: one line, autosized 12 to 15 sp.
                    Text(bar.word).font(VoltTypeSpec(.bold, 15, .headline).font).foregroundStyle(VoltPalette.text)
                        .lineLimit(1).minimumScaleFactor(0.8).accessibilityHidden(true)
                }
                LockBarView(bar: bar, connect: actions.connect, connectTitle: actions.connectTitle, toggle: actions.lock,
                            // Cancel shows while connecting whatever the Disconnect option (updateConnectionAction: !ready || show).
                            cancel: actions.cancel, connectingTo: state.busy ? state.title : nil, wordInside: false)
                // Connected, the widget's Disconnect option (on by default) puts Disconnect under the slider, in the busy
                // style (makeDashboardLock's connectionAction: shown while ready only when showDisconnect).
                if state.live, widget.showDisconnect, let disconnect = actions.disconnect {
                    Button(action: disconnect) {
                        Text(L.disconnect).font(VoltType.button.font).lineLimit(1).minimumScaleFactor(12 / 14)
                            .frame(maxWidth: .infinity, minHeight: VoltMetrics.minTap)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
                            .foregroundStyle(VoltPalette.text)
                    }
                    .buttonStyle(.voltRow)
                    .accessibilityLabel(TextCatalog.string("main_action_disconnect_description"))
                    .accessibilityIdentifier("widget-lock-disconnect")
                }
            }
        case "overview":
            // overviewKeys: the stock pair follows Settings › Home style's two; a list picked in the card's Readings stays.
            OverviewWidget(readings: readings, keys: WidgetReadings.limited(HomeReadings.followsHome(widget.keys) ? actions.homeReadings : widget.keys, 0),
                           descriptor: actions.descriptor)
        case "tiles": ReadingTilesWidget(readings: readings, keys: WidgetReadings.limited(widget.keys, 1))
        case "shortcuts":
            SettingTilesWidget(ids: DashboardConfig.normalizeShortcuts(widget.quickActions, 1, 4), connection: connection, actions: actions)
        case "quick":
            ShortcutsWidget(ids: DashboardConfig.normalizeShortcuts(widget.quickActions, 2, 8), connection: connection, actions: actions)
        case "ride": RecorderWidget(actions: actions, live: state.live, busy: state.busy, size: size)
        case "note": NoteWidget(widget: widget)
        case "metric": MetricWidget(value: readings.value(widget.metric), label: readings.label(widget.metric), rungs: readings.rungs(widget.metric),
                                    spoken: readings.spoken(widget.metric), tooltip: readings.tooltip(widget.metric))
        case "gauge": GaugeWidget(widget: widget, value: readings.value(widget.metric), label: readings.label(widget.metric), rungs: readings.rungs(widget.metric),
                                  spoken: readings.spoken(widget.metric), tooltip: readings.tooltip(widget.metric))
        case "readings": InfoTilesWidget(readings: readings, keys: widget.keys, budget: viewport)
        case "trip": TripWidget(readings: readings, budget: viewport)
        case "scooter": ScooterWidget(readings: readings, keys: widget.keys, descriptor: actions.descriptor)
        case "battery": BatteryWidget(readings: readings, keys: widget.keys, state: state)
        case "capacity": CapacityWidget(widget: widget, saved: actions.widgetsChanged)
        case "charging": ChargingWidget(state: state, readings: readings)
        default:
            // Live trend, History chart and Reported health (WidgetCharts).
            WidgetChartWidget(widget: widget, connection: connection, readings: readings)
        }
    }
}

/// Android's line glyph where Volt draws it, else the SF Symbol in its place.
struct WidgetGlyph: View {
    let key: String
    let size: CGFloat
    var body: some View {
        VoltLineIcon(key: key, size: size, fallback: WidgetGlyph.symbol(key)).frame(width: size, height: size).accessibilityHidden(true)
    }
    static func symbol(_ key: String) -> String {
        switch key {
        case "temperature": return "thermometer.medium"
        case "heart": return "heart"
        case "note": return "note.text"
        case "lab": return "flask"
        case "text": return "textformat"
        case "trend": return "chart.xyaxis.line"
        case "list": return "list.bullet"
        case "grid": return "square.grid.2x2"
        case "tune": return "slider.horizontal.3"
        case "lights": return "lightbulb"
        case "star": return "star"
        case "sound": return "speaker.wave.2"
        case "recovery": return "arrow.triangle.2.circlepath"
        case "hill": return "mountain.2"
        case "ruler": return "ruler"
        case "settings": return "gearshape"
        case "pencil": return "pencil"
        case "info": return "info.circle"
        case "power": return "power"
        default: return "circle"
        }
    }
}

/// Readings for the cards, as Home's battery card reads them (VoltDashboard.reading): live, last known, or a dash.
struct WidgetReadings {
    let connection: ScooterConnection
    let state: DashboardState

    /// A reading's shown value ("15.9 W"), split for drawing, and whether it's live; the dash when none has arrived.
    struct Value {
        let shown: ShownValue
        let text: String
        let live: Bool
        let has: Bool
        /// The reading in its stored metric unit (Metric.numericValue), for the gauge's arc against its metric bounds.
        var metric: Double? = nil
        var spoken: String { has && !live ? text + ", " + L.lastKnown : text }
    }

    func value(_ key: String) -> Value {
        if key == HomeReadings.odometer { return Value(state.r.odometer) }
        if key == "driving_mode" { return text(state.r.driveMode, live: state.r.driveModeLive) }
        if key == "remaining_range_km" { return Value(state.r.range) }
        if key == "battery_percent" {
            guard let p = state.r.batteryPercent else { return text(nil, live: false) }
            return Value(shown: ShownValue(number: String(p), unit: "%"), text: String(p) + " %", live: state.r.batteryLive, has: true,
                         metric: Double(p))
        }
        let readings = connection.readings
        guard let metric = readings.groups.lazy.flatMap(\.metrics).first(where: { $0.key == key }) else { return text(nil, live: false) }
        let words = VoltDashboard.readingValue(metric, signed: readings.currentSigned)
        return Value(shown: ShownValue.gauge(words), text: words, live: readings.liveKeys.contains(key), has: words != L.noReading,
                     metric: metric.numericValue)
    }

    /// When a last-known reading was read, or nil while it's live, absent or undated. The time it is said to have been read, as the age footer dates it (footerReading: a learned range by the battery
    /// reading it follows), and the odometer at the time of the number it shows (a held one: OdometerCarry.shownWallMs).
    /// None for a kept reading with no time of its own (an older cache entry, dated only by its snapshot): "last known".
    func seenMs(_ key: String) -> Int64? {
        let source = connection.rangeLearned && key == "remaining_range_km" ? "battery_percent" : key
        guard Self.ownTime(source, connection),
              let r = WidgetCard.footerReading(connection)(key), let wall = Self.seenMs(r) else { return nil }
        if key == HomeReadings.odometer, let raw = r.number, let held = connection.odometerShownWall {
            let shown = held(raw, r.live, wall)
            return DisplayTime.shows(shown) ? shown : nil
        }
        return wall
    }

    /// Whether a reading carries its own read time: this session's, or one kept with its own time (Telemetry.lastKnown's
    /// times); an older cache entry has only its snapshot's (StatsDisplayReadings.wallMs).
    static func ownTime(_ key: String, _ connection: ScooterConnection) -> Bool {
        let metric = connection.readings.groups.lazy.flatMap(\.metrics).first { $0.key == key }
        return Self.ownTime(updatedMs: metric?.updatedMs ?? 0, keptOwn: connection.keptWallByKey[key] != nil)
    }
    static func ownTime(updatedMs: Int64, keptOwn: Bool) -> Bool { updatedMs > 0 || keptOwn }

    static func seenMs(_ r: HistoryReading?) -> Int64? {
        guard let r, r.value != nil, !r.live, DisplayTime.shows(r.capturedWallMs) else { return nil }
        return r.capturedWallMs
    }

    /// A Single reading or Gauge card as VoiceOver hears it (DashboardScreen's big.setContentDescription).
    func spoken(_ key: String) -> String {
        WidgetReadings.sentence(key, label: label(key), value: value(key), seen: seenMs(key).map(DataTime.recent))
    }

    /// "Speed, 12 mph", or "Speed, 12 mph, last seen 9:41 AM" for a last-known reading (dashboard_reading(_seen)); the drive
    /// mode as "Drive mode, Sport" (dashboard_drive_mode_reading(_seen)). A last-known reading with no time of its own
    /// keeps "last known" in the value.
    static func sentence(_ key: String, label: String, value: Value, seen: String?) -> String {
        let dated = value.has && !value.live ? seen : nil
        if key == "driving_mode" {
            if let dated { return TextCatalog.string("dashboard_drive_mode_reading_seen", value.text, dated) }
            return TextCatalog.string("dashboard_drive_mode_reading", value.spoken)
        }
        if let dated { return TextCatalog.string("dashboard_reading_seen", label, value.text, dated) }
        return TextCatalog.string("dashboard_reading", label, value.spoken)
    }

    private func text(_ s: String?, live: Bool) -> Value {
        Value(shown: ShownValue(number: s ?? L.noReading, unit: ""), text: s ?? L.noReading, live: live, has: s != nil)
    }

    func label(_ key: String) -> String {
        if key == HomeReadings.odometer { return L.odometer }
        if key == "driving_mode" { return TextCatalog.string("dashboard_drive_mode") }
        if key == "remaining_range_km" { return TextCatalog.string("dashboard_estimated_range") }
        // DashboardScreen.readingCaption over cardLabel, as Home's overview (#795 r1): no direction text on Home.
        if connection.readings.groups.lazy.flatMap(\.metrics).contains(where: { $0.key == key }) { return VoltDashboard.cardLabel(key) }
        return HomeStylePage.name(key)
    }

    /// The reading's tooltip: Android's label(key), cardLabel's full name from the reading's template, also for a reading
    /// not supplied yet (#839 r1), where `label` falls back to the short name.
    func tooltip(_ key: String) -> String {
        let full = VoltDashboard.cardLabel(key)
        return full == key ? label(key) : full
    }

    /// DashboardScreen.cardLabel, for a reading not read yet too (the options' Parameter row).
    static func cardLabel(_ key: String) -> String { VoltDashboard.cardLabel(key) }

    /// readingCaption's rungs: the full name, ScooterReadingLabels' normal and compact names, each once. Android's widgets
    /// add no "(direction unknown)" to any of them (#795 r1 F05), so neither do these.
    func rungs(_ key: String) -> [String] {
        let full = label(key)
        let normal = ScooterReadingLabels.label(key, fallback: full)
        var out: [String] = []
        for r in [full, normal, ScooterReadingLabels.compact(key, fallback: normal)] where !out.contains(r) { out.append(r) }
        return out
    }

    /// DashboardScreen.readingGlyph.
    static func glyph(_ key: String) -> String {
        switch key {
        case "remaining_range_km", "odometer_km", "trip_km": return "route"
        case "power_w": return "bolt"
        case "battery_health_percent": return "heart"
        case "temperature_c": return "temperature"
        case "battery_percent": return "battery"
        case "speed_kmh", "maximum_speed_kmh", "average_speed_kmh": return "speed"
        case "trip_minutes": return "clock"
        default: return "stats"
        }
    }

    /// DashboardScreen.limited: at most four distinct keys; fewer than `least`, the type's defaults.
    static func limited(_ keys: [String], _ least: Int) -> [String] {
        var result: [String] = []
        for key in keys where result.count < 4 && !result.contains(key) { result.append(key) }
        if result.count < least { return ["power_w", "temperature_c", "battery_health_percent"] }
        return result
    }
}

extension WidgetReadings.Value {
    init(_ v: ReadingValue) {
        let t = ValueText(v)
        shown = ShownValue(number: t.number, unit: t.unit, secondary: t.secondary?.text ?? "")
        text = t.joined
        live = t.live
        has = t.hasValue
        // Odometer and Range: the stored metric number (km), as Gauge.onDraw places it on the metric bounds (#745 F04).
        metric = t.hasValue ? v.raw : nil
    }
}

/// A value drawn large with its unit small, muted while last known (Android's FittedValue: it fits between the two
/// sizes on at most `lines` lines). One line: it scales down on that line. Two: at its full size it may take a second
/// line, broken only between words, before it scales down; at the smallest size it still breaks between words rather
/// than inside one (FittedValue's floor wraps).
struct WidgetValueText: View {
    let value: WidgetReadings.Value
    var size: CGFloat = 19
    var minimum: CGFloat = 12
    var accent = false
    /// FittedValue's target lines (the single reading and the scooter card's readings 2, drive mode 1, the trip strip 2).
    var lines = 1

    var body: some View {
        let color: Color = accent && value.live ? VoltPalette.accentText : value.live || !value.has ? VoltPalette.text : VoltPalette.stale
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if lines > 1 { fitted } else { oneLine(size) }
            }
            .foregroundStyle(color)
            // Both units: the metric reading on its own line under it (ReadingUnits.gaugeParts), as the Home tiles draw it.
            if !value.shown.secondary.isEmpty {
                Text(value.shown.secondary).font(VoltTypeSpec(.semibold, max(10, size * 0.55), .footnote).font).foregroundStyle(VoltPalette.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(minimum / size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.spoken)
    }

    private func numberFont(_ points: CGFloat) -> Font { VoltTypeSpec(.bold, points, .title2).font }
    private func unitFont(_ points: CGFloat) -> Font { VoltTypeSpec(.semibold, max(10, points * 0.55), .footnote).font }

    /// The number and its unit side by side on one line.
    private func oneLine(_ points: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value.shown.number).font(numberFont(points))
            if !value.shown.unit.isEmpty { Text(value.shown.unit).font(unitFont(points)) }
        }
    }

    /// The number and unit as one text, so it can break between their words.
    private func words(_ points: CGFloat) -> Text {
        let unit = value.shown.unit.isEmpty ? Text("") : Text(" " + value.shown.unit).font(unitFont(points))
        return Text(value.shown.number).font(numberFont(points)) + unit
    }

    /// The widest word at this size: a line break never falls inside it.
    private func widestWord(_ points: CGFloat) -> some View {
        ZStack {
            WidestWord(text: value.shown.number).font(numberFont(points))
            if !value.shown.unit.isEmpty { WidestWord(text: value.shown.unit).font(unitFont(points)) }
        }
    }

    /// Up to `lines` lines at this size, broken only between words (passed over where a word doesn't fit).
    private func wrapped(_ points: CGFloat, lines: Int?) -> some View {
        WordWrapLayout(lines: lines) {
            widestWord(points)
            words(points).lineLimit(lines).minimumScaleFactor(1).fixedSize(horizontal: false, vertical: true)
            if lines != nil { words(points).lineLimit(nil).minimumScaleFactor(1).hidden() }
        }
    }

    /// FittedValue's ladder: one line at full size; its lines at full size; one line scaled down no further than the
    /// smallest size; the smallest size broken between words; last, one line scaled (a word wider than the card).
    private var fitted: some View {
        ViewThatFits(in: .horizontal) {
            oneLine(size).lineLimit(1).fixedSize()
            wrapped(size, lines: lines)
            WordWrapLayout {
                oneLine(minimum).lineLimit(1).fixedSize().hidden()
                oneLine(size).lineLimit(1).minimumScaleFactor(minimum / size)
            }
            wrapped(minimum, lines: nil)
            oneLine(size).lineLimit(1).minimumScaleFactor(minimum / size)
        }
    }
}

/// A reading's name on one line, by DashboardScreen.readingCaption's ladder: the full name, the normal one, the compact
/// one, then its icon alone (never a broken word or shrunk text). VoiceOver reads the full name from the card.
struct WidgetLabel: View {
    let rungs: [String]
    let glyph: String?
    var alignment: Alignment = .leading
    /// Words kept beside the icon on a rung before the icon alone (a chart's window: the icon names the reading).
    var glyphText: String? = nil
    /// DashboardCaption's lines: 2 (each name may take a second line, broken only between words, before the next
    /// shorter one), or 1 where Android calls fitOneLine (the overview's and the reading tiles' names).
    var lines = 1
    /// DashboardCaption.iconBeside: the reading tile already draws this icon beside or over the name, so a name that
    /// fits on no rung leaves its line empty rather than drawing the icon a second time.
    var iconBeside = false

    init(text: String, glyph: String?) { rungs = [text]; self.glyph = glyph }
    init(rungs: [String], glyph: String?, alignment: Alignment = .leading, glyphText: String? = nil, lines: Int = 1,
         iconBeside: Bool = false) {
        self.rungs = rungs; self.glyph = glyph; self.alignment = alignment; self.glyphText = glyphText; self.lines = lines
        self.iconBeside = iconBeside
    }

    var body: some View {
        let wrap: TextAlignment = alignment == .center ? .center : .leading
        ViewThatFits(in: .horizontal) {
            ForEach(Array(rungs.enumerated()), id: \.offset) { _, rung in
                Text(rung).lineLimit(1).fixedSize()
                if lines > 1 { WordWrapText(text: rung, lines: lines, alignment: wrap) }
            }
            if let glyph, let glyphText, !iconBeside {
                HStack(spacing: 4) { WidgetGlyph(key: glyph, size: 15); Text(glyphText).lineLimit(1).fixedSize() }
            }
            last
        }
        .font(VoltTypeSpec(.regular, 12.5, .subheadline).font)
        .foregroundStyle(VoltPalette.muted)
        .frame(maxWidth: .infinity, alignment: alignment)
        .clipped()
        .accessibilityHidden(true)
    }

    /// The last rung: the icon alone; with the icon already beside it, an empty line (one line tall); with no icon, the
    /// shortest words.
    @ViewBuilder private var last: some View {
        if iconBeside {
            Text(verbatim: " ").lineLimit(1)
        } else if let glyph {
            WidgetGlyph(key: glyph, size: 15)
        } else {
            Text(rungs.last ?? "").lineLimit(1).fixedSize()
        }
    }
}

/// Words that wrap only between words (the narrow-label rule: no mid-word breaks, no shrunk text). Its ideal width is
/// its longest word's, so a ViewThatFits passes it over where even one word doesn't fit; there it is never chosen. With
/// `lines` and a third, unlimited copy of the text to measure, its ideal width is also the narrowest at which the text
/// takes no more than those lines, so a ViewThatFits passes it over rather than cut its last line short ("Current trip
/// to…").
struct WordWrapLayout: Layout {
    var lines: Int? = nil

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count >= 2 else { return .zero }
        let word = subviews[0].sizeThatFits(.unspecified).width
        let full = subviews[1].sizeThatFits(.unspecified).width
        var least = word
        if let lines, subviews.count == 3 { least = max(word, WordWrapLayout.narrowest(subviews[2], lines: lines, from: word, to: full)) }
        let width = max(least, min(proposal.width ?? least, full))
        let height = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        return CGSize(width: width, height: height)
    }

    /// The narrowest width (between the longest word's and the whole text's) at which `text` takes at most `lines`.
    static func narrowest(_ text: LayoutSubview, lines: Int, from: CGFloat, to: CGFloat) -> CGFloat {
        let line = text.sizeThatFits(.unspecified).height
        func fits(_ width: CGFloat) -> Bool {
            text.sizeThatFits(ProposedViewSize(width: width, height: nil)).height <= line * (CGFloat(lines) + 0.5)
        }
        if to <= from || fits(from) { return from }
        var low = from, high = to
        for _ in 0..<12 {
            let mid = (low + high) / 2
            if fits(mid) { high = mid } else { low = mid }
        }
        return high.rounded(.up)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 2 else { return }
        subviews[0].place(at: bounds.origin, proposal: .zero)
        subviews[1].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        if subviews.count == 3 { subviews[2].place(at: bounds.origin, proposal: .zero) }
    }
}

/// A card's title (Tile's title: 13 pt medium, up to two lines, DashboardScreen.java:4142-4146, maxLines 2 with an end
/// ellipsis), broken only between words. A title whose words fit but run past two lines keeps two lines ending in "…",
/// as Android's does (#900 r1). Only where a single word is wider than the card (a long word at the largest text sizes
/// on a half-width card, where Android would cut the word) does it fall to the card type's icon (DashboardScreen
/// .widgetIcon) at the text size, the title kept for VoiceOver and as the icon's long-press tooltip. A heading with an
/// icon of its own (a note's, a single reading's) keeps its title instead, on one line cut at the end: never empty, and
/// never a line broken inside a word.
struct WidgetCardTitle: View {
    let text: String
    /// The type's icon, or nil where the heading has its own.
    let icon: String?
    /// The title's own tooltip (Reported health's controller caveat), which the icon shows in place of the title's words.
    var tooltip: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    /// What a long press on the title's icon shows: the title's own tooltip where it has one, else the title (#921 r1 F01).
    static func iconTooltip(_ text: String, tooltip: String?) -> String { tooltip ?? text }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            WordWrapText(text: text, lines: 2, measuresLines: false)
            if let icon {
                WidgetGlyph(key: icon, size: 15 * WidgetsGrid.textScale(typeSize))
                    .widgetTooltip(WidgetCardTitle.iconTooltip(text, tooltip: tooltip))
            } else {
                // One line ending in "…": never a line broken inside a word ("Weekl / y ch…").
                Text(text).lineLimit(1)
            }
        }
        .font(VoltTypeSpec(.medium, 13, .subheadline).font)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// The age footer's ticks: each whole minute of the oldest reading's age (from `start`, the latest at or before the
/// view's first date, so it draws at once), merged with each local midnight after it.
struct WidgetFooterSchedule: TimelineSchedule {
    let start: Date
    var calendar = Calendar.current

    func entries(from: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        let whole = max(0, (from.timeIntervalSince(start) / 60).rounded(.down))
        var minute = start.addingTimeInterval(whole * 60)
        var midnight = nextMidnight(after: from)
        return AnyIterator {
            if midnight < minute {
                defer { midnight = nextMidnight(after: midnight) }
                return midnight
            }
            defer { minute = minute.addingTimeInterval(60) }
            return minute
        }
    }

    private func nextMidnight(after date: Date) -> Date {
        calendar.nextDate(after: date, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime)
            ?? .distantFuture
    }
}

struct WordWrapText: View {
    let text: String

    var lines: Int? = nil
    var alignment: TextAlignment = .leading
    /// With `lines`, a text needing more lines is passed over by a ViewThatFits (the next rung takes it). Off, it keeps
    /// `lines` lines ending in "…" whenever its words fit (a card title, as Android's maxLines with an end ellipsis).
    var measuresLines = true

    var body: some View {
        // Its widest word measured in the font (WholeWordWrap's measure), so a line break never falls inside it: by letter
        // count, French "Finalisation" passed for wider than "téléphone…" (#907 r1 F03, #900 r2 F01).
        WordWrapLayout(lines: lines) {
            WidestWord(text: text)
            Text(text).lineLimit(lines).multilineTextAlignment(alignment).fixedSize(horizontal: false, vertical: true)
            if lines != nil && measuresLines { Text(text).lineLimit(nil).multilineTextAlignment(alignment).hidden() }
        }
    }
}

/// A card-wide tap (the recorder's start target, RecorderTap.card), its padding and corners included; none for others.
struct WidgetCardTap: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).onTapGesture(perform: action)
        } else {
            content
        }
    }
}
