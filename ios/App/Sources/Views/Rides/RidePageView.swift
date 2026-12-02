// Android's Ride page (RidesScreen in SUMMARY mode, hung off Home as HubPages.RIDE): the live recording card while a
// ride records, the Record ride tile (RideRecordTile), Connect to record while the scooter isn't ready, the totals
// (RideTotalsView), and the three most recent rides, with Android's placeholder rows while they load.
//
// Left out until the iPhone has them (work/ios-port/ride-screens-STATE.md): the Riding mode tile, the live card's
// sensor icons, chart and Notes, the rows' ride details, All rides & compare, the Recording and Riding settings links,
// and Ride backups.

import SwiftUI
import VoltKit

struct RidePageView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        RidePageContent(rides: model.rides, connection: model.connection)
    }
}

struct RidePageContent: View {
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
    /// The link's facts as values, so the page body redraws when they change.
    private var page: some View {
        let f = model.rideFacts()
        return RidePageBody(rides: rides, units: units, model: model, ready: f.ready, simulating: f.simulating, linkUp: f.link.connected)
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

    var body: some View {
        VoltPage(title: L.ridePage) {
            if let active = rides.active {
                LiveRideCard(ride: active, latest: rides.latestPoint, error: rides.recordingError, units: units,
                             disconnected: !linkUp, end: { rides.stop() },
                             reconnect: { if let id = model.activeScooter?.id { model.connect(id) } })
            }
            RecordTile(look: RideRecordLook.of(recording: rides.recording, simulating: simulating),
                       storage: rides.storageReady, ready: ready, tap: tapRecord)
            if !ready && !rides.recording {
                Button(L.rideConnectToRecord) { if let id = model.activeScooter?.id { model.connect(id) } }
                    .buttonStyle(VoltSecondaryButtonStyle())
            }
            // RideTotalsView: gone until the rides are read, and while there are no saved rides.
            if rides.history == .loaded && !rides.rides.isEmpty { RideTotalsTiles(totals: rides.totals(), units: units) }
            RecentRidesSection(rides: rides, units: units)
        }
        .navigationTitle("")
        .onAppear { rides.open() }
    }

    /// RidesScreen.tapRecordTile: start, or leave the simulation (the tile says so while simulating).
    private func tapRecord() {
        if model.connection?.isSimulated == true && model.connection?.phase != .closed {
            model.exitSimulation()
            return
        }
        rides.start()
    }
}

/// RideRecordTile.Look.
enum RideRecordLook: Equatable {
    case start, simulating, recording
    static func of(recording: Bool, simulating: Bool) -> RideRecordLook { recording ? .recording : simulating ? .simulating : .start }
    /// RideRecordTile.taps.
    func taps(storage: Bool, ready: Bool) -> Bool {
        switch self { case .simulating: return true; case .start: return storage && ready; case .recording: return false }
    }
    /// RideRecordTile.dim.
    func dim(storage: Bool, ready: Bool) -> Bool { self == .start && !(storage && ready) }
}

/// The Record ride tile: its glyph and name ("Record ride", "Recording", "Simulating · Exit"), dim while a start can't
/// happen; a tap starts a ride or leaves the simulation, as the Start recording button did.
struct RecordTile: View {
    let look: RideRecordLook
    let storage: Bool
    let ready: Bool
    let tap: () -> Void

    var body: some View {
        let dim = look.dim(storage: storage, ready: ready)
        let ink: Color = dim ? VoltPalette.stale : look == .simulating ? VoltPalette.muted : VoltPalette.text
        Button(action: { if look.taps(storage: storage, ready: ready) { tap() } }) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: look == .recording ? "record.circle.fill" : "record.circle")
                    .voltSymbol(22)
                    .foregroundStyle(dim || look == .simulating ? ink : VoltPalette.accent)
                ViewThatFits(in: .horizontal) {
                    ForEach(names, id: \.self) { name in
                        Text(name).font(VoltType.tileWord.font).foregroundStyle(ink).lineLimit(1)
                    }
                    Text(names.last ?? "").font(VoltType.tileWord.font).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.tileRadius, style: .continuous).fill(VoltPalette.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Recording is a state, not unavailable: only a start that can't happen yet is drawn dim (RideRecordTile.dim).
        .allowsHitTesting(look.taps(storage: storage, ready: ready))
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("ride-record")
    }

    /// RidesScreen.recordRungs: longest first.
    private var names: [String] {
        switch look {
        case .start: return [L.recordRide, L.recordRideShort]
        case .recording: return [L.rideRecordingState]
        case .simulating: return [L.rideSimulatingExit, L.simulating]
        }
    }
    private var spoken: String {
        switch look {
        case .start: return L.recordRide
        case .recording: return L.rideRecordingState
        case .simulating: return L.rideSimulatingExitSpoken
        }
    }
}

/// Android's secondary button (Ui.secondaryButton): raised fill, text colour.
struct VoltSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(VoltPalette.text)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Android's orange (Ui.orange): a gap, a lost link, energy below the coverage per-distance figures need.
enum RideColors {
    static let orange = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0.66, blue: 0.27, alpha: 1)
                                                                       : UIColor(red: 0.71, green: 0.33, blue: 0, alpha: 1) })
}

// MARK: the live card

/// The live recording card (RidesScreen's activeCard): the dot and "Recording · name", the time, distance, power now,
/// energy and the battery's change, the gap and recovered chips, the coverage, the error line, Reconnect and End.
struct LiveRideCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let ride: RideStore.Summary
    let latest: RideStore.Point?
    let error: String?
    let units: String
    let disconnected: Bool
    let end: () -> Void
    let reconnect: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            card(nowWall: Int64(context.date.timeIntervalSince1970 * 1000))
        }
    }

    private func card(nowWall: Int64) -> some View {
        let name = ride.label.isEmpty ? L.rideDefaultName : ride.label
        let elapsed = max(ride.elapsedMs, nowWall - ride.startWallMs)
        let distance = ride.distanceKm.map { RideText.distance($0, units: units) }
        let fresh = latest?.powerW != nil && abs(nowWall - (latest?.wallMs ?? 0)) <= 5000
        let percent = L.percentText(String(Int((ride.electricalCoverage * 100).rounded())))
        let title = error == nil ? L.rideLiveTitle(name) : L.rideLiveTitleAttention(name)
        let clock = Text(RideFormat.clock(elapsed))
            .font(VoltType.chargeTileValue.font).foregroundStyle(VoltPalette.text).monospacedDigit()
            .accessibilityLabel(L.rideElapsedSpoken(RideFormat.duration(elapsed)))
        return VStack(alignment: .leading, spacing: 10) {
            if typeSize.isAccessibilitySize {
                // The largest text: the title gets the card's width (never cut mid-word), the time under it.
                LiveTitle(title: title, disconnected: disconnected, wraps: true)
                clock
            } else {
                HStack(alignment: .center, spacing: 8) {
                    LiveTitle(title: title, disconnected: disconnected, wraps: false)
                    Spacer(minLength: 8)
                    clock
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 4),
                      alignment: .leading, spacing: 10) {
                stat(distance.map { RideFormat.numberAndRest($0.text).0 } ?? L.noReading,
                     distance.map { RideFormat.numberAndRest($0.text).1 } ?? RideFormat.distanceUnit(units))
                stat(fresh ? String(format: "%.0f", latest!.powerW!) : L.noReading, L.rideLivePowerNow)
                stat(ride.measuredThroughputWh.map { String(format: "%.1f", $0) } ?? L.noReading, L.rideWattHour,
                     color: ride.measuredThroughputWh != nil && ride.electricalCoverage < RideStore.minEfficiencyCoverage ? RideColors.orange : VoltPalette.text)
                stat(RideFormat.change(ride.batteryDropPercent) ?? L.noReading, L.rideLiveBattery)
            }
            HStack(spacing: 8) {
                if ride.gapCount > 0 { chip(L.rideGaps(Int(ride.gapCount))) }
                if ride.recovered { chip(L.rideRecoveredGap) }
                Text(L.rideCoverage(percent)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .accessibilityLabel(L.rideCoverageSpoken(percent, RideFormat.duration(ride.electricalCoverageMs), RideFormat.duration(ride.elapsedMs)))
            }
            if let error {
                Text(error).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText)
            }
            if disconnected {
                Button(L.rideReconnect, action: reconnect).buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityLabel(L.rideReconnectSpoken)
            }
            Button(error == nil ? L.rideEnd : L.rideRetrySave, action: end)
                .buttonStyle(VoltPrimaryButtonStyle())
                .accessibilityLabel(error == nil ? L.rideEndSpoken : L.rideRetrySave)
                .accessibilityIdentifier("ride-end")
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous)
            .fill(VoltPalette.accent.opacity(error == nil ? 0.08 : 0.14)))
        .overlay(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous)
            .strokeBorder(VoltPalette.accent.opacity(0.35), lineWidth: 1))
    }

    private func stat(_ value: String, _ caption: String, color: Color = VoltPalette.text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(VoltType.tileValue.font).foregroundStyle(color).lineLimit(1)
            Text(caption).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((value == L.noReading ? L.rideNotMeasured : value) + " " + caption)
    }

    private func chip(_ text: String) -> some View {
        Text(text).font(VoltType.pill.font)
            .padding(.horizontal, VoltMetrics.pillPaddingHorizontal).padding(.vertical, VoltMetrics.pillPaddingVertical)
            .foregroundStyle(RideColors.orange)
            .background(Capsule().fill(RideColors.orange.opacity(0.14)))
    }
}

/// The live card's dot, "Recording · name" and the lost-link chip.
private struct LiveTitle: View {
    let title: String
    let disconnected: Bool
    let wraps: Bool

    var body: some View {
        HStack(alignment: wraps ? .firstTextBaseline : .center, spacing: 8) {
            Circle().fill(VoltPalette.accent).frame(width: 12, height: 12).accessibilityHidden(true)
            Text(title).font(VoltType.cardHeading.font).foregroundStyle(VoltPalette.accentText)
                .lineLimit(wraps ? 3 : 1)
                .fixedSize(horizontal: false, vertical: wraps)
            if disconnected {
                Text(L.rideLiveDisconnected).font(VoltType.pill.font)
                    .padding(.horizontal, VoltMetrics.pillPaddingHorizontal).padding(.vertical, VoltMetrics.pillPaddingVertical)
                    .foregroundStyle(RideColors.orange)
                    .background(Capsule().fill(RideColors.orange.opacity(0.14)))
            }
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

    var body: some View {
        let columns = typeSize.isAccessibilitySize ? 1 : typeSize >= .xLarge ? 2 : 4
        VStack(alignment: .leading, spacing: 0) {
            SettingsLabel(text: L.rideTotalsTitle)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: columns), spacing: 8) {
                ForEach(0..<RideTotals.periods, id: \.self) { i in tile(i, short: columns == 4) }
            }
        }
    }

    private func tile(_ i: Int, short: Bool) -> some View {
        let p = totals?[i]
        let label = L.rideTotalsLabel(i, short: short)
        return VStack(alignment: .leading, spacing: 4) {
            Text(label).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(1)
            Text(value(p)).font(VoltType.tileValue.font).foregroundStyle(VoltPalette.text).lineLimit(1).minimumScaleFactor(0.7)
            detailView(p)
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.surface))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(p, L.rideTotalsLabel(i)))
    }

    private func value(_ p: RideTotals.Period?) -> String {
        guard let p else { return L.noReading }
        switch RideTotals.distance(p) {
        case .NO_RIDES, .UNMEASURED: return L.rideTotalsDistanceNone
        case .PARTIAL: return L.rideTotalsDistancePartial(RideText.distance(p.km, units: units, decimals: 1).text)
        case .MEASURED: return RideText.distance(p.km, units: units, decimals: 1).text
        }
    }

    /// "2 rides · 36m" on one line, else the count and the time on two (RideTotalsLadder's TWO_LINES), never split.
    @ViewBuilder private func detailView(_ p: RideTotals.Period?) -> some View {
        if let p, p.rides > 0 {
            ViewThatFits(in: .horizontal) {
                Text(detail(p)).lineLimit(1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.rideTotalsRides(p.rides)).lineLimit(1)
                    Text(L.rideTime(p.elapsedMs)).lineLimit(1)
                }
            }
            .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
        } else {
            Text(detail(p)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detail(_ p: RideTotals.Period?) -> String {
        guard let p else { return " " }
        if p.rides == 0 { return L.rideTotalsNone }
        return L.rideTotalsDetail(L.rideTotalsRides(p.rides), L.rideTime(p.elapsedMs))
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
        let stopped = rides.rides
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
                }
            case .loaded:
                VoltCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                            .voltSymbol(26).foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
                        Text(L.noRidesYet).font(VoltType.scooterName.font).foregroundStyle(VoltPalette.text)
                    }
                }
            default:
                EmptyView()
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
        case .loaded: return L.ridesCount(saved)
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

/// RidesScreen.recentRideRow: the date and time, then distance · duration · battery change. (Its details page is
/// still to come, so the row has no chevron and opens nothing yet.)
struct RecentRideRow: View {
    let ride: RideStore.Summary
    let units: String

    var body: some View {
        let use24 = RideFormat.uses24Hour()
        let date = RideFormat.longDate(ride.startWallMs, use24: use24)
        let distance = RideFormat.distance(ride.distanceKm, units: units)
        let duration = RideFormat.duration(ride.shownElapsedMs)
        let battery = RideFormat.change(ride.batteryDropPercent)
        VStack(alignment: .leading, spacing: 3) {
            Text(date).font(VoltType.body.font).foregroundStyle(VoltPalette.text).lineLimit(2)
            Text(RideFormat.rideLine([distance, duration, battery])).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.rideRowSpoken([ride.label.isEmpty ? L.rideDefaultName : ride.label, date, distance, duration, battery]
            .compactMap { $0 }.joined(separator: ", ")))
    }
}
