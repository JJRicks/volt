// The Controls page, reached from the dashboard as Android's dock "Controls" is: the controls CapabilityResolver offers
// this model, in Android's page order (ControlsPages: Controls with the UT5 MAX top speed card, Assists, Speed limits,
// Battery & charging, Battery modes, Lights & sound, Line and Star lights, Security), each page's rows in Android's cards
// (ControlsPages.cards: Lights & sound keeps its Line and Star lights links in its one card). Disconnected, the page
// starts with Android's "Last seen (disconnected)" banner and Connect (LastSeenBanner). Each row answers as Android's
// ControlRow does (ControlRowView); a row offers only the values its decision allows (ControlPanel), and every change
// goes through ScooterConnection.change, so the gate decides again and the readback confirms.
// A model Volt can't identify yet shows the "Limited controls on this model" banner with Identify (an identified model
// has none, #965); every model shows only the rows it maps, and an unknown one has none: readings and the lock only.

import SwiftUI
import VoltKit

struct ControlsView: View {
    /// The Hub page shown (HubPages: Controls, Assists, Speed limits, Lights & sound, Line lights, Star lights,
    /// Security): its own rows and its links to sub-pages that have rows on this model, in Android's cards.
    var page: String = HubPages.controls
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    var body: some View {
        VoltPage(title: page == HubPages.controls ? L.controlsTitle : HubPages.title(page) ?? L.controlsTitle, page: page) {
            if let c = model.connection {
                ControlsList(connection: c, page: page, exitSimulation: { model.exitSimulation(); router.path = [] })
                // Scooter › Security's own part under its rows (Views/Security): the PIN and proximity unlock.
                if page == HubPages.security { SecuritySection(connection: c) }
            } else {
                LastSeenBannerHost(page: page)
                TestReviewBannerHost() // an unfinished try, offline too (MainActivity's testBanner)
                if page == HubPages.security { SecurityLockBar(connection: nil).searchAnchor("lock") }
            }
        }
        .navigationTitle("")
    }
}

private struct ControlsList: View {
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    let page: String
    let exitSimulation: () -> Void
    /// Android's "units" setting: speed labels only (every option keeps its catalogue km/h value, which is what's sent).
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    var body: some View {
        let snapshot = connection.controls.shown(units: units)
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            LastSeenBannerHost(page: page)
            // After the Last seen banner, as Android's ControlsScreen: the limited-controls banner (LimitedModelNotice).
            LimitedModelNotice(connection: connection)
            // Then an identified EU model's note with its × (MainActivity's euBanner, after readOnlyBanner; #1010).
            EuModelsNotice(connection: connection)
            // Then the unfinished or running try's banner (MainActivity's testBanner, after readOnlyBanner).
            TestReviewBannerHost()
            if page == HubPages.security { SecurityLockBar(connection: connection).searchAnchor("lock") }
            if !snapshot.hasControls && snapshot.live {
                VoltCard {
                    Text(ControlsText.noControlsForModel)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            let rows = snapshot.sections.filter { $0.page == page }.flatMap(\.rows)
            ForEach(rows.filter { $0.kind == .topSpeed }) { row in
                TopSpeedCard(row: row, live: snapshot.live, units: units, connection: connection).searchAnchor(HubSearchTables.rowTopSpeed)
            }
            let shown = Set(snapshot.sections.flatMap { s in s.rows.map(\.key) })
            ForEach(Array(ControlsView.cards(page, rows: rows, shown: shown, clock: snapshot.clock).enumerated()), id: \.offset) { _, card in
                ControlsCard(card: card, connection: connection)
            }
        }
        // Motion.reveal for the EU note (MainActivity: Motion.reveal(glide, euBanner, ...)): as it comes or goes, what sits
        // below glides to its place over CHANGE_MS on STANDARD; at once with Reduce Motion.
        .voltAnimation(EuModelsBanner.glide, value: model.euModelsNoteShows(connection))
    }
}

/// One of a page's cards: its rows and links in Android's order (Ui.groupCard: 12 dp sides, 2 dp above and below, a
/// full-width rule between rows); a card of links only keeps the settings link card's look.
private struct ControlsCard: View {
    let card: [ControlsView.Item]
    @ObservedObject var connection: ScooterConnection

    var body: some View {
        if card.allSatisfy({ if case .link = $0 { return true } else { return false } }) {
            SettingsGroup {
                ForEach(Array(card.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                    itemView(item)
                }
            }
        } else {
            VoltCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(card.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                        itemView(item)
                    }
                }
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
            }
        }
    }

    @ViewBuilder private func itemView(_ item: ControlsView.Item) -> some View {
        switch item {
        case .row(let row):
            if ControlRowWords.inline(row.key, choice: row.kind == .choice) {
                // Search lands on them by their key, as on ControlRowView (Android tags the inline rows the same way).
                if row.key.hasSuffix("_pattern") { InlinePatternRow(row: row, connection: connection).searchAnchor(row.key) }
                else { InlineColorRow(row: row, connection: connection).searchAnchor(row.key) }
            } else {
                ControlRowView(row: row, connection: connection)
            }
        case .link(let page): SettingsLinkRow(title: HubPages.title(page) ?? page, route: Route(page))
        case .headlight: HeadlightInfoRow().searchAnchor(HubSearchTables.rowHeadlightInfo)
        case .clock(let clock): ClockSyncRow(clock: clock, connection: connection).searchAnchor(HubSearchTables.rowClockSync)
        }
    }
}

/// Connected to a model Volt can't identify yet, or whose advertised Model ID conflicts with its serial (#979): one banner,
/// always with Identify (MainActivity.ControlsScreen's readOnlyBanner and identifyAction, both while limitedBanner()). An
/// identified model has none (owner, Dec 7 2026). Android's ControlsScreen holds every scooter page's
/// rows, so the banner is on each of them: the Controls, Lights and Security pages here, and Battery & charging under its
/// summary (HubBatterySummary over ControlsScreen). Rows the model doesn't map are left out by ControlPanel's placement.
struct LimitedModelNotice: View {
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.limitedModel(connection) {
            // Identify comes with the banner: an unidentified model's scan reads its Model ID, a conflicting one's reads it again.
            LimitedModelBanner(identify: { model.identifyModel() })
        }
    }
}

/// An identified model whose serial region makes the official app hide a control (#1010; MainActivity's euBanner): the same
/// banner in its own words, "Limited features on EU models", with a × that dismisses it for good on this scooter
/// (EuModelsNote). The "Limited controls on this model" banner wins where both apply (regionLimitedBanner never does then).
struct EuModelsNotice: View {
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if model.euModelsNoteShows(connection) {
            // The × closes it inside Motion.reveal's glide (B row 30): the cards below glide up over CHANGE_MS as the note
            // fades, as Android's, rather than jumping when the page next lays out; at once with Reduce Motion.
            EuModelsBanner(dismiss: { VoltMotion.animate(reduce: reduceMotion, EuModelsBanner.glide) { model.dismissEuModelsNote() } })
                .transition(EuModelsBanner.reveal(reduce: reduceMotion))
        }
    }
}

/// "Limited features on EU models" with the lock icon and its 48 pt × (MainActivity's euBanner: Volt's line icons, the
/// lock 18 pt and the × 16; the accent at 36/255 with a 100/255 outline in Dark, 22/255 and 80/255 in Light; 16 dp corners
/// and 52 dp height).
struct EuModelsBanner: View {
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme

    /// The fill's and the 1 pt outline's accent alpha (Ui.withAlpha's 0-255).
    static func tint(dark: Bool) -> (fill: Double, outline: Double) {
        dark ? (36.0 / 255, 100.0 / 255) : (22.0 / 255, 80.0 / 255)
    }

    /// Motion.CHANGE_MS on STANDARD: the glide, and the fade in.
    static let glide = Animation.timingCurve(0.2, 0, 0, 1, duration: Double(MotionTiming.CHANGE_MS) / 1000)
    /// Motion.EXIT_MS on STANDARD: the fade out.
    static let fadeOut = Animation.timingCurve(0.2, 0, 0, 1, duration: Double(MotionTiming.EXIT_MS) / 1000)

    /// Motion.reveal's fade: in over CHANGE_MS, out over EXIT_MS; at once with Reduce Motion.
    static func reveal(reduce: Bool) -> AnyTransition {
        if reduce { return .identity }
        return .asymmetric(insertion: AnyTransition.opacity.animation(VoltMotion.animation(glide, reduce: reduce)),
                           removal: AnyTransition.opacity.animation(VoltMotion.animation(fadeOut, reduce: reduce)))
    }

    var body: some View {
        let tint = EuModelsBanner.tint(dark: scheme == .dark)
        HStack(spacing: 10) {
            VoltLineIcon(key: "lock", size: 18).foregroundStyle(VoltPalette.text).frame(width: 18, height: 18).accessibilityHidden(true)
            Text(TextCatalog.string("main_controls_eu_models"))
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                VoltLineIcon(key: "close", size: 16).foregroundStyle(VoltPalette.text)
                    .frame(width: 16, height: 16)
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(.voltDisc)
            .accessibilityLabel(TextCatalog.string("main_controls_eu_models_dismiss"))
            .accessibilityIdentifier(EuModelsNote.TAG_DISMISS)
        }
        .padding(.leading, 14).padding(.trailing, 2).padding(.vertical, 2)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.accent.opacity(tint.fill)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(VoltPalette.accent.opacity(tint.outline), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scooter_eu_models")
    }
}

/// "Limited controls on this model" with the lock icon, and its Identify pill (MainActivity's readOnlyBanner:
/// the accent tint and outline, 16 dp corners, 52 dp tall at least, the pill beside the words or under them when narrow).
struct LimitedModelBanner: View {
    let identify: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    #if DEBUG
    /// Tests: how many times a banner came on screen, and how many of them with the Identify pill.
    nonisolated(unsafe) static var appearances = 0
    nonisolated(unsafe) static var withIdentify = 0
    #endif

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                  : AnyLayout(HStackLayout(spacing: 10))
        layout {
            HStack(spacing: 10) {
                Image(systemName: "lock").voltSymbol(16).foregroundStyle(VoltPalette.text).accessibilityHidden(true)
                Text(IdentifyModel.bannerWords)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            if let identify {
                Button(action: identify) {
                    Text(IdentifyModel.pillWords)
                        .font(VoltType.pill.font)
                        .foregroundStyle(VoltPalette.accentText)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(VoltPalette.accent.opacity(0.14)))
                }
                .buttonStyle(.voltPill)
                .accessibilityLabel(IdentifyModel.pillDescription)
                .accessibilityIdentifier("scooter-identify-model")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.accent.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(VoltPalette.accent.opacity(0.35), lineWidth: 1))
        #if DEBUG
        .onAppear {
            LimitedModelBanner.appearances += 1
            if identify != nil { LimitedModelBanner.withIdentify += 1 }
        }
        #endif
    }
}

extension ControlsView {
    /// A card's entry: a control row, or a link to a sub-page.
    enum Item {
        case row(ControlPanel.Row)
        case link(String)
        /// Lights & sound's read-only Headlight row.
        case headlight
        /// Lights & sound's Scooter clock row.
        case clock(ControlPanel.ClockRow)
    }

    /// The page's cards (ControlsPages.cards) with what this model shows: its rows (the top speed card is drawn on its
    /// own above them) and the links to sub-pages that have rows (ControlsPages.linkShown). Empty cards are left out.
    /// Whether Lights & sound draws its Headlight row for this snapshot, as body builds it (search's gate for that row).
    static func drawsHeadlight(_ controls: ControlPanel.Snapshot) -> Bool {
        let snapshot = controls.shown(units: UnitPreferences.unitsDefault)
        let rows = snapshot.sections.filter { $0.page == HubPages.lights }.flatMap(\.rows)
        let shown = Set(snapshot.sections.flatMap { s in s.rows.map(\.key) })
        // The clock row too, as body passes it: where it is the Headlight row's only companion (a real scooter not yet
        // identified), the page still draws the Headlight row (#807 focused round F03).
        return cards(HubPages.lights, rows: rows, shown: shown, clock: snapshot.clock).contains { card in
            card.contains { if case .headlight = $0 { return true } else { return false } }
        }
    }

    static func cards(_ page: String, rows: [ControlPanel.Row], shown: Set<String>, clock: ControlPanel.ClockRow? = nil) -> [[Item]] {
        let byKey = Dictionary(rows.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let links = Set(subPages(page, shown: shown))
        return ControlsPages.cards(ControlsPages.spec(page)).compactMap { ids in
            var items: [Item] = ids.compactMap { id in
                if let target = ControlsPages.linkTarget(id) { return links.contains(target) ? .link(target) : nil }
                // MainActivity: the clock row while the model offers clock_sync; the Headlight row heads Lights' rows.
                if id == ControlsPages.clockSync { return clock.flatMap { $0.offered ? .clock($0) : nil } }
                if id == ControlsPages.headlightInfo { return .headlight }
                guard let row = byKey[id], row.kind != .topSpeed else { return nil }
                return .row(row)
            }
            // The Headlight row only heads a card that has something else in it.
            if items.count == 1, case .headlight = items[0] { items = [] }
            return items.isEmpty ? nil : items
        }
    }

    /// The sub-pages a page links to (ControlsPages' link rows) that have a row on this model (ControlsPages.linkShown).
    static func subPages(_ page: String, shown: Set<String>) -> [String] {
        (ControlsPages.spec(page)?.rows ?? []).compactMap { ControlsPages.linkTarget($0) }
            .filter { AreaRegistry.shared.hasPage($0) && ControlsPages.linkShown($0) { shown.contains($0) } }
    }
}

/// The Security page's Lock bar above its rows (ControlsPages.CONNECT_ABOVE), the same gated lock as Home's.
/// Disconnected, its Connect is the lock bar's (CONNECT_ABOVE), so the banner above has none.
private struct SecurityLockBar: View {
    let connection: ScooterConnection?
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    var body: some View {
        if let connection { Bar(connection: connection, connect: { LastSeenBannerHost.connect(model, router) }) }
        else {
            LockBarView(bar: ControlPanel.Snapshot.empty.lock, connect: { LastSeenBannerHost.connect(model, router) }, connectTitle: L.connect,
                        toggle: { _ in }, cancel: nil)
        }
    }
    private struct Bar: View {
        @ObservedObject var connection: ScooterConnection
        let connect: () -> Void
        var body: some View {
            let bar = connection.controls.lock
            LockBarView(bar: bar, connect: DashboardState(connection).canConnect ? connect : nil, connectTitle: L.connect,
                        toggle: { connection.lock($0) }, cancel: nil)
        }
    }
}

/// Android's red Maximum speed card (UT5 MAX, MainActivity.TopSpeedCard): "Maximum speed · Sport" (naming Sport says the
/// cap is Sport only), the current speed large, and its four official speeds as buttons with 1 to 4 lit bars. A tap ticks
/// and sends at once (no caution on the UT5 MAX); the tapped button's bars turn a spinner once it has waited a second;
/// a refusal says why for a moment; a failure shows on the status line.
private struct TopSpeedCard: View {
    let row: ControlPanel.Row
    let live: Bool
    /// The units setting: Android's card shows whole mph (or km/h) and its unit line; the buttons send km/h.
    let units: String
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ControlsText.speedTitle)
                .font(VoltType.speedTitle.font)
                .foregroundStyle(ink.opacity(220.0 / 255))
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.current.map { DisplayUnits.topSpeedNumber($0, units: units) } ?? L.noReading)
                    .font(VoltType.speedNumber.font)
                    .monospacedDigit()
                if row.current != nil { Text(DisplayUnits.topSpeedUnit(row.current, units: units)).font(VoltType.speedUnit.font) }
            }
            // MainActivity.java:4846: 8 dp above the number, 14 dp below it.
            .padding(.top, 8)
            .padding(.bottom, 14)
            .foregroundStyle(vivid ? .white : VoltPalette.text)
            .accessibilityElement(children: .combine)
            .accessibilityValue(row.lastKnown ? ControlsText.lastKnownValue(row.current.map {
                DisplayUnits.topSpeedNumber($0, units: units) + " " + DisplayUnits.topSpeedUnit($0, units: units)
            } ?? L.noReading) : "")
            let columns = typeSize.isAccessibilitySize ? 2 : 4
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: VoltMetrics.speedChoiceGap), count: columns),
                      spacing: VoltMetrics.speedChoiceGap) {
                ForEach(Array(row.options.enumerated()), id: \.element.id) { index, option in speedButton(option, rank: index + 1) }
            }
            if let note = row.note {
                // MainActivity.java:4859: the status line, 12 sp, 10 dp under the choices.
                Text(note)
                    .font(VoltType.caption.font)
                    .foregroundStyle(ink.opacity(235.0 / 255))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .padding(.horizontal, VoltMetrics.speedCardPaddingHorizontal)
        .padding(.top, VoltMetrics.speedCardPaddingTop)
        .padding(.bottom, VoltMetrics.speedCardPaddingBottom)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(cardFill))
    }

    /// The card's ink: white on the red card, the page's text on the grey one.
    private var ink: Color { vivid ? .white : VoltPalette.text }

    /// TopSpeedCard.choose: the scooter's own speed does nothing; another sends at once and ticks, or says why not.
    private func choose(_ kmh: Int) {
        if row.current == kmh { return }
        let request = connection.change(row.key, to: kmh)
        if let words = ControlPanel.tapWords(request) { model.rides.notify(words) } else { VoltHaptics.tick() }
    }

    /// The red card (white ink) while live; the raised grey with the page's ink when only last known values show.
    private var vivid: Bool { live && !row.lastKnown }

    /// Android's red gradient while live; grey when only last-seen values are known.
    private var cardFill: AnyShapeStyle {
        guard vivid else { return AnyShapeStyle(VoltPalette.raised) }
        let deep = Color(red: 0.72, green: 0.1, blue: 0.13)
        return AnyShapeStyle(LinearGradient(colors: [VoltPalette.accent, deep], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func speedButton(_ option: ControlPanel.Option, rank: Int) -> some View {
        let on = row.current == option.value
        let waiting = row.waiting && row.pendingValue == option.value
        // available: a live value the gate admits, or one only a ride blocks (the tap then says why).
        let available = row.enabled || row.parkedBlocked
        // Android's selected speed: the page's dark in dark mode, its text colour in light, with the other as ink.
        let fill: Color = scheme == .dark ? VoltPalette.background : VoltPalette.text
        let ink: Color = scheme == .dark ? VoltPalette.text : VoltPalette.background
        // Unselected speeds: white on the red card, the page's text on the grey one.
        let plain: Color = vivid ? .white : VoltPalette.text
        // SignalBars: the selected speed's bars in the accent on the red card, else in the button's ink; unlit at 90/255.
        let barColor: Color = on && vivid ? VoltPalette.accent : on ? ink : plain
        return Button { choose(option.value) } label: {
            // MainActivity.java:4852-4854: 18 x 12 dp bars, 6 dp to the 16 sp number, 8 / 10 dp padding, 60 dp tall.
            VStack(spacing: 6) {
                if waiting { ProgressView().controlSize(.mini).tint(barColor).frame(width: 18, height: 12) }
                else { SignalBars(rank: rank, color: barColor).frame(width: 18, height: 12).accessibilityHidden(true) }
                Text(DisplayUnits.topSpeedNumber(option.value, units: units))
                    .font(VoltType.speedChoice.font)
                    .monospacedDigit()
                    .foregroundStyle(on ? ink : plain)
            }
            .padding(.top, 8)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.speedChoiceMinHeight)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.speedChoiceRadius, style: .continuous).fill(on ? fill : Color.black.opacity(0.16)))
            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.speedChoiceRadius, style: .continuous)
                .strokeBorder(on ? plain.opacity(0.6) : plain.opacity(0.25), lineWidth: on ? 2 : 1))
        }
        .buttonStyle(.voltRow)
        .disabled(!available && !on)
        .opacity(available || !vivid ? 1 : 0.6)
        .accessibilityLabel(UnitWords.speedSet(DisplayUnits.topSpeedSpoken(option.value, units: units)))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// MainActivity.SignalBars: four bars 3 dp wide, 2 dp apart, rising to 34%, 58%, 82% and 100% of the height (1 dp
/// corners), lit up to the speed's rank; the rest at 90/255 of the colour.
struct SignalBars: View {
    static let heights: [CGFloat] = [0.34, 0.58, 0.82, 1]
    static let bar: CGFloat = 3, gap: CGFloat = 2
    let rank: Int
    let color: Color

    var body: some View {
        Canvas { context, size in
            var x = (size.width - (4 * SignalBars.bar + 3 * SignalBars.gap)) / 2
            for (i, h) in SignalBars.heights.enumerated() {
                let rect = CGRect(x: x, y: size.height - size.height * h, width: SignalBars.bar, height: size.height * h)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(i < rank ? color : color.opacity(90.0 / 255)))
                x += SignalBars.bar + SignalBars.gap
            }
        }
    }
}

/// SF Symbols standing in for Android's row icons.
enum ControlIcons {
    static func symbol(_ key: String) -> String {
        switch key {
        case "cruise_control": return "gauge.with.dots.needle.50percent"
        case "energy_recovery": return "arrow.triangle.2.circlepath"
        case "traction_control": return "shield"
        case "acceleration", "dual_drive": return "slider.horizontal.3"
        case "parking_assist", "hill_start_assist": return "mountain.2"
        case "hill_descent_control": return "arrow.down.right"
        case "start_speed": return "hare"
        case "speed_limit", "drive_speed_limit", "maximum_speed": return "gauge.with.dots.needle.33percent"
        case "overspeed_control": return "exclamationmark.triangle"
        case "charge_limit": return "battery.75percent"
        case "timed_charging": return "clock"
        case "low_power": return "battery.25percent"
        case "long_range_mode": return "road.lanes"
        case "range_algorithm": return "map"
        case "headlight": return "lightbulb"
        case "auto_sensor": return "sun.max"
        case "turn_sound": return "speaker.wave.2"
        case "prompt_tone": return "bell"
        case "display_units": return "ruler"
        case "lock_expiry": return "timer"
        default: return key.contains("light") || key.contains("color") || key.contains("pattern") ? "lightbulb.led" : "slider.horizontal.3"
        }
    }
}
