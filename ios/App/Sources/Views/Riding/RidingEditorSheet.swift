// The tune menu (RidingScreen.edit): the layout editor (RidingLayoutSheet over RidingEditor), then riding mode's own
// settings (MoreScreen.RidingSettingsMenu, also the Riding mode settings page: HubRidingSettings). Every change saves at
// once under Android's names with Android's bytes, and only below the menu's close speed (RidingFrames.PickerSheet.accept,
// judged on the live speed at the moment of the change); real speed of 4 mph or more closes it.

import SwiftUI
import VoltKit

enum RidingNames {
    static func t(_ key: String, _ args: String...) -> String {
        TextCatalog.render(key, language: TextCatalog.language, args: args.map { $0.textArg })
    }

    static func frame(_ id: String) -> String { t("riding_frame_" + id) }
    static func frameSummary(_ id: String) -> String { t("riding_frame_" + id + "_summary") }

    static func content(_ id: String?) -> String {
        guard let id, id != RidingLayout.NONE else { return t("riding_content_none") }
        if TextCatalog.has("riding_label_" + id) { return t("riding_label_" + id) }
        if TextCatalog.has("riding_content_" + id) { return t("riding_content_" + id) }
        return id
    }

    static func spot(_ frame: String, _ spot: RidingLayout.Spot) -> String {
        let n = String(RidingEditor.number(frame, spot))
        switch spot.kind {
        case .BIG: return t("riding_spot_big")
        case .HIGHLIGHT: return t("riding_spot_highlight")
        case .RING: return t("riding_spot_ring")
        case .TRACE: return t("riding_spot_chart")
        case .CHIP: return t("riding_spot_chip", n)
        case .STRIP: return t("riding_spot_strip", n)
        default: return t("riding_spot_tile", n)
        }
    }

    static func switchName(_ id: String) -> String { t("riding_switch_" + id) }
    static func switchSummary(_ id: String) -> String { t("riding_switch_" + id + "_summary") }
}

struct RidingEditorSheet: View {
    @ObservedObject var model: RidingModel
    @Environment(\.dismiss) private var dismiss
    @State private var editor: RidingEditor?
    @State private var version = 0

    var body: some View {
        // Volt's sheet frame (MainActivity.sheetContent): the grab handle, the 20 pt bold title and the round close.
        VStack(spacing: 0) {
            VoltSheetHeader(title: TextCatalog.string("riding_layout_title"), close: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    if let editor { RidingLayoutSections(editor: editor, apply: apply).id(version) }
                    RidingSettingsSections(settings: model.settings, allowed: { model.settingsMayChange() },
                                           journals: model.app?.rides.phoneDirectory)
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .onAppear { if editor == nil { editor = RidingEditor(model.config.layout()) } }
    }

    /// One edit: applied to the working copy, then saved for this scooter (RidingScreen.saveLayout's rule).
    private func apply(_ editor: RidingEditor, _ change: () -> Void) {
        change()
        model.save(editor.working)
        version += 1
    }
}

/// The layout editor's groups (RidingLayoutSheet): the three frames drawn side by side, the frame's spots, Focus's chips
/// under the speed in a group of their own (RidingEditor.besideChips), then the frame's switches and Reset (shown, and
/// disabled while the frame is at its defaults). A spot's row opens its choices inline under it, one row at a time.
struct RidingLayoutSections: View {
    let editor: RidingEditor
    let apply: (RidingEditor, () -> Void) -> Void
    /// The spot whose choices are open under its row (RidingLayoutSheet.open), or nil.
    @State private var open: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let label = VoltTypeSpec(.bold, 16, .body)
    static let value = VoltTypeSpec(.bold, 15, .subheadline)
    static let choice = VoltTypeSpec(.regular, 15, .subheadline)

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(RidingLayout.FRAMES, id: \.self) { frame in frameOption(frame) }
        }
        .padding(.vertical, 4)
        let groups = RidingLayoutSections.groups(editor)
        SettingsLabel(text: TextCatalog.string("riding_editor_spots"))
        spotGroup(groups.spots)
        if !groups.beside.isEmpty {
            SettingsLabel(text: TextCatalog.string("riding_editor_beside_speed"))
            spotGroup(groups.beside)
        }
        SettingsLabel(text: TextCatalog.string("riding_editor_options"))
        SettingsGroup {
            ForEach(Array(RidingEditor.switches(editor.frame).enumerated()), id: \.element) { i, id in
                if i > 0 { SettingsDivider() }
                SettingsToggleRow(title: RidingNames.switchName(id), subtitle: RidingNames.switchSummary(id),
                                  isOn: Binding(get: { editor.on(id) }, set: { value in apply(editor) { editor.set(id, value) } }))
            }
        }
        Button(TextCatalog.string("riding_editor_reset", RidingNames.frame(editor.frame))) { apply(editor) { editor.reset() } }
            .buttonStyle(VoltSecondaryButtonStyle())
            .disabled(!editor.canReset)
    }

    /// The frames' groups: the frame's spots, and the chips under Focus's speed in their own group.
    static func groups(_ editor: RidingEditor) -> (spots: [RidingLayout.Spot], beside: [RidingLayout.Spot]) {
        (editor.spots(editor.frame), RidingEditor.besideChips(editor.frame))
    }

    /// A frame's thumbnail (132 pt, outlined in red while it's the frame on show) with its name under it.
    private func frameOption(_ frame: String) -> some View {
        let selected = editor.frame == frame
        return Button { apply(editor) { if editor.showFrame(frame) { open = nil } } } label: {
            VStack(spacing: 8) {
                RidingFrameThumb(frame: frame, selected: selected).frame(height: 132)
                Text(RidingNames.frame(frame)).font(RidingLayoutSections.value.font)
                    .foregroundStyle(selected ? VoltPalette.text : VoltPalette.muted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RidingNames.frame(frame))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func spotGroup(_ spots: [RidingLayout.Spot]) -> some View {
        SettingsGroup {
            ForEach(Array(spots.enumerated()), id: \.element.id) { i, spot in
                if i > 0 { SettingsDivider() }
                spotRow(spot)
                if open == spot.id { choices(spot) }
            }
        }
    }

    /// A spot's row: its name, and a pill with what it shows (accent while open, its chevron turned); a tap opens or
    /// closes its choices under it.
    private func spotRow(_ spot: RidingLayout.Spot) -> some View {
        let name = RidingNames.spot(editor.frame, spot), shows = RidingNames.content(editor.content(spot.id))
        let expanded = open == spot.id
        return Button { VoltMotion.animate(reduce: reduceMotion, .timingCurve(0.2, 0, 0, 1, duration: 0.22)) { open = expanded ? nil : spot.id } } label: {
            HStack(spacing: 10) {
                Text(name).font(RidingLayoutSections.label.font).foregroundStyle(VoltPalette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text(shows).font(RidingLayoutSections.value.font).foregroundStyle(expanded ? Color.white : VoltPalette.text)
                        .lineLimit(2)
                    VoltLineIcon(key: "chevron", size: 18).foregroundStyle(expanded ? Color.white : VoltPalette.muted)
                        .rotationEffect(.degrees(expanded ? -90 : 90))
                }
                .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 8)
                .background(Capsule().fill(expanded ? VoltPalette.accent : VoltPalette.raised))
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TextCatalog.string("riding_editor_spot_spoken", name, shows))
        .accessibilityAddTraits(.isButton)
    }

    /// The spot's choices inline under its row: 48 pt rows with Volt's radio dot; a pick saves and closes them.
    private func choices(_ spot: RidingLayout.Spot) -> some View {
        let current = editor.content(spot.id)
        return VStack(spacing: 0) {
            ForEach(RidingEditor.options(spot), id: \.self) { choice in
                let selected = choice == current
                Button { apply(editor) { _ = editor.choose(spot.id, choice); open = nil } } label: {
                    HStack(spacing: 12) {
                        RidingRadioDot(checked: selected)
                        Text(RidingNames.content(choice))
                            .font(selected ? RidingLayoutSections.value.font : RidingLayoutSections.choice.font)
                            .foregroundStyle(selected ? VoltPalette.accentText : VoltPalette.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, VoltMetrics.groupCardPaddingHorizontal + 12).padding(.trailing, 4).padding(.vertical, 4)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.voltRow)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(RidingNames.content(choice))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .transition(.opacity)
    }
}

/// Ui.RadioDot at 20 pt: a grey 2 pt ring, or a 5 pt red ring when chosen.
struct RidingRadioDot: View {
    let checked: Bool
    var body: some View {
        let width: CGFloat = checked ? 5 : 2
        Circle().inset(by: width / 2)
            .stroke(checked ? VoltPalette.accent : VoltPalette.muted, lineWidth: width)
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
    }
}

/// RidingLayoutSheet.Thumb: a frame drawn as blocks in its shape rather than a picture (Focus's stacked rows, Halo's ring,
/// Trace's chart, the power bar at the left edge) on a phone screen in the middle of a card, the card outlined in red
/// while it's the frame on show.
struct RidingFrameThumb: View {
    let frame: String
    let selected: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in draw(&context, size) }
            .accessibilityHidden(true)
    }

    private func block(_ c: inout GraphicsContext, _ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat, _ color: Color) {
        let rect = CGRect(x: l, y: t, width: r - l, height: b - t)
        let radius = min(rect.height, rect.width) * 0.25
        c.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
    }

    private func tiles(_ c: inout GraphicsContext, _ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat, _ gap: CGFloat) {
        let m = (l + r) / 2
        block(&c, l, t, m - gap / 2, b, VoltPalette.raised)
        block(&c, m + gap / 2, t, r, b, VoltPalette.raised)
    }

    private func draw(_ c: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        let card = CGRect(x: 1, y: 1, width: w - 2, height: h - 2)
        c.fill(Path(roundedRect: card, cornerRadius: 16), with: .color(scheme == .dark ? VoltPalette.surface : VoltPalette.raised))
        if selected {
            c.stroke(Path(roundedRect: CGRect(x: 1.5, y: 1.5, width: w - 3, height: h - 3), cornerRadius: 16), with: .color(VoltPalette.accent),
                     lineWidth: 3)
        }
        // A phone screen in the middle of the card.
        let sh = h - 16, sw = min(w - 16, sh * 0.52), sx = (w - sw) / 2, sy: CGFloat = 8
        c.fill(Path(roundedRect: CGRect(x: sx, y: sy, width: sw, height: sh), cornerRadius: 6), with: .color(VoltPalette.background))
        let pad = sw * 0.06, left = sx + pad, top = sy + pad * 2.2, right = sx + sw - pad, bottom = sy + sh - pad
        // The top bar, and the power bar at the left edge.
        block(&c, left, sy + pad, right, sy + pad * 1.9, VoltPalette.raised)
        let bar = sw * 0.07
        block(&c, left, top, left + bar, bottom, VoltPalette.raised)
        block(&c, left, top + (bottom - top) * 0.45, left + bar, bottom, VoltPalette.accent)
        let x = left + bar + pad, cw = right - x
        switch frame {
        case RidingLayout.HALO: halo(&c, x: x, cw: cw, top: top, right: right, sh: sh, pad: pad)
        case RidingLayout.TRACE: trace(&c, x: x, cw: cw, top: top, right: right, sh: sh, pad: pad)
        default:
            block(&c, x, top, x + cw * 0.7, top + sh * 0.16, VoltPalette.text)
            var y = top + sh * 0.22
            block(&c, x, y, x + cw * 0.8, y + sh * 0.1, VoltPalette.muted)
            y += sh * 0.15
            tiles(&c, x, y, right, y + sh * 0.12, pad)
            y += sh * 0.15
            tiles(&c, x, y, right, y + sh * 0.12, pad)
        }
    }

    private func halo(_ c: inout GraphicsContext, x: CGFloat, cw: CGFloat, top: CGFloat, right: CGFloat, sh: CGFloat, pad: CGFloat) {
        let cx = x + cw / 2, cy = top + cw * 0.45, radius = cw * 0.38
        let style = StrokeStyle(lineWidth: cw * 0.07, lineCap: .round)
        func arc(_ sweep: Double) -> Path {
            var p = Path()
            p.addArc(center: CGPoint(x: cx, y: cy), radius: radius, startAngle: .degrees(135), endAngle: .degrees(135 + sweep), clockwise: false)
            return p
        }
        c.stroke(arc(270), with: .color(VoltPalette.raised), style: style)
        c.stroke(arc(170), with: .color(VoltPalette.accent), style: style)
        block(&c, cx - radius * 0.45, cy - radius * 0.3, cx + radius * 0.45, cy + radius * 0.25, VoltPalette.text)
        var y = cy + radius + pad * 1.4
        block(&c, x, y, right, y + sh * 0.07, VoltPalette.muted)
        y += sh * 0.1
        tiles(&c, x, y, right, y + sh * 0.13, pad)
        y += sh * 0.16
        block(&c, x, y, right, y + sh * 0.05, VoltPalette.raised)
    }

    private func trace(_ c: inout GraphicsContext, x: CGFloat, cw: CGFloat, top: CGFloat, right: CGFloat, sh: CGFloat, pad: CGFloat) {
        block(&c, x, top, x + cw * 0.55, top + sh * 0.1, VoltPalette.text)
        block(&c, right - cw * 0.28, top, right, top + sh * 0.045, VoltPalette.accent)
        var y = top + sh * 0.16
        let ch = sh * 0.2
        block(&c, x, y, right, y + ch, VoltPalette.raised)
        let mid = y + ch * 0.55
        var line = Path()
        for i in 0..<6 {
            let a = x + cw * CGFloat(i) / 6, b = x + cw * CGFloat(i + 1) / 6
            let even = i % 2 == 0
            line.move(to: CGPoint(x: a, y: mid - (even ? ch * 0.25 : -ch * 0.1)))
            line.addLine(to: CGPoint(x: b, y: mid - (even ? -ch * 0.1 : ch * 0.25)))
        }
        c.stroke(line, with: .color(VoltPalette.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        y += ch + pad * 1.4
        block(&c, x, y, right, y + sh * 0.1, VoltPalette.muted)
        y += sh * 0.13
        tiles(&c, x, y, right, y + sh * 0.12, pad)
    }
}

/// Riding mode's own settings (MoreScreen.RidingSettingsMenu), in Android's order, saved under Android's keys: Screen
/// brightness, Screen rotation, Night vision with its schedule (Sunset from, Starts, Ends, the next switch), Open
/// automatically, Record rides automatically (the tune menu only), Hide status bar, Show seconds on clock, then Reset
/// Volt auto brightness (only once levels were taught) and the brightness note.
struct RidingSettingsSections: View {
    let settings: UserDefaults
    /// Asked before each change saves: false at riding speed, or once the menu has gone.
    var allowed: () -> Bool = { true }
    /// The phone-ride journals, for Sunset from's ride area (nil: the time zone only).
    var journals: URL? = nil
    /// Ride › Riding mode leaves Record rides automatically to its one home (RidingSettingsMenu.withoutAutoRecord).
    var autoRecord = true
    /// The wall clock and zone (tests and renders fix them).
    var now: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    var zone: () -> TimeZone = { TimeZone.current }
    @State private var tick = 0
    @State private var consentShown = false
    @State private var timeEditing: TimeEdit?
    @State private var resetDone = false

    struct TimeEdit: Identifiable {
        let key: String, fallback: Int, title: String
        var id: String { key }
    }

    var body: some View {
        let _ = tick
        RidingSettingsContent(settings: settings, autoRecord: autoRecord, now: now(), zone: zone(), resetDone: resetDone,
                              select: select, toggle: toggle, consent: { if allowed() { consentShown = true } },
                              time: { key, fallback, title in if allowed() { timeEditing = TimeEdit(key: key, fallback: fallback, title: title) } },
                              reset: reset)
            .sheet(isPresented: $consentShown) {
                RidingNightConsent(allow: { answer(NightSchedule.AREA_ALLOW) }, zone: { answer(NightSchedule.AREA_DECLINE) })
            }
            .sheet(item: $timeEditing) { edit in
                RidingTimeSheet(title: edit.title, minutes: NightSchedule.minutes(settings.object(forKey: edit.key) as? Int ?? edit.fallback, edit.fallback),
                                settings: settings, zone: zone()) { minutes in
                    guard allowed() else { return }
                    settings.set(minutes, forKey: edit.key)
                    tick += 1
                }
            }
            .onAppear {
                // The ride's area is read each time the menu opens (it's never stored); the caption follows once known.
                if let journals, RidingNightArea.usesRideArea(settings) { RidingNightArea.readRideArea(journals) { tick += 1 } }
            }
    }

    /// A selector's pick: saved when it differs and a change is allowed now; night's choices may ask for the consent.
    private func select(_ key: String, _ value: String, _ fallback: String) {
        guard value != (settings.string(forKey: key) ?? fallback), allowed() else { tick += 1; return }
        settings.set(value, forKey: key)
        tick += 1
        if key == NightSchedule.MODE_KEY || key == NightSchedule.SCHEDULE_KEY { nightChanged() }
    }

    private func toggle(_ key: String, _ on: Bool) {
        guard allowed() else { tick += 1; return }
        settings.set(on, forKey: key)
        tick += 1
    }

    /// Scheduled from sunset with no answer yet about the ride's area: ask (RidingSettingsMenu.nightChanged).
    private func nightChanged() {
        if RidingSettingsSections.asksConsent(settings) { consentShown = true }
    }

    static func asksConsent(_ settings: UserDefaults) -> Bool {
        let scheduled = NightSchedule.mode(settings.string(forKey: NightSchedule.MODE_KEY)) == NightSchedule.SCHEDULED
        let sun = NightSchedule.schedule(settings.string(forKey: NightSchedule.SCHEDULE_KEY)) == NightSchedule.SUN
        return scheduled && sun && settings.object(forKey: NightSchedule.AREA_KEY) == nil
    }

    private func answer(_ value: String) {
        consentShown = false
        guard allowed() else { return }
        settings.set(value, forKey: NightSchedule.AREA_KEY)
        tick += 1
        if value == NightSchedule.AREA_ALLOW, let journals { RidingNightArea.readRideArea(journals) { tick += 1 } }
    }

    private func reset() {
        guard allowed() else { return }
        RidingBrightness.forget(RidingBrightnessDefaults(settings))
        resetDone = true
        tick += 1
    }
}

/// What the settings show, from the stored values (no state of its own).
struct RidingSettingsContent: View {
    let settings: UserDefaults
    let autoRecord: Bool
    let now: Int64
    let zone: TimeZone
    let resetDone: Bool
    let select: (String, String, String) -> Void
    let toggle: (String, Bool) -> Void
    let consent: () -> Void
    let time: (String, Int, String) -> Void
    let reset: () -> Void

    private func t(_ key: String) -> String { TextCatalog.string(key) }

    private func field(_ title: String, _ key: String, _ options: [(String, String)], _ fallback: String, shown: String) -> some View {
        UnitsField(title: title, options: options.map { (label: $0.0, value: $0.1) },
                   selection: Binding(get: { shown }, set: { select(key, $0, fallback) }))
    }

    private func stored(_ key: String) -> Bool { RidingClockSeconds.on(settings.object(forKey: key)) }

    var body: some View {
        SettingsLabel(text: t("riding_display_section"))
        // The iPhone has no ambient-light reading: Phone and Fixed only (Android without a light sensor). A saved "auto"
        // shows as Phone and stays saved.
        field(t("riding_display_brightness"), RidingBrightness.MODE_KEY,
              [(t("riding_display_phone"), RidingBrightness.PHONE), (t("riding_display_fixed"), RidingBrightness.FIXED)],
              RidingBrightness.PHONE, shown: RidingModel.storedBrightnessMode(settings))
            .searchAnchor(HubSearchTables.settingAnchor(HubSearchTables.settingRidingBrightness))
        field(t("riding_display_rotation"), RidingRotation.KEY,
              [(t("riding_display_rotation_lock"), RidingRotation.LOCK), (t("riding_display_rotation_follow"), RidingRotation.FOLLOW)],
              RidingRotation.LOCK, shown: RidingRotation.locks(settings.string(forKey: RidingRotation.KEY)) ? RidingRotation.LOCK : RidingRotation.FOLLOW)
        night
        SettingsGroup {
            SettingsToggleRow(title: t("riding_display_auto_open"), subtitle: t("riding_display_auto_open_sub"),
                              isOn: Binding(get: { stored(AutoStartPolicy.autoRideModeKey) }, set: { toggle(AutoStartPolicy.autoRideModeKey, $0) }))
                .searchAnchor(HubSearchTables.settingRidingAutoOpen)
            if autoRecord {
                SettingsDivider()
                SettingsToggleRow(title: t("more_prefs_auto_record"), subtitle: t("more_prefs_auto_record_sub"),
                                  isOn: Binding(get: { stored(AutoStartPolicy.autoRecordKey) }, set: { toggle(AutoStartPolicy.autoRecordKey, $0) }))
                    .searchAnchor(HubSearchTables.settingRidingAutoRecord)
            }
            SettingsDivider()
            SettingsToggleRow(title: t("riding_display_hide_status_bar"), subtitle: t("riding_display_hide_status_bar_sub"),
                              isOn: Binding(get: { stored(RidingBars.HIDE_STATUS_BAR_KEY) }, set: { toggle(RidingBars.HIDE_STATUS_BAR_KEY, $0) }))
                .searchAnchor(HubSearchTables.settingRidingHideStatusBar)
            SettingsDivider()
            SettingsToggleRow(title: t("riding_display_clock_seconds"), subtitle: t("riding_display_clock_seconds_sub"),
                              isOn: Binding(get: { stored(RidingClockSeconds.KEY) }, set: { toggle(RidingClockSeconds.KEY, $0) }))
                .searchAnchor(HubSearchTables.settingRidingClockSeconds)
        }
        .padding(.top, 6)
        SettingsGroup {
            if RidingBrightness.learned(RidingBrightnessDefaults(settings)) {
                SettingsActionRow(title: t("riding_display_reset"), subtitle: t("riding_display_reset_sub"), identifier: "preference_riding_brightness_reset", action: reset)
                SettingsDivider()
            }
            if resetDone { RidingSettingsNote(text: t("riding_display_reset_done"), color: VoltPalette.text) }
            RidingSettingsNote(text: t("riding_display_note_no_sensor"))
        }
        .padding(.top, 6)
    }

    /// Night vision: Off · On · Scheduled, then Sunset to sunrise or Custom times, then the group of rows the choices
    /// reveal (Sunset from for the sun; Starts and Ends for custom times, or when the zone has no sunset), the next switch
    /// and the note.
    @ViewBuilder private var night: some View {
        let mode = NightSchedule.mode(settings.string(forKey: NightSchedule.MODE_KEY))
        let schedule = NightSchedule.schedule(settings.string(forKey: NightSchedule.SCHEDULE_KEY))
        let scheduled = mode == NightSchedule.SCHEDULED
        let state = RidingNightArea.state(settings, zone: zone, nowMs: now)
        let rows = RidingSettingsContent.nightRows(scheduled: scheduled, sun: schedule == NightSchedule.SUN, source: state.source)
        field(t("riding_night_vision"), NightSchedule.MODE_KEY,
              [(t("riding_night_off"), NightSchedule.OFF), (t("riding_night_on"), NightSchedule.ON), (t("riding_night_scheduled"), NightSchedule.SCHEDULED)],
              NightSchedule.OFF, shown: mode)
            .searchAnchor(HubSearchTables.settingAnchor(HubSearchTables.settingRidingNight))
        if scheduled {
            field(t("riding_night_schedule"), NightSchedule.SCHEDULE_KEY,
                  [(t("riding_night_sun"), NightSchedule.SUN), (t("riding_night_custom"), NightSchedule.CUSTOM)],
                  NightSchedule.SUN, shown: schedule)
        }
        SettingsGroup {
            if rows.from {
                let ride = RidingNightArea.usesRideArea(settings)
                SettingsActionRow(title: t("riding_night_from"), subtitle: RidingSettingsContent.sourceText(state.source, ride: ride),
                                  value: t(ride ? "riding_night_from_ride" : "riding_night_from_zone"), identifier: "preference_riding_night_from", action: consent)
                SettingsDivider()
            }
            if rows.times {
                SettingsActionRow(title: t("riding_night_starts"), value: clock(NightSchedule.START_KEY, NightSchedule.START_DEFAULT),
                                  identifier: "preference_riding_night_starts") { time(NightSchedule.START_KEY, NightSchedule.START_DEFAULT, t("riding_night_starts")) }
                SettingsDivider()
                SettingsActionRow(title: t("riding_night_ends"), value: clock(NightSchedule.END_KEY, NightSchedule.END_DEFAULT),
                                  identifier: "preference_riding_night_ends") { time(NightSchedule.END_KEY, NightSchedule.END_DEFAULT, t("riding_night_ends")) }
                SettingsDivider()
            }
            if let next = RidingSettingsContent.nextText(scheduled: scheduled, state: state, now: now, clock: wallClock) {
                RidingSettingsNote(text: next, color: VoltPalette.text)
            }
            RidingSettingsNote(text: t("riding_night_note"))
        }
        .padding(.top, 6)
    }

    /// Which of night's rows show (RidingSettingsMenu.refreshNight): Sunset from for a sun schedule; the custom times for
    /// Custom, or for the sun where the zone gives no place.
    static func nightRows(scheduled: Bool, sun: Bool, source: NightSchedule.Source?) -> (from: Bool, times: Bool) {
        let custom = scheduled && (!sun || source == .NONE)
        return (scheduled && sun, custom)
    }

    static func sourceText(_ source: NightSchedule.Source?, ride: Bool) -> String {
        switch source ?? .ZONE {
        case .RIDE: return TextCatalog.string("riding_night_source_ride")
        case .NONE: return TextCatalog.string("riding_night_source_none")
        default: return TextCatalog.string(ride ? "riding_night_source_ride_none" : "riding_night_source_zone")
        }
    }

    /// The next switch within a day, or no sunset or sunrise today; nil otherwise.
    static func nextText(scheduled: Bool, state: NightSchedule.State, now: Int64, clock: (Int64) -> String) -> String? {
        guard scheduled else { return nil }
        if state.nextMs > 0 && state.nextMs - now < 86_400_000 {
            return TextCatalog.string(state.night ? "riding_night_next_off" : "riding_night_next_on", clock(state.nextMs))
        }
        if state.today == .ALWAYS_DAY { return TextCatalog.string("riding_night_no_sunset") }
        if state.today == .ALWAYS_NIGHT { return TextCatalog.string("riding_night_no_sunrise") }
        return nil
    }

    private var use24Hour: Bool {
        DisplayTime.is24Hour(settings.string(forKey: PrefsRegistry.App.timeFormat.name), phone24Hour: DisplayTime.phone24Hour())
    }

    private func wallClock(_ ms: Int64) -> String { DisplayTime.clock(wallMs: ms, use24Hour: use24Hour, zone: zone, locale: Locale.current) }

    /// A custom time as the phone's clock shows it today.
    private func clock(_ key: String, _ fallback: Int) -> String {
        let minutes = NightSchedule.minutes(settings.object(forKey: key) as? Int ?? fallback, fallback)
        let at = RidingNightTimes.date(minutes: minutes, on: Date(timeIntervalSince1970: Double(now) / 1000), zone: zone)
        return wallClock(Int64(at.timeIntervalSince1970 * 1000))
    }
}

/// A note line in a group card (Ui.caption with 7 dp above and below).
struct RidingSettingsNote: View {
    let text: String
    var color: Color = VoltPalette.muted
    var body: some View {
        Text(text)
            .font(VoltType.caption.font)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, 10)
    }
}

/// The ride area consent (RidingSettingsMenu.consent): use the last ride's area (rounded, on the phone) or the time zone.
/// Dismissed without an answer, nothing is saved.
struct RidingNightConsent: View {
    let allow: () -> Void
    let zone: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(TextCatalog.string("riding_night_consent_title")).font(VoltType.cardHeading.font).foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(TextCatalog.string("riding_night_consent_body")).font(VoltType.body.font).foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(TextCatalog.string("riding_night_consent_allow"), action: allow).buttonStyle(VoltPrimaryButtonStyle()).padding(.top, 4)
                .accessibilityIdentifier("riding_night_consent_allow")
            Button(TextCatalog.string("riding_night_consent_zone"), action: zone).buttonStyle(VoltSecondaryButtonStyle())
                .accessibilityIdentifier("riding_night_consent_zone")
        }
        .padding(VoltMetrics.pageSide)
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.medium, .large])
        .background(VoltPalette.background.ignoresSafeArea())
    }
}

/// A custom time's picker (Android's TimePickerDialog): the phone's 12 or 24 hour wheel, saved with Done.
/// A custom night time (minutes after midnight, Android's key) on a day's clock: by the clock's hour and minute, so the
/// two days the clocks change keep 22:00 at 22:00; the wheel in Volt's own 12/24-hour style.
enum RidingNightTimes {
    static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    /// `minutes` on `day`'s date in `zone`. A time the clocks skip (spring forward) is the next one that exists.
    static func date(minutes: Int, on day: Date, zone: TimeZone) -> Date {
        let c = calendar(zone)
        let m = ((minutes % 1440) + 1440) % 1440
        return c.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day)
            ?? c.startOfDay(for: day).addingTimeInterval(Double(m * 60))
    }

    /// The clock time a picked date shows in `zone`, as minutes after midnight.
    static func minutes(_ date: Date, zone: TimeZone) -> Int {
        let parts = calendar(zone).dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The wheel's locale: the app's language with Volt's time format setting (as the battery's time picker does).
    static func pickerLocale(_ settings: UserDefaults, base: Locale = AppSettingsState.displayLocale,
                             phone24Hour: Bool = DisplayTime.phone24Hour()) -> Locale {
        var parts = Locale.Components(locale: base)
        let use24 = DisplayTime.is24Hour(settings.string(forKey: PrefsRegistry.App.timeFormat.name), phone24Hour: phone24Hour)
        parts.hourCycle = use24 ? .zeroToTwentyThree : .oneToTwelve
        return Locale(components: parts)
    }
}

struct RidingTimeSheet: View {
    let title: String
    let minutes: Int
    let settings: UserDefaults
    let zone: TimeZone
    let save: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked = Date()

    var body: some View {
        NavigationStack {
            DatePicker(title, selection: $picked, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.locale, RidingNightTimes.pickerLocale(settings))
                .environment(\.timeZone, zone)
                .frame(maxWidth: .infinity)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(TextCatalog.string("common_cancel")) { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(TextCatalog.string("common_done")) {
                            save(RidingNightTimes.minutes(picked, zone: zone))
                            dismiss()
                        }
                    }
                }
        }
        .presentationDetents([.medium])
        .onAppear {
            picked = RidingNightTimes.date(minutes: minutes, on: Date(), zone: zone)
        }
    }
}

/// Ride › Riding mode (HubRidingSettings): the tune menu's settings as a page outside riding mode, the same keys and
/// bytes; Record rides automatically left to its own home. Outside riding mode every change may save.
struct RidingSettingsPage: View {
    @EnvironmentObject private var app: AppModel
    var body: some View {
        VoltPage(title: TextCatalog.string("hub_page_ride_riding"), page: HubPages.rideRiding) {
            RidingSettingsSections(settings: app.settings, journals: app.rides.phoneDirectory, autoRecord: false)
        }
        .navigationTitle("")
    }
}
