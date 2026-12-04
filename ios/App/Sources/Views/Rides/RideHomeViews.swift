// Home's recording moment (CleanHomeScreen's RecordingView, HomeMoment.RECORDING), the short-ride Undo bar
// (ShortRideUndoBar) and the ride messages (Android's toasts), shown over every page.

import SwiftUI
import VoltKit

/// While a ride records (and the charging view isn't up, which wins: HomeMoment.choose), Home's top shows it: the dot
/// and "Recording" with "Started 9:24 AM" (or the link's problem in orange), the recording's time in large figures,
/// then Trip and Battery. A tap opens the Ride page, where End is: the moment adds no way to end a ride (RecordingView).
/// Its speed ribbon, the range cell and Open riding mode wait for riding mode (ride-screens-STATE.md).
struct HomeRecordingMoment: View {
    /// The top area's height: the moment fills it, its spare room shared between its gaps (RecordingFit.spread).
    var area: CGFloat = 0
    @EnvironmentObject private var model: AppModel
    var body: some View { MomentContent(rides: model.rides, model: model, area: area) }
}

private struct MomentContent: View {
    @ObservedObject var rides: RideController
    let model: AppModel
    let area: CGFloat
    /// The moment's own height without the spread (its parts and their usual gaps).
    @State private var natural: CGFloat = 0
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(PrefsRegistry.App.homeMomentRecording.name) private var momentOn = true

    var body: some View {
        if momentOn, let ride = rides.active {
            NavigationLink(value: Route.ride) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    moment(ride, nowWall: Int64(context.date.timeIntervalSince1970 * 1000))
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home-recording")
        }
    }

    private func moment(_ ride: RideStore.Summary, nowWall: Int64) -> some View {
        let f = model.rideFacts()
        // HubText.recordingPaused before a link problem: while saving is paused, that matters most.
        let paused: String? = L.ridePaused(rides.pause, full: true)
        let pausedShort: String? = L.ridePaused(rides.pause, full: false)
        let problem: String? = paused ?? linkProblem(f)
        let problemShort: String? = pausedShort ?? problem
        let elapsed = max(ride.elapsedMs, nowWall - ride.startWallMs)
        let trip = ride.distanceKm.map { RideText.distance($0, units: units).text } ?? L.noReading
        let readings = model.connection?.readings
        let battery = readings?.batteryPercent.map { L.percentText(String($0)) } ?? L.noReading
        let batteryLive = readings?.batteryLive ?? false
        let started = L.rideStarted(RideFormat.timeOfDay(ride.startWallMs, use24: RideFormat.uses24Hour()))
        // RecordingFit.layout's end: the room the area has under the moment is shared between that room and the gaps
        // between its parts (here the head, the time and the readings: two gaps, no ribbon or button yet), so it never
        // ends in one blank band.
        let room = Int((area - natural).rounded(.down))
        let fit = RecordingFit.spread(bottom: max(0, room), ribbon: 0, gaps: 2)
        let each = CGFloat(fit.spread)
        return VStack(alignment: .leading, spacing: 8) {
            // RecordingFit.headLadder: whole; the short words; then "Recording" dropped (a problem or pause keeps its words
            // beside the dot), never cut.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    dot(problem)
                    label
                    Spacer(minLength: 8)
                    side(problem ?? started, problem: problem != nil)
                }
                if let problemShort {
                    HStack(spacing: 8) {
                        dot(problem)
                        label
                        Spacer(minLength: 8)
                        side(problemShort, problem: true)
                    }
                }
                HStack(spacing: 8) {
                    dot(problem)
                    if let problemShort { side(problemShort, problem: true) } else { label }
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) { dot(problem); label }
                    if let problemShort {
                        Text(problemShort).font(VoltType.caption.font).foregroundStyle(RideColors.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(RideFormat.clock(elapsed))
                .font(VoltType.heroPercent.font).monospacedDigit().foregroundStyle(VoltPalette.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.top, each)
            VStack(alignment: .leading, spacing: 8) {
                Divider()
                HStack(alignment: .top) {
                    cell(L.rideMomentTrip, trip, live: f.link.recordsReadings)
                    cell(L.rideMomentBattery, battery, live: batteryLive)
                }
                Divider()
            }
            .padding(.top, each)
        }
        .padding(.vertical, 6)
        .onGeometryChange(for: CGFloat.self) { $0.size.height - 2 * each } action: { natural = $0 }
        .padding(.bottom, CGFloat(max(0, fit.bottom)))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.rideMomentSpoken(elapsed, problem: problem,
                                               readings: [(L.rideMomentTrip, trip == L.noReading ? "" : trip),
                                                          (L.rideMomentBattery, spokenBattery(battery, live: batteryLive))]))
    }

    /// A dimmed (last known) level says so, as Home's battery card does (L.staleAccessibility).
    private func spokenBattery(_ battery: String, live: Bool) -> String {
        guard battery != L.noReading else { return "" }
        let stale: String = L.staleAccessibility(live: live, hasValue: true)
        return stale.isEmpty ? battery : TextCatalog.string("riding_reading_spoken", battery, stale)
    }

    private func dot(_ problem: String?) -> some View {
        Circle().strokeBorder(VoltPalette.accent, lineWidth: problem == nil ? 0 : 2)
            .background(Circle().fill(problem == nil ? VoltPalette.accent : .clear))
            .frame(width: 12, height: 12)
    }
    private var label: some View {
        Text(L.rideRecordingState).font(VoltType.cardHeading.font).foregroundStyle(VoltPalette.accentText)
            .lineLimit(1).fixedSize()
    }
    private func side(_ text: String, problem: Bool) -> some View {
        Text(text).font(VoltType.caption.font)
            .foregroundStyle(problem ? RideColors.orange : VoltPalette.muted).lineLimit(1)
    }

    /// HubText.recordingProblem: the scooter off, reconnecting, or not connected; nil while the link is up.
    private func linkProblem(_ f: RideController.Facts) -> String? {
        if f.link.switchedOff { return L.rideScooterOff }
        if f.link.connected { return nil }
        guard let phase = model.connection?.phase else { return L.rideNotConnected }
        switch phase {
        case .searching, .connecting, .reconnecting, .checkingOwner, .opening: return L.rideReconnecting
        default: return L.rideNotConnected
        }
    }

    // RecordingView's Battery is the scooter's level now (battery_percent), taken with its live flag from the same
    // DashboardReadings Home's battery card shows: the last level stays (dimmed) through a link loss.

    private func cell(_ name: String, _ value: String, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            Text(value).font(VoltType.tileValue.font).foregroundStyle(live ? VoltPalette.text : VoltPalette.stale).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Over every page: the short-ride Undo bar (ShortRideUndoBar: "Ride not saved, too short" and Undo, 8 seconds), and
/// a ride message for a moment.
struct RideOverlay: View {
    @EnvironmentObject private var model: AppModel
    var body: some View { OverlayContent(rides: model.rides) }
}

private struct OverlayContent: View {
    @ObservedObject var rides: RideController

    var body: some View {
        VStack(spacing: 8) {
            if let message = rides.message {
                Text(message.text)
                    .font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Capsule().fill(VoltPalette.raised))
                    .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("ride-message")
                    .onAppear { UIAccessibility.post(notification: .announcement, argument: message.text) }
            }
            // An offer made out of sight waits (ten minutes) for Volt to come back; its ~8 s start then.
            if let offer = rides.undoOffer, offer.onScreen {
                UndoBar(offer: offer, remainingMs: rides.undoBarRemainingMs(), undo: { rides.undo(offer.rideId) },
                        expired: { rides.undoExpired(offer.rideId) })
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .animation(.easeOut(duration: 0.2), value: rides.undoOffer)
        .animation(.easeOut(duration: 0.2), value: rides.message)
    }
}

private struct UndoBar: View {
    let offer: RideController.UndoOffer
    let remainingMs: Int64
    let undo: () -> Void
    let expired: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(L.rideNotSavedShort).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button(L.undo, action: undo)
                .font(VoltType.button.font).foregroundStyle(VoltPalette.text)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
                .accessibilityIdentifier("short_ride_undo_button")
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
        .frame(minHeight: 56)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.surface).shadow(radius: 6, y: 2))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityIdentifier("short_ride_undo")
        .task(id: offer) {
            UIAccessibility.post(notification: .announcement, argument: L.rideNotSavedShort)
            try? await Task.sleep(nanoseconds: UInt64(max(0, remainingMs)) * 1_000_000)
            if !Task.isCancelled { expired() }
        }
    }
}

/// Settings › My scooters' Connection & recording: Android's two ride switches after its connection switches
/// (MoreScreen: ride_auto_stop on by default, auto_record_rides off). Its background switch waits for the background
/// lane, and Keep screen awake for its own.
struct RideSwitchRows: View {
    @AppStorage(PrefsRegistry.App.rideAutoStop.name) private var autoStop = PrefsRegistry.App.rideAutoStop.defaultValue ?? true
    @AppStorage(PrefsRegistry.App.autoRecordRides.name) private var autoRecord = PrefsRegistry.App.autoRecordRides.defaultValue ?? false

    var body: some View {
        Divider().overlay(VoltPalette.outline).padding(.leading, 18)
        SettingsToggleRow(title: L.rideAutoStop, subtitle: L.rideAutoStopSub, isOn: $autoStop)
            .searchAnchor(HubSearchTables.settingRideAutoStop)
        Divider().overlay(VoltPalette.outline).padding(.leading, 18)
        SettingsToggleRow(title: L.rideAutoRecord, subtitle: L.rideAutoRecordSub, isOn: $autoRecord)
            .searchAnchor(HubSearchTables.settingRidingAutoRecord)
    }
}
