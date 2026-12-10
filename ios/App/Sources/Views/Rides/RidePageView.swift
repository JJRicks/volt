// Android's Ride page (RidesScreen in SUMMARY mode, hung off Home as HubPages.RIDE): the live recording card while a
// ride records, the Record ride tile (RideRecordTile), Connect to record while the scooter isn't ready, the totals
// (RideTotalsView), and the three most recent rides, with Android's placeholder rows while they load.
//
// Ride backups opens Back up & restore with Rides chosen (BackupFlow).

import SwiftUI
import VoltKit

struct RidePageView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        RidePageContent(rides: model.rides, connection: model.connection)
    }
}

struct RidePageContent: View {
    /// What comes and goes on the Ride page through Motion.reveal (RidesScreen :372-373): the live card while a ride
    /// records, Connect to record while the link is down and nothing records.
    static func reveals(active: Bool, connect: Bool) -> [Bool] { [active, connect] }

    @ObservedObject var rides: RideController
    var connection: ScooterConnection?
    @EnvironmentObject private var model: AppModel
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    var body: some View {
        if let connection {
            WatchedConnection(connection: connection) { page }
        } else {
            page
        }
    }
}

extension RidePageContent {
    /// RidesScreen.tapRecordTile: start. In the simulation that's a simulated ride (iPhone-only: Android's tile leaves the
    /// simulation), so App Review sees the ride's background location without a scooter.
    static func recordTapped(_ model: AppModel) {
        // With GPS route on and location never asked, the rider's tap asks first, so the ride starts with its route.
        let rides = model.rides
        rides.startFromTap { _ in
            if rides.recording { model.notices.askFromTap(); model.notices.live?.riderStartedRecording() } // the prompt, the Live Activity
        }
    }

    /// recordingNotes' Save: written only while the same ride records; else "Ride ended · notes not saved", or the
    /// failure.
    static func saveNotes(_ rides: RideController, _ ride: RideStore.Summary, _ text: String) {
        rides.saveNotes(text, for: ride.id) { result in
            switch result {
            case .saved: break
            case .ended: rides.notify(L.rideNotesNotSaved)
            case .failed: rides.notify(L.rideNotesFailed)
            }
        }
    }

    /// The link's facts and the phone's save as values, so the page body redraws when they change: the save's end
    /// publishes AppModel alone, which the body doesn't watch (#885 r1 F03).
    private var page: some View {
        let f = model.rideFacts()
        return RidePageBody(rides: rides, units: units, model: model, ready: f.ready, simulating: f.simulating, linkUp: f.link.connected,
                            saving: model.phone.isSaving)
    }
}

/// Redraws its content on every change of the connection, so the tile and Connect to record follow the link.
struct WatchedConnection<Content: View>: View {
    @ObservedObject var connection: ScooterConnection
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

private struct RidePageBody: View {
    @ObservedObject var rides: RideController
    let units: String
    let model: AppModel
    let ready: Bool
    let simulating: Bool
    let linkUp: Bool
    /// The last ride's phone files are still being written (PhoneSensors.isSaving, read by the parent).
    let saving: Bool
    @State private var notesFor: NotesTarget?

    var body: some View {
        VoltPage(title: L.ridePage, page: HubPages.ride) {
            if let active = rides.active {
                LiveRideCard(ride: active, latest: rides.latestPoint, trend: rides.liveTrend, error: L.ridePaused(rides.pause, full: true) ?? rides.recordingError, units: units,
                             disconnected: !linkUp, phone: model.phone, end: { rides.stop() },
                             reconnect: { if let id = model.activeScooter?.id { model.connect(id) } },
                             openNotes: { ride in notesFor = NotesTarget(ride: ride) })
                    .voltRevealed()
            }
            // The two equal tiles, 8 dp apart, as tall as the taller one.
            HStack(alignment: .top, spacing: 8) {
                RidingModeTile()
                RecordTile(look: RideRecordLook.of(recording: rides.recording, saving: saving),
                           storage: rides.storageReady, ready: ready, tap: tapRecord)
            }
            .fixedSize(horizontal: false, vertical: true)
            if !ready && !rides.recording {
                Button(L.rideConnectToRecord) { if let id = model.activeScooter?.id { model.connect(id) } }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .voltRevealed()
            }
            // RideTotalsView: gone until the rides are read, and while there are no saved rides.
            if rides.history == .loaded && !rides.homeRides.isEmpty { RideTotalsTiles(totals: rides.totals(), units: units) }
            RecentRidesSection(rides: rides, units: units)
            // HubPages.RIDE's two settings links (Recording settings, Riding mode), and RidesScreen's Ride backups (its
            // one home, the Ride page: Back up & restore with Rides chosen).
            SettingsGroup {
                SettingsLinkRow(title: L.recordingSettings, route: .recording)
                    .accessibilityIdentifier("ride-recording-settings")
                SettingsDivider()
                SettingsLinkRow(title: TextCatalog.string("hub_page_ride_riding"), route: .ridingSettings)
                    .accessibilityIdentifier("ride-riding-settings")
                SettingsDivider()
                SettingsActionRow(title: L.ridesBackups, identifier: "ride-backups-menu") { AppSession.current?.askBackup(preselect: "rides") }
                    .searchAnchor(HubSearchTables.settingRideBackups)
            }
        }
        // RidesScreen.refresh (:368-373): the live card and Connect fade in and out while the page glides (C11).
        .voltReveals(RidePageContent.reveals(active: rides.active != nil, connect: !ready && !rides.recording))
        .navigationTitle("")
        .onAppear { rides.open() }
        // On the page, not the card: a ride that ends while the sheet is open (a charger plugged in) keeps the draft, and
        // Save then says "Ride ended · notes not saved", as Android's dialog does.
        .sheet(item: $notesFor) { target in
            RideNotesSheet(ride: target.ride) { text in RidePageContent.saveNotes(rides, target.ride, text) }
        }
    }

    private func tapRecord() { RidePageContent.recordTapped(model) }
}

/// A Record tile's name on the narrow label ladder (RideRecordTile.rung): each rung on one line, longest first; then the
/// first rung whose every word fits, wrapped between words, never inside one (its widest word measured in the font,
/// WholeWordWrap); then the glyph alone (the tile's spoken label keeps the words) (#885 r1 F04: German's
/// "Telefonsensoren" is wider than the tile at 140% on a 344 pt phone). wrapsFirst (RidesScreen.recordWraps): the
/// one-line stage is skipped, so "Simulating · Exit" wraps before the dot rather than shortening to "Simulating".
struct RideTileNames: View {
    let names: [String]
    let ink: Color
    var wrapsFirst = false

    /// RideRecordTile.dotsLead: the space after each " · " no longer breaks, so a narrow tile wraps before the dot
    /// ("Simulating" / "· Exit") and never leaves it at a line's end. Text without the dot is unchanged.
    static func dotsLead(_ name: String) -> String { name.replacingOccurrences(of: " \u{00B7} ", with: " \u{00B7}\u{00A0}") }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !wrapsFirst {
                ForEach(names, id: \.self) { name in
                    Text(name).font(VoltType.rideTileName.font).foregroundStyle(ink).lineLimit(1)
                }
            }
            ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                WholeWordWrap(text: name).font(VoltType.rideTileName.font).foregroundStyle(ink)
            }
            Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }
}

/// RideRecordTile.Look.
enum RideRecordLook: Equatable {
    case start, saving, recording
    /// RideRecordTile.look: a recording ride, then the last ride's phone files still saving. The simulation's tile is
    /// Record ride (iPhone-only: Android's reads Simulating · Exit).
    static func of(recording: Bool, saving: Bool = false) -> RideRecordLook {
        recording ? .recording : saving ? .saving : .start
    }
    /// RideRecordTile.taps.
    func taps(storage: Bool, ready: Bool) -> Bool {
        switch self { case .start: return storage && ready; case .saving, .recording: return false }
    }
    /// RideRecordTile.dim: saving, and a start that can't happen yet.
    func dim(storage: Bool, ready: Bool) -> Bool { self == .saving || (self == .start && !(storage && ready)) }
}

/// The Record ride tile (RidesScreen.rideTile on the surface): its record glyph in the accent and its name ("Record
/// ride", "Recording", "Simulating · Exit"), both dim while a start can't happen; a tap starts a ride or leaves the
/// simulation, as the Start recording button did.
struct RecordTile: View {
    let look: RideRecordLook
    let storage: Bool
    let ready: Bool
    let tap: () -> Void
    #if DEBUG
    /// Tests: the look of each draw (#885 r1 F03).
    nonisolated(unsafe) static var drawn: ((RideRecordLook) -> Void)?
    #endif

    var body: some View {
        #if DEBUG
        let _ = RecordTile.drawn?(look)
        #endif
        let dim = look.dim(storage: storage, ready: ready)
        let ink: Color = dim ? RidingColors.dim : VoltPalette.text
        Button(action: { if look.taps(storage: storage, ready: ready) { tap() } }) {
            RideTile(glyph: "record", glyphColor: dim ? ink : VoltPalette.accent, fill: VoltPalette.surface) {
                // RidesScreen.recordWraps: every look but Record ride and Recording wraps its full name first.
                RideTileNames(names: names, ink: ink, wrapsFirst: look != .start && look != .recording)
            }
        }
        // RidesScreen.rideTile on the surface: the accent ripple at 30/255 in RideTile's 18 pt corners, and the 98% press.
        .buttonStyle(.voltTile(radius: 18))
        // Recording is a state, not unavailable: only a start that can't happen yet is drawn dim (RideRecordTile.dim).
        .allowsHitTesting(look.taps(storage: storage, ready: ready))
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("ride-record")
    }

    /// RidesScreen.recordRungs: longest first.
    private var names: [String] {
        switch look {
        case .start: return [L.recordRide, L.recordRideShort]
        // The riding screen's abbreviation ("Rec.", "REC"), not its reading name (RidingScreen.recordingRungs()[1]).
        case .recording: return [L.rideRecordingState, RidingShownFormat.recordingRungs()[1]]
        case .saving: return [L.ridesSavingSensors]
        }
    }
    private var spoken: String {
        switch look {
        case .start: return L.recordRide
        case .recording: return L.rideRecordingState
        case .saving: return L.ridesSavingSensors
        }
    }
}

/// Android's secondary button (Ui.secondaryButton, Ui.java:272-277): raised fill with the 1 dp outline
/// (`shape(raised, 14, outline)`, D7), the text colour, dim while disabled.
struct VoltSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(enabled ? VoltPalette.text : VoltPalette.muted)
            .voltSecondaryButtonFrame()
            .voltPress(configuration.isPressed, tint: VoltPress.secondaryTint)
    }
}

extension View {
    /// Ui.secondaryButton's frame: the raised fill and the 1 dp outline, in the button's 14 pt corners.
    func voltSecondaryButtonFrame() -> some View {
        background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                .strokeBorder(VoltPalette.outline, lineWidth: 1))
    }
}

/// Android's orange (Ui.orange, #A8650F / #E8A23A): a gap, a lost link, energy below the coverage per-distance figures need.
enum RideColors {
    /// Ui.blue: the Saved automatically pill.
    static let blue = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x8FC2FF) : UIColor(hex: 0x2F6DB5) })
    static let orange = RidingColors.orange
}

// MARK: the live card

/// The live recording card (RidesScreen's activeCard): the recording dot and "Recording · name" in the danger colour, the
/// time, distance, power now, energy and the battery's change (with its battery glyph), the phone-sensor icons, the gap
/// and recovered chips and the coverage, the error line, the live chart, Reconnect, and Notes beside End.
struct LiveRideCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let ride: RideStore.Summary
    let latest: RideStore.Point?

    /// The newest sample's power is shown while that sample is within 5 s of now either way; a sample time that would
    /// overflow the difference is never fresh (#867 r1).
    /// What comes and goes in the live card through Motion.reveal (RidesScreen :587-595), the live numbers and chart
    /// changing in place: the gaps and recovered chips, the error line, and Reconnect with Disconnected.
    static func reveals(gaps: Bool, recovered: Bool, error: Bool, disconnected: Bool) -> [Bool] {
        [gaps, recovered, error, disconnected]
    }

    static func powerFresh(power: Double?, wallMs: Int64, nowWall: Int64) -> Bool {
        guard power != nil else { return false }
        let age = nowWall.subtractingReportingOverflow(wallMs)
        return !age.overflow && age.partialValue.magnitude <= 5000
    }
    var trend: [RideStore.Point] = []
    let error: String?
    let units: String
    let disconnected: Bool
    var phone: PhoneSensors?
    let end: () -> Void
    let reconnect: () -> Void
    var openNotes: (RideStore.Summary) -> Void = { _ in }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            card(nowWall: Int64(context.date.timeIntervalSince1970 * 1000))
        }
    }

    private func card(nowWall: Int64) -> some View {
        let name = ride.label.isEmpty ? L.rideDefaultName : ride.label
        let elapsed = max(ride.elapsedMs, AppModel.elapsedMs(now: nowWall, start: ride.startWallMs, recorded: ride.elapsedMs))
        let distance = ride.distanceKm.map { RideText.distance($0, units: units) }
        let fresh = LiveRideCard.powerFresh(power: latest?.powerW, wallMs: latest?.wallMs ?? 0, nowWall: nowWall)
        let percent = L.percentText(String(Int((ride.electricalCoverage * 100).rounded())))
        let title = error == nil ? L.rideLiveTitle(name) : L.rideLiveTitleAttention(name)
        let clock = Text(RideFormat.clock(elapsed))
            .font(VoltType.liveClock.font).foregroundStyle(VoltPalette.text).monospacedDigit()
            .accessibilityLabel(L.rideElapsedSpoken(RideFormat.duration(elapsed)))
        let large = typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 0) {
            if large {
                // The largest text: the title gets the card's width (never cut mid-word), the time under it.
                LiveTitle(title: title, disconnected: disconnected, wraps: true)
                clock.padding(.top, 10)
            } else {
                HStack(alignment: .center, spacing: 0) {
                    LiveTitle(title: title, disconnected: disconnected, wraps: false)
                    Spacer(minLength: 10)
                    clock
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: large ? 2 : 4),
                      alignment: .leading, spacing: 10) {
                stat(distance.map { RideFormat.numberAndRest($0.text).0 } ?? L.noReading,
                     distance.map { RideFormat.numberAndRest($0.text).1 } ?? RideFormat.distanceUnit(units))
                stat(fresh ? Fmt.decimal(.us, latest!.powerW!, 0) : L.noReading, L.rideLivePowerNow)
                stat(ride.measuredThroughputWh.map { Fmt.decimal(.us, $0, 1) } ?? L.noReading, L.rideWattHour,
                     color: ride.measuredThroughputWh != nil && ride.electricalCoverage < RideStore.minEfficiencyCoverage ? RideColors.orange : VoltPalette.text)
                stat(RideFormat.change(ride.batteryDropPercent) ?? L.noReading, L.rideLiveBattery, glyph: "battery")
            }
            .padding(.top, 14).padding(.bottom, 8)
            // Sensor icons, then the chips that apply, then the coverage, wrapping as Android's Flow does.
            RideFlow {
                if let phone { LiveSensorIcons(phone: phone) }
                if ride.gapCount > 0 { RideLivePill(text: L.rideGaps(Int(ride.gapCount)), minHeight: 28).voltRevealed() }
                if ride.recovered { RideLivePill(text: L.rideRecoveredGap, minHeight: 28).voltRevealed() }
                Text(L.rideCoverage(percent)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .frame(minHeight: 28)
                    .accessibilityLabel(L.rideCoverageSpoken(percent, RideFormat.duration(ride.electricalCoverageMs), RideFormat.duration(ride.elapsedMs)))
            }
            .padding(.bottom, 4)
            if let error {
                Text(error).font(VoltType.caption.font).foregroundStyle(RidingColors.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .voltRevealed()
            }
            // The chosen reading's chart (the chips, then 180 dp of chart).
            RideLiveChartView(trend: trend, units: units)
            if disconnected {
                Button(action: reconnect) { RideIconLabel(title: L.rideReconnect, glyph: "bluetooth") }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityLabel(L.rideReconnectSpoken)
                    .voltRevealed()
            }
            // RidesScreen.pair: Notes and End side by side, 10 dp apart, one line each; stacked where the largest text
            // can't keep them on one line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { notesButton; endButton }
                VStack(spacing: 10) { notesButton; endButton }
            }
            .padding(.top, 10).padding(.bottom, 6)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LiveCardBackground(error: error != nil))
        // RidesScreen :587-595: the chips, the error line, Reconnect and Disconnected fade while the card glides (C11).
        .voltReveals(LiveRideCard.reveals(gaps: ride.gapCount > 0, recovered: ride.recovered, error: error != nil,
                                          disconnected: disconnected))
    }

    private var notesButton: some View {
        Button { openNotes(ride) } label: {
            RideIconLabel(title: L.rideNotes, glyph: "note").lineLimit(1)
        }
        .buttonStyle(VoltSecondaryButtonStyle())
        .accessibilityLabel(L.rideNotesSpoken)
        .accessibilityIdentifier("ride-notes")
    }

    private var endButton: some View {
        Button(action: end) { RideIconLabel(title: error == nil ? L.rideEnd : L.rideRetrySave, glyph: "stop").lineLimit(1) }
            .buttonStyle(VoltPrimaryButtonStyle())
            .accessibilityLabel(error == nil ? L.rideEndSpoken : L.rideRetrySave)
            .accessibilityIdentifier("ride-end")
    }

    /// RidesScreen.stat: a 21 sp value over a muted caption 3 dp below it; the battery's value has its 15 dp glyph 3 dp
    /// before it.
    private func stat(_ value: String, _ caption: String, color: Color = VoltPalette.text, glyph: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                if let glyph { VoltLineIcon(key: glyph, size: 15).foregroundStyle(VoltPalette.muted) }
                Text(value).font(VoltType.liveValue.font).foregroundStyle(color).lineLimit(1)
            }
            Text(caption).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((value == L.noReading ? L.rideNotMeasured : value) + " " + caption)
    }
}

/// The live card's recording dot, "Recording · name" (14 sp bold, danger, one line) and the lost-link pill 8 dp after it.
private struct LiveTitle: View {
    let title: String
    let disconnected: Bool
    let wraps: Bool

    var body: some View {
        HStack(alignment: wraps ? .firstTextBaseline : .center, spacing: 8) {
            RideRecordingDot()
            Text(title).font(VoltType.liveTitle.font).foregroundStyle(RidingColors.danger)
                .lineLimit(wraps ? 3 : 1)
                .fixedSize(horizontal: false, vertical: wraps)
            if disconnected { RideLivePill(text: L.rideLiveDisconnected).voltRevealed() }
        }
    }
}

// MARK: totals

/// RideTotalsView: today, 3 days, this week and this month (four columns, two at large text, one at the largest).
struct RideTotalsTiles: View {
    /// Nil while the rides load: the tiles wait with dashes.
    let totals: [RideTotals.Period]?
    let units: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0
    /// RideTotalsView's 8 dp gap and the tiles' 10 dp side padding.
    private static let gap: CGFloat = 8, pad: CGFloat = 10

    var body: some View {
        // RideTotalsView.onMeasure: the real text measured at each rung, the first that fits for the whole row of tiles.
        let choice = chosen()
        let rung: [Int] = choice.map(\.layout) ?? RideTotalsLadder.rungs[0]
        let wrap: Bool = choice?.wrap ?? false
        let columns = rung[RideTotalsLadder.columns]
        let look = Look(short: rung[RideTotalsLadder.shortLabels] == 1, twoLines: rung[RideTotalsLadder.twoLines] == 1,
                        stacked: rung[RideTotalsLadder.stacked] == 1, wrap: wrap)
        let column: CGFloat? = width > 0 ? floor((width - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)) : nil
        VStack(alignment: .leading, spacing: 0) {
            SettingsLabel(text: L.rideTotalsTitle)
            VStack(alignment: .leading, spacing: Self.gap) {
                ForEach(0..<(RideTotals.periods / columns), id: \.self) { row in
                    // A row's tiles share its height.
                    HStack(alignment: .top, spacing: Self.gap) {
                        ForEach(0..<columns, id: \.self) { c in tile(row * columns + c, look, column: column) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            // minWidth 0: the tiles are sized from `width`, so the row must take the width it's offered, never theirs, or
            // a window that narrows while Volt runs keeps the old width (the iPhone Duo turned upright when open).
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
    }

    private struct Look { let short: Bool, twoLines: Bool, stacked: Bool, wrap: Bool }

    /// Nil before the width is known (the first pass): the widest rung.
    private func chosen() -> RideTotalsLadder.Choice? {
        guard width > 0 else { return nil }
        let caption = VoltType.caption.uiFont(typeSize), big = VoltType.tileValue.uiFont(typeSize), small = Self.unitSpec.uiFont(typeSize)
        return RideTotalsLadder.choose(dual: units == "dual") { index in
            let rung = RideTotalsLadder.rungs[index]
            let columns = CGFloat(rung[RideTotalsLadder.columns])
            let column = (width - (columns - 1) * Self.gap) / columns
            let look = Look(short: rung[RideTotalsLadder.shortLabels] == 1, twoLines: rung[RideTotalsLadder.twoLines] == 1,
                            stacked: rung[RideTotalsLadder.stacked] == 1, wrap: false)
            return (0..<RideTotals.periods).allSatisfy { i in
                content(i, look, caption: caption, big: big, small: small) + 2 * Self.pad <= column
            }
        }
    }

    /// RideTotalsView.Tiles.fits: the widest line of one tile at a rung.
    private func content(_ i: Int, _ look: Look, caption: UIFont, big: UIFont, small: UIFont) -> CGFloat {
        let p = totals?[i]
        var widest = Self.measure(L.rideTotalsLabel(i, short: look.short), caption)
        if look.stacked {
            widest = max(widest, Self.measureValue(p, units: "mi", big, small), Self.measureMetric(p, big, small))
        } else {
            widest = max(widest, Self.measureValue(p, units: units, big, small))
        }
        widest = max(widest, Self.measure(detail(p, twoLines: look.twoLines), caption))
        if look.twoLines, let p, p.rides > 0 { widest = max(widest, Self.measure(L.rideTime(p.elapsedMs), caption)) }
        return widest
    }

    private static func measure(_ text: String, _ font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// RideTotalsView.styled: the text outside the numbers (the unit, the space before it, the partial mark) at 11.5 in
    /// the value's weight and muted, the numbers in the value's size and colour. Same text style as the value, so both
    /// grow together, as Android's two sp sizes do.
    static let unitSpec = VoltTypeSpec(VoltType.tileValue.weight, CGFloat(RideTotals.unitTextSp), VoltType.tileValue.style)

    /// The distance as a tile shows it: styled, or the plain dash (loading, unmeasured).
    private static func shown(_ p: RideTotals.Period?, units: String) -> RideFormatted? { p.flatMap { RideTotals.shownDistance($0, units: units) } }

    private static func measureValue(_ p: RideTotals.Period?, units: String, _ big: UIFont, _ small: UIFont) -> CGFloat {
        guard let f = shown(p, units: units) else { return measure(p == nil ? L.noReading : L.rideTotalsDistanceNone, big) }
        return measureStyled(f, big, small)
    }

    private static func measureMetric(_ p: RideTotals.Period?, _ big: UIFont, _ small: UIFont) -> CGFloat {
        guard let p, RideTotals.distance(p) != .UNMEASURED, let f = shown(p, units: "km") else { return 0 }
        return measureStyled(f, big, small)
    }

    private static func measureStyled(_ f: RideFormatted, _ big: UIFont, _ small: UIFont) -> CGFloat {
        let text = NSMutableAttributedString(string: f.text, attributes: [.font: big])
        for span in f.outsideNumbers { text.addAttribute(.font, value: small, range: NSRange(location: span.lowerBound, length: span.count)) }
        return ceil(text.size().width)
    }

    private static func styled(_ f: RideFormatted) -> AttributedString {
        var text = AttributedString(f.text)
        text.font = VoltType.tileValue.font
        text.foregroundColor = VoltPalette.text
        let utf16 = f.text.utf16
        for span in f.outsideNumbers {
            guard let from = utf16.index(utf16.startIndex, offsetBy: span.lowerBound, limitedBy: utf16.endIndex),
                  let to = utf16.index(utf16.startIndex, offsetBy: span.upperBound, limitedBy: utf16.endIndex),
                  let lower = AttributedString.Index(from, within: text), let upper = AttributedString.Index(to, within: text) else { continue }
            text[lower..<upper].font = unitSpec.font
            text[lower..<upper].foregroundColor = VoltPalette.muted
        }
        return text
    }

    /// A tile's distance line: styled, or the dash in the value's size.
    private func valueText(_ p: RideTotals.Period?, units: String) -> Text {
        if let f = Self.shown(p, units: units) { return Text(Self.styled(f)) }
        return Text(p == nil ? L.noReading : L.rideTotalsDistanceNone).font(VoltType.tileValue.font).foregroundColor(VoltPalette.text)
    }

    private func tile(_ i: Int, _ look: Look, column: CGFloat?) -> some View {
        let p = totals?[i]
        let lines: Int? = look.wrap ? nil : 1
        return VStack(alignment: .leading, spacing: 0) {
            Text(L.rideTotalsLabel(i, short: look.short)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .lineLimit(lines)
            valueText(p, units: look.stacked ? "mi" : units)
                .lineLimit(lines).padding(.top, 6)
            if look.stacked, let p, RideTotals.distance(p) != .UNMEASURED {
                valueText(p, units: "km").lineLimit(lines).padding(.top, 2)
            }
            Text(detail(p, twoLines: look.twoLines)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .lineLimit(lines).padding(.top, 5)
            if look.twoLines, let p, p.rides > 0 {
                Text(L.rideTime(p.elapsedMs)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .lineLimit(lines).padding(.top, 2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Self.pad).padding(.top, 10).padding(.bottom, 11)
        .frame(width: column, alignment: .topLeading)
        .frame(maxWidth: column == nil ? .infinity : nil, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.surface))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(p, L.rideTotalsLabel(i)))
    }

    /// RideTotalsView.detailText: "2 rides · 36m", or the count alone with the time on its own line (TWO_LINES).
    private func detail(_ p: RideTotals.Period?, twoLines: Bool) -> String {
        guard let p else { return " " }
        if p.rides == 0 { return L.rideTotalsNone }
        return twoLines ? L.rideTotalsRides(p.rides) : L.rideTotalsDetail(L.rideTotalsRides(p.rides), L.rideTime(p.elapsedMs))
    }

    private func spoken(_ p: RideTotals.Period?, _ label: String) -> String {
        guard let p, p.rides > 0 else { return L.rideTotalsSpokenNone(label) }
        let count = L.rideTotalsRides(p.rides), time = L.rideTimeSpoken(p.elapsedMs)
        let d = RideText.distance(p.km, units: units, decimals: 1).text
        switch RideTotals.distance(p) {
        case .UNMEASURED, .NO_RIDES: return L.rideTotalsSpokenUnmeasured(label, count, time)
        case .PARTIAL: return L.rideTotalsSpokenPartial(label, d, count, time)
        case .MEASURED: return L.rideTotalsSpoken(label, d, count, time)
        }
    }
}

// MARK: recent rides

/// "Recent rides" with the count, then the three newest rows; Android's placeholder rows while the rides load, with the
/// iPhone's progress line under them after 1.5 s; "No rides yet"; or the unreadable or unavailable line.
struct RecentRidesSection: View {
    @ObservedObject var rides: RideController
    let units: String

    var body: some View {
        // Never the iPhone's simulated rides: All rides lists those (#1028 r2).
        let stopped = rides.homeRides
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline) {
                SettingsLabel(text: L.recentRides)
                Spacer(minLength: 8)
                Text(countText(stopped.count))
                    .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("ride-history-count")
            }
            switch rides.history {
            case .loading where !rides.storageFailed:
                RideSkeleton(rides: rides)
            case .loaded where !stopped.isEmpty:
                SettingsGroup {
                    ForEach(Array(stopped.prefix(RecentRidesSection.shown).enumerated()), id: \.element.id) { i, ride in
                        if i > 0 { Divider().padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal) }
                        RecentRideRow(ride: ride, units: units)
                    }
                    Divider().padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                    AllRidesLinkRow()
                }
            case .loaded:
                VoltCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                            .voltSymbol(26).foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
                        Text(L.noRidesYet).font(VoltType.scooterName.font).foregroundStyle(VoltPalette.text)
                        Divider()
                        AllRidesLinkRow(inset: false)
                    }
                }
            case .loading:
                EmptyView()
            default:
                // lonelyAllRidesLink: no history card (no storage, or the list couldn't be read), the link stays reachable.
                SettingsGroup { AllRidesLinkRow() }
            }
        }
    }

    /// RidesScreen.RECENT_RIDES.
    static let shown = 3

    private func countText(_ saved: Int) -> String {
        if rides.storageFailed { return L.rideStorageUnavailable }
        switch rides.history {
        case .loading: return ""
        case .unreadable: return L.ridesUnreadable
        case .loaded: return RideHistoryText.historyCount(saved, storedBytes: rides.storedBytes)
        }
    }
}

/// showHistorySkeleton: three rows shaped like history rows, with no text; VoiceOver hears "Loading rides…" and, once
/// the progress line shows, the count as its value. The line's room is kept from the start, so nothing moves when it
/// appears; it updates four times a second at most.
struct RideSkeleton: View {
    @ObservedObject var rides: RideController

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let line = RideLoadingLine.text(progress: rides.loadProgress, startedMs: rides.loadStartedMs, nowMs: rides.clock.nowMs)
            VStack(alignment: .leading, spacing: 6) {
                SettingsGroup {
                    ForEach(0..<3, id: \.self) { i in
                        if i > 0 { Divider().padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal) }
                        row(i)
                    }
                }
                ZStack(alignment: .leading) {
                    // The room: the longest the line is likely to be, never shown.
                    Text(L.ridesLoadingProgress(8888, 8888)).hidden()
                    Text(line ?? "").opacity(line == nil ? 0 : 1).accessibilityIdentifier("ride-loading-progress")
                }
                .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L.ridesLoading)
            .accessibilityValue(line ?? "")
            .accessibilityIdentifier("ride-loading")
        }
    }

    private func row(_ i: Int) -> some View {
        HStack(spacing: 12) {
            block(9).frame(width: 52, height: 40)
            VStack(alignment: .leading, spacing: 9) {
                block(5).frame(height: 12).padding(.trailing, i == 1 ? 72 : 36)
                block(5).frame(width: 84, height: 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            block(5).frame(width: 44, height: 12)
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 10)
        .frame(minHeight: 64)
    }

    private func block(_ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(VoltPalette.raised)
    }
}

/// RidesScreen.allRidesLink: All rides & compare as the recent rides card's last row, in accent text with a chevron.
struct AllRidesLinkRow: View {
    var inset = true
    var body: some View {
        NavigationLink(value: Route.rides) {
            HStack(spacing: 8) {
                Text(L.allRidesTitle).font(VoltType.body.weight(.medium).font).foregroundStyle(VoltPalette.accentText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, inset ? VoltMetrics.groupCardPaddingHorizontal : 0)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityIdentifier("ride-all-rides")
    }
}

/// RidesScreen.recentRideRow: the date and time, then distance · duration · battery change, and a chevron; it opens
/// the ride's details.
struct RecentRideRow: View {
    let ride: RideStore.Summary
    let units: String

    var body: some View {
        NavigationLink(value: Route.rideDetail(ride.id)) { row }
            .buttonStyle(.voltRow)
            .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var row: some View {
        let use24 = RideFormat.uses24Hour()
        let date = RideFormat.longDate(ride.startWallMs, use24: use24)
        let distance = RideFormat.distance(ride.distanceKm, units: units)
        let duration = RideFormat.duration(ride.shownElapsedMs)
        let battery = RideFormat.change(ride.batteryDropPercent)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(date).font(VoltType.body.font).foregroundStyle(VoltPalette.text).lineLimit(2)
                Text(RideFormat.rideLine([distance, duration, battery])).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.rideRowSpoken([ride.label.isEmpty ? L.rideDefaultName : ride.label, date, distance, duration, battery]
            .compactMap { $0 }.joined(separator: ", ")))
    }
}
