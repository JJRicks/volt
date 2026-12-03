// Look A, "Volt": close to the Android app's Home (its tiles, colours, Saira type and spacing; references in the
// 2.0.7 dashboard validation renders). Readings dim while the scooter isn't live, as Android's do.

import SwiftUI
import VoltKit

struct VoltDashboard: View {
    let state: DashboardState
    let retry: () -> Void
    let exitSimulation: () -> Void
    /// Lock (true) or unlock (false), through ScooterConnection.lock.
    var lock: (Bool) -> Void = { _ in }
    var switchChargeTime: () -> Void = {}
    /// The lock card's Cancel while connecting (Android's busy connection action).
    var cancel: (() -> Void)? = nil
    /// Closes the held note (a refused key's), which stays through the automatic reconnect until then.
    var dismissNote: () -> Void = {}
    /// Home's header (CleanHomeScreen): the name switches scooter (My scooters), the gear opens Settings.
    var openScooters: (() -> Void)? = nil
    var openSettings: (() -> Void)? = nil
    /// Clean Home's four quick actions (CleanHomeQuick), built over the connection.
    var quickActions: AnyView? = nil
    /// The connection the status line's details describe (MainActivity.showConnectionDetails), and Allow Bluetooth.
    var connection: ScooterConnection? = nil
    var allowBluetooth: () -> Void = {}
    /// Widgets Home (Settings › Home style): the scooter's dashboard in place of Clean's top area, lock bar, quick actions
    /// and subjects, with the header's Ride button and the subjects' dock (Views/Widgets). Nil is Clean Home.
    var widgets: DashboardConfig? = nil
    var widgetActions = WidgetActions()
    var openRide: (() -> Void)? = nil
    @State private var showingDetails = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var model: AppModel
    @AppStorage(PrefsRegistry.App.homeMomentRecording.name) private var recordingMomentOn = true
    @AppStorage(PrefsRegistry.App.homeMomentCharging.name) private var chargingMomentOn = true
    /// The top area's height (the charging view's, which sets it) and the battery card's content width: the photo's
    /// measures (ParkedCardFit, TopArea.parkedPhotoDp).
    @State private var areaHeight: CGFloat = 0
    @State private var cardWidth: CGFloat = 0
    /// The battery card's top row (the percentage and range line) and the whole card, for the photo's height
    /// (TopArea.parkedPhotoHeight): the words' height at least, growing into the area's spare height up to its side.
    @State private var rowHeight: CGFloat = 0
    @State private var showingCarry = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tileHeight: CGFloat = 0
    @State private var photoShownHeight: CGFloat = 0

    static let lockBarID = "lock-bar"
    private var columns: Int { typeSize.isAccessibilitySize ? 1 : typeSize >= .xxLarge ? 2 : 3 }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                if state.isSimulated { SimulationBanner(exit: exitSimulation) }
                header
                if state.busy || state.stoppedReason != nil || state.bluetooth != nil { statusTile }
                if let note = state.heldNote { noteTile(note) }
                if let widgets, let connection {
                    // Widgets' charging view sits above the grid while charging (DashboardScreen's ChargingHero.refresh).
                    if let charging = state.charging {
                        ChargingHero(display: charging, preferred: state.chargeTimePreferred, switchTime: switchChargeTime)
                    }
                    WidgetsGrid(config: widgets, state: state, connection: connection, actions: widgetActions)
                        .padding(.top, 12 - VoltMetrics.cardGap)
                } else {
                    topArea
                    LockBarView(bar: state.controls.lock, connect: state.canConnect ? retry : nil, connectTitle: state.connectTitle, toggle: lock,
                                cancel: state.busy && !state.isSimulated ? cancel : nil, compact: true)
                        .id(VoltDashboard.lockBarID)
                        .padding(.top, 12 - VoltMetrics.cardGap)
                    if let quickActions { quickActions.padding(.top, 12 - VoltMetrics.cardGap) }
                    CleanSubjectsList().padding(.top, 16 - VoltMetrics.cardGap).id("home-subjects")
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.bottom, 24)
            #if DEBUG
            .onAppear {
                // Renders of the lock bar (and of the Bluetooth states' lock card with -voltScrollLock YES): bring it on screen
                // once the readings (and the charging view above it) are in.
                // Renders of Home's subjects (a check due: Service's dot) bring the list's foot on screen.
                // The connection details over Home (renders).
                if RenderSetup.current?.screen == "home-odometer-carry-sheet" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { showingCarry = true }
                }
                if RenderSetup.current?.screen == "home-connection" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { showingDetails = true }
                }
                if let screen = RenderSetup.current?.screen, screen.hasPrefix("widgets-all@") {
                    let type = String(screen.dropFirst("widgets-all@".count))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { proxy.scrollTo("widget-type-" + type, anchor: UnitPoint(x: 0.5, y: 0.08)) }
                }
                if RenderSetup.current?.screen == "home-due" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { proxy.scrollTo("home-subjects", anchor: .bottom) }
                }
                if let screen = RenderSetup.current?.screen,
                   screen.hasPrefix("lock-") || (screen.hasPrefix("bluetooth-") && UserDefaults.standard.bool(forKey: "voltScrollLock")) {
                    for delay in [1.5, 3.0, 5.0, 7.5, 8.6] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { proxy.scrollTo(VoltDashboard.lockBarID, anchor: .center) }
                    }
                }
            }
            #endif
        }
        #if DEBUG
        // Renders only (-voltScroll charging | charging-tiles): scroll the charging view into sight at large text.
        .onChange(of: state.charging != nil, initial: true) { _, charging in
            guard charging, let anchor = UserDefaults.standard.string(forKey: "voltScroll"), !anchor.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo(anchor, anchor: .top) }
        }
        #endif
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if widgets != nil { WidgetsDock() } }
        .background(VoltPalette.background.ignoresSafeArea())
        // Clean Home has no bar: its own header (status line, name, Settings) is the top of the page.
        .toolbar(.hidden, for: .navigationBar)
    }

    /// Clean Home's top area (CleanHomeScreen's top): the battery card, or the charging view while charging, in one
    /// height for both (the taller of the two, the charging view sized by a stand-in while hidden), so the Lock bar and
    /// everything under it never move when charging starts or ends.
    private var topArea: some View {
        // Observes the ride controller itself, so a recovered recording reaches the top area as it starts.
        RidesObserver(rides: model.rides) { recording in
            topArea(recording: recording)
        }
        .id("charging") // renders: -voltScroll charging
    }

    private func topArea(recording: Bool) -> some View {
        // HomeMoment.choose: charging first (while its switch is on), then the ride being recorded, else the battery card.
        let moment = HomeMoment.choose(chargingOn: chargingMomentOn, charging: state.charging != nil, recordingOn: recordingMomentOn,
                                       rideOn: false, recording: recording, lastRideId: nil, lastRideEndWall: 0, dismissedId: nil, now: 0)
        let charging: ChargingDisplay? = moment == .charging ? state.charging : nil
        return ZStack(alignment: .top) {
            batteryTile
                .opacity(moment == .parked ? 1 : 0)
                .accessibilityHidden(moment != .parked)
            if moment == .recording { HomeRecordingMoment() }
            ChargingHero(display: charging ?? .layoutStandIn(), preferred: state.chargeTimePreferred, switchTime: switchChargeTime)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { areaHeight = $0 }
                .opacity(charging == nil ? 0 : 1)
                .allowsHitTesting(charging != nil)
                .accessibilityHidden(charging == nil)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            // A tap opens the connection's details (Android's status line is a button).
            Button { showingDetails = connection != nil } label: {
                HomeStatusText(state: state).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showingDetails) {
                if let connection { ConnectionDetailsSheet(connection: connection, connect: retry, allowBluetooth: allowBluetooth) }
            }
            HStack(alignment: .center, spacing: 8) {
                if let openScooters {
                    Button(action: openScooters) { name.frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight, alignment: .leading).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L.switchScooterDescription(state.title))
                } else {
                    name.frame(maxWidth: .infinity, alignment: .leading)
                }
                // Widgets Home's header has the Ride button (DashboardScreen's header ride pill); at the largest text sizes
                // it takes its own line under the name, so a long name never breaks inside a word.
                if widgets != nil, let openRide, !typeSize.isAccessibilitySize { WidgetsRideButton(action: openRide) }
                // Android's search button sits before the gear; the iPhone has no Search page yet (nav-STATE.md).
                if let openSettings {
                    Button(action: openSettings) {
                        // A fixed-size icon in its 48 pt target, as Android's header buttons (they don't grow with text).
                        Image(systemName: "gearshape")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(VoltPalette.text)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(VoltPalette.surface))
                            .frame(width: 48, height: 48)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L.settings)
                }
            }
            if widgets != nil, let openRide, typeSize.isAccessibilitySize { WidgetsRideButton(action: openRide).padding(.top, 6) }
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    private var name: some View {
        Text(state.title)
            .font(VoltType.homeName.font)
            .foregroundStyle(VoltPalette.text)
            .accessibilityAddTraits(.isHeader)
    }

    private var statusTile: some View {
        VoltTile {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    if state.busy { ProgressView() }
                    Text(state.stoppedReason ?? state.bluetoothReason ?? state.status)
                        .font(VoltType.cardHeading.font)
                        .foregroundStyle(state.stoppedReason == nil && state.bluetooth == nil ? VoltPalette.text : VoltPalette.accentText)
                }
                if state.stoppedReason != nil {
                    Button(action: retry) {
                        Text(L.tryAgain)
                            .font(VoltType.button.font)
                            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal).padding(.vertical, VoltMetrics.buttonPaddingVertical)
                            .frame(minHeight: VoltMetrics.minTap)
                            .background(Capsule().fill(VoltPalette.accent))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    private func noteTile(_ note: String) -> some View {
        VoltTile {
            VStack(alignment: .leading, spacing: 10) {
                Text(note)
                    .font(VoltType.cardHeading.font)
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: dismissNote) {
                    Text(L.dismiss)
                        .font(VoltType.button.font)
                        .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal).padding(.vertical, VoltMetrics.buttonPaddingVertical)
                        .background(Capsule().fill(VoltPalette.raised))
                        .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
                        .foregroundStyle(VoltPalette.text)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var batteryTile: some View {
        VoltTile {
            // DashboardScreen.OverviewCard (:5108-5150): caption, percentage and range line stacked, the 8 dp bar 12 dp
            // under them, the readings 12 dp under the bar.
            VStack(alignment: .leading, spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        batteryLabel
                        Spacer()
                        chargingPill
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        batteryLabel
                        chargingPill
                    }
                }
                HStack(alignment: .center, spacing: CGFloat(ParkedCardFit.photoGapDp)) {
                    VStack(alignment: .leading, spacing: 0) {
                        percentAndRange
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = $0 }
                    parkedPhoto
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
                ChargeBar(fraction: Double(state.r.batteryPercent ?? 0) / 100, charging: state.r.charging == true)
                    .padding(.top, VoltMetrics.batteryBarAbove)
                // The two overview readings (Settings › Home style; Odometer and Drive mode unless changed).
                let keys = model.homeReadingKeys()
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(keys, id: \.self) { readingCell($0).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(keys, id: \.self) { readingCell($0) }
                    }
                }
                .padding(.top, VoltMetrics.batteryBarAbove)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tileHeight = $0 }
    }

    /// The percentage and the range line, left of the photo (the battery card's top row).
    @ViewBuilder private var percentAndRange: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(state.batteryText)
                .font(VoltType.heroPercent.font)
                .monospacedDigit()
                // Saira's line box is tall: pull the hero's empty space in a little.
                .padding(.vertical, -6)
            if state.r.batteryPercent != nil {
                Text("%").font(VoltType.heroPercentSign.font)
            }
        }
        .foregroundStyle(state.r.batteryLive ? VoltPalette.text : VoltPalette.muted)
        .minimumScaleFactor(0.6)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityValue(L.staleAccessibility(live: state.r.batteryLive, hasValue: state.r.batteryPercent != nil))
        if let line = state.rangeLine {
            // The range estimate ages by its own rule too: a stale one is fainter and read as last known.
            Text(line)
                .font(VoltType.rangeLine.font)
                .foregroundStyle(state.r.range.live ? VoltPalette.muted : VoltPalette.stale(drawing: VoltType.rangeLine, at: typeSize))
                .accessibilityValue(state.r.range.live ? "" : L.lastKnown)
        }
    }

    /// The model's photo right of the words (TopArea.parkedPhotoDp: 144 pt on the 344 dp phone, growing with the card,
    /// while the words keep their room); nothing for a model without one, or where there's no room.
    @ViewBuilder private var parkedPhoto: some View {
        let d = model.homeDescriptor
        if let image = ParkedPhoto.image(for: d), cardWidth > 0 {
            let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
            let scale: CGFloat = UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traits) * VoltTextScale.factor(for: .body)
            let card: Float = areaHeight > 0 ? Float(areaHeight - 2 * VoltMetrics.cardPadding) : ParkedCardFit.baseHeightDp
            let words: Float = state.rangeLine.map { VoltDashboard.width(of: $0, VoltType.rangeLine) } ?? 0
            let side = ParkedCardFit.photoSideDp(contentDp: Float(cardWidth), cardDp: card, textScale: Float(scale), textGrowth: 1, wordsDp: words)
            if side > 0 {
                // TopArea.parkedPhotoHeight: the row's height at least, growing into what the top area (the charging
                // view's height) has spare beyond the card without that growth, up to the side; never taller.
                let row = Int(rowHeight.rounded())
                let grown = max(0, photoShownHeight - rowHeight)
                let spare = areaHeight > 0 && tileHeight > 0 ? Int((areaHeight - (tileHeight - grown)).rounded(.down)) : 0
                let height = ParkedCardFit.photoHeight(row: row, spare: spare, side: side)
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: CGFloat(side), height: CGFloat(height))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { photoShownHeight = $0 }
                    .accessibilityHidden(true)
            }
        }
    }

    /// VoiceOver's words for a carried odometer: both units when both are drawn (ValueText.joined), with the
    /// carry-over's spoken cue until it's been opened.
    static func carriedOdometerSpoken(_ value: ValueText, cue: Bool) -> String {
        let reading = L.odometer + ", " + value.joined
        return cue ? TextCatalog.string("dashboard_odometer_carry_spoken", reading) : reading
    }

    /// A line's width (pt) at a type spec's current size.
    static func width(of text: String, _ spec: VoltTypeSpec) -> Float {
        let size: CGFloat = UIFontMetrics(forTextStyle: .body).scaledValue(for: spec.size * VoltTextScale.factor(for: spec.style))
        let font = UIFont(name: spec.weight.rawValue, size: size) ?? .systemFont(ofSize: size)
        return Float(ceil((text as NSString).size(withAttributes: [.font: font]).width))
    }

    /// One overview reading: Odometer and Drive mode as before; any other as Data's readings show it (MoreReadingsView).
    /// A battery-card reading; the odometer, while anything is carried over from before a reset, opens the
    /// explanation on a tap and, until opened once, has the orange cue (DashboardScreen.markOdometer).
    @ViewBuilder private func readingCell(_ key: String) -> some View {
        let pair = reading(key)
        if key == HomeReadings.odometer, let record = model.odometerRecord, record.carriedKm > 0 {
            let moving = state.r.speed.live && (state.r.speed.raw ?? 0) > 0
            let style = OdometerAttention.style(unacknowledged: record.unacknowledged, opens: true, motion: !reduceMotion, riding: false, moving: moving)
            Button { showingCarry = true } label: {
                Pair(label: pair.label, value: pair.value, accent: pair.accent, cue: style)
                    .frame(minHeight: 48, alignment: .topLeading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(VoltDashboard.carriedOdometerSpoken(pair.value, cue: style != .NONE)))
            .sheet(isPresented: $showingCarry) { OdometerCarrySheet() }
        } else {
            pair
        }
    }

    private func reading(_ key: String) -> Pair {
        if key == HomeReadings.odometer { return Pair(label: L.odometer, value: ValueText(state.r.odometer)) }
        if key == HomeReadings.driveMode { return Pair(label: L.driveMode, value: modeValue, accent: true) }
        let readings = connection?.readings
        let metric = readings?.groups.lazy.flatMap(\.metrics).first { $0.key == key }
        guard let metric, let readings else { return Pair(label: HomeStylePage.name(key), value: ValueText(text: L.noReading, live: false)) }
        let text = VoltDashboard.readingValue(metric, signed: readings.currentSigned)
        return Pair(label: VoltDashboard.readingLabel(metric, signed: readings.currentSigned),
                    value: ValueText(text: text, live: readings.liveKeys.contains(key)))
    }

    /// A reading's name and value as Data's readings show them (MoreReadingsView's ReadingsList.label and .value):
    /// a direction-less current or power says so and shows its magnitude; units from the unit settings.
    static func readingLabel(_ m: Metric, signed: Bool) -> String {
        guard !signed, m.key == "current_a" || m.key == "power_w" else { return ScooterReadingLabels.label(m.key, fallback: m.label) }
        return (m.key == "current_a" ? L.current : L.power) + " (" + L.directionUnknown + ")"
    }

    static func readingValue(_ m: Metric, signed: Bool) -> String {
        var raw: String? = m.value
        if !signed, m.key == "current_a" || m.key == "power_w", let v = m.value, v.hasPrefix("-") { raw = String(v.dropFirst()) }
        return ReadingText.liveStats(key: m.key, value: raw ?? L.noReading, number: m.numericValue, units: UnitPreferences.units(),
                                     temperature: UnitPreferences.temperature()) ?? L.noReading
    }

    private var modeValue: ValueText { ValueText(text: state.r.driveMode ?? L.noReading, live: state.r.driveModeLive) }

    private var batteryLabel: some View {
        Text(L.battery)
            .font(VoltType.cardCaption.font)
            .foregroundStyle(VoltPalette.muted)
            .fixedSize()
    }

    @ViewBuilder private var chargingPill: some View {
        if state.r.charging == true {
            Label(L.charging, systemImage: "bolt.fill")
                .font(VoltType.chargePill.font)
                .fixedSize()
                .padding(.leading, VoltMetrics.chargePillPaddingStart).padding(.trailing, VoltMetrics.chargePillPaddingEnd)
                .padding(.vertical, VoltMetrics.chargePillPaddingVertical)
                .background(Capsule().fill(VoltPalette.accent.opacity(0.14)))
                .foregroundStyle(VoltPalette.accentText)
        }
    }

}

/// Redraws its content whenever the ride controller changes (a recording started, stopped or recovered).
private struct RidesObserver<Content: View>: View {
    @ObservedObject var rides: RideController
    @ViewBuilder let content: (Bool) -> Content
    var body: some View { content(rides.recording) }
}

struct VoltTile<Content: View>: View {
    var padding: CGFloat = VoltMetrics.cardPadding
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
    }
}

private struct Pair: View {
    let label: String
    let value: ValueText
    var accent = false
    /// The odometer carry-over's cue (OdometerSonar): just past the number's end, level with the top of its digits.
    var cue: OdometerAttention.Style = .NONE
    @ScaledMetric(relativeTo: .title3) private var capHeight: CGFloat = 15

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(VoltType.readingLabel.font)
                .foregroundStyle(VoltPalette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value.number).font(VoltType.readingValue.font).monospacedDigit()
                if !value.unit.isEmpty { Text(value.unit).font(VoltType.unit(of: VoltType.readingValue).font) }
                if cue != .NONE {
                    // Just past the number's end, its top level with the digits' top (cap height above the baseline).
                    OdometerCarryDot(ringing: cue == .SONAR)
                        .alignmentGuide(.firstTextBaseline) { $0[.top] + capHeight }
                        .padding(.leading, 1)
                }
            }
            .foregroundStyle(!value.live ? VoltPalette.muted
                             : accent && value.number != L.noReading ? VoltPalette.accentText : VoltPalette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)

            // Both units: the metric reading on its own line under the imperial one, its unit small too.
            if let second = value.secondary {
                SecondaryReading(value: second, size: VoltType.secondaryReading.size, unitSize: VoltType.unit(of: VoltType.secondaryReading).size)
                    .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(value.accessibilityValue ?? "")
    }
}

/// With both units, the metric reading under the imperial one: its number, and its unit drawn small.
private struct SecondaryReading: View {
    let value: ShownValue
    let size: CGFloat
    let unitSize: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            // Through VoltTypeSpec, so Volt's own text size reaches the second line as it does the first.
            Text(value.number).font(VoltTypeSpec(.bold, size, .title3).font).monospacedDigit()
            if !value.unit.isEmpty { Text(value.unit).font(VoltTypeSpec(.semibold, unitSize, .caption).font) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

private struct SmallTile: View {
    @ScaledMetric(relativeTo: .subheadline) private var iconHeight: CGFloat = VoltMetrics.tileIcon
    let symbol: String
    let label: String
    let value: ValueText
    /// A small line under the value (current and power: "direction unknown").
    var note: String? = nil
    /// A word (Charging), not a number with a unit.
    var isText = false

    var body: some View {
        // DashboardScreen.ReadingTiles (:5486-5540): an 18 dp icon, the name 6 dp under it, the value 2 dp under that.
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: symbol)
                .voltSymbol(VoltMetrics.tileIcon, relativeTo: .subheadline)
                .foregroundStyle(VoltPalette.accentText)
                .frame(height: iconHeight, alignment: .leading)
                .padding(.bottom, VoltMetrics.tileIconGap - 2)
                .accessibilityHidden(true)
            Text(label)
                .font(VoltType.readingLabel.font)
                .foregroundStyle(VoltPalette.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if isText {
                Text(value.number)
                    .font(VoltType.tileWord.font)
                    .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value.number).font(VoltType.tileValue.font).monospacedDigit()
                    Text(value.unit).font(VoltType.unit(of: VoltType.tileValue).font)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                // Both units: imperial, then metric on a second line, each with its unit small (never cut to one line).
                if let second = value.secondary {
                    SecondaryReading(value: second, size: VoltType.secondaryTileReading.size,
                                     unitSize: VoltType.unit(of: VoltType.secondaryTileReading).size)
                        .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                }
            }
            if let note {
                Text(note)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, VoltMetrics.tilePaddingHorizontal)
        .padding(.vertical, VoltMetrics.tilePaddingVertical)
        .frame(maxWidth: .infinity, minHeight: 0, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.tileRadius, style: .continuous).fill(VoltPalette.surface))
        .accessibilityElement(children: .combine)
        .accessibilityValue(value.accessibilityValue ?? "")
    }
}

private struct ChargeBar: View {
    let fraction: Double
    let charging: Bool

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(VoltPalette.track)
                Capsule().fill(VoltPalette.accent)
                    .frame(width: max(0, min(1, fraction)) * g.size.width)
            }
        }
        .frame(height: VoltMetrics.batteryBar)
        .accessibilityHidden(true)
    }
}
