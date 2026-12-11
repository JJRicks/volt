// Home's recording moment (CleanHomeScreen's RecordingView, HomeMoment.RECORDING), the short-ride Undo bar
// (ShortRideUndoBar) and the ride messages (Android's toasts), shown over every page.

import SwiftUI
import VoltKit

/// While a ride records (and the charging view isn't up, which wins: HomeMoment.choose), Home's top shows it
/// (RecordingView): the dot and "Recording" with "Started 9:24 AM" (or the link's problem in orange), the recording's
/// time in large figures, this ride's speed so far, Trip, Battery and Range, and Open riding mode, sized by
/// RecordingFit.layout to fill the top area. A tap opens the Ride page, where End is: the moment adds no way to end a ride.
struct HomeRecordingMoment: View {
    /// The top area's height: the moment fills it (RecordingFit.layout).
    var area: CGFloat = 0
    /// Volt's text size times the system's (TopArea's text scale).
    var textScale: Float = 1
    /// Home holds the ride just stopped until Just back finds it (HomeMoment.holdRecording): "Ride saved", time frozen.
    var held = false
    /// It is fading out (another moment arriving): it keeps the ride it last showed, so a stop that wasn't kept fades
    /// rather than vanishing (#776 r2).
    var leaving = false
    @EnvironmentObject private var model: AppModel
    var body: some View {
        MomentContent(rides: model.rides, model: model, area: area, textScale: textScale, held: held, leaving: leaving)
    }
}

private struct MomentContent: View {
    @ObservedObject var rides: RideController
    let model: AppModel
    let area: CGFloat
    let textScale: Float
    let held: Bool
    let leaving: Bool
    /// The ride last shown, kept for the hand-off once it has stopped (RecordingView keeps its last bind).
    @State private var lastShown: RideStore.Summary?
    @EnvironmentObject private var router: Router
    @State private var width: CGFloat = 0
    /// The recording's own points (RideStore.trend), read every RIBBON_EVERY_MS while the moment shows, and when.
    @State private var points: [RideStore.Point]? = nil
    @State private var pointsRide: String? = nil
    @State private var readWall: Int64 = 0
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(PrefsRegistry.App.homeMomentRecording.name) private var momentOn = true

    var body: some View {
        if momentOn, let ride = rides.active ?? (held || leaving ? lastShown : nil) {
            ZStack(alignment: .topLeading) {
                if width > 0 {
                    // Ticks on the recording's second (RecordingFit.untilNextSecond: its start, plus the slack).
                    TimelineView(.periodic(from: RecordingMomentFacts.tick(ride.startWallMs), by: 1)) { context in
                        moment(ride, nowWall: Int64(context.date.timeIntervalSince1970 * 1000))
                    }
                }
            }
            // The width offered, never the moment's own (drawn at `width`): minWidth 0, measured behind, so a window that
            // narrows while Volt runs (the iPhone Duo turned upright when open) re-lays the moment out at the new width.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
            .background { Color.clear.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 } }
            .frame(height: area, alignment: .top)
            .task(id: ride.id) { await follow(ride.id) }
            .onReceive(rides.$active) { now in if let now { lastShown = now } }
        }
    }

    /// Reads the ribbon's points now and every RIBBON_EVERY_MS while the moment shows (RecordingView.setTrend).
    private func follow(_ id: String) async {
        while !Task.isCancelled {
            let load = rides.loadTrend(id) { loaded in
                points = loaded
                pointsRide = id
                readWall = Int64(Date().timeIntervalSince1970 * 1000)
            }
            try? await Task.sleep(nanoseconds: UInt64(RecordingFit.RIBBON_EVERY_MS) * 1_000_000)
            if Task.isCancelled { load.cancel() }
        }
    }

    private func moment(_ ride: RideStore.Summary, nowWall: Int64) -> some View {
        let saved = held && rides.active == nil
        let m = RecordingMomentFacts(model: model, ride: ride, nowWall: nowWall, units: units, saved: saved)
        let ribbonWidth = Float(width) - Float(RecordingFit.RIBBON_END_DP)
        let trace = pointsRide == ride.id ? RecordingFit.trace(points, startWallMs: ride.startWallMs, nowWallMs: max(readWall, ride.startWallMs),
                                                              columns: RecordingFit.columns(widthDp: ribbonWidth)) : nil
        return RecordingMomentBody(ride: ride, area: area, width: width, textScale: textScale, nowWall: nowWall, problem: m.problem,
                                   problemShort: m.problemShort, started: m.started, look: m.look, readings: m.readings,
                                   names: RecordingMomentFacts.names, speedNow: m.speedNow, trace: trace, spoken: m.spoken,
                                   openRide: { router.path.append(.ride) },
                                   openRiding: { RidingHost.shared.open(model) },
                                   stopWall: saved ? rides.lastStopWallMs : -1)
    }
}

/// What the recording moment shows now (RecordingView.bind): the look, the head row's words, the three readings, the
/// speed now and the description, from the recording, the link and the parked card's readings.
struct RecordingMomentFacts {
    /// When the moment's time ticks: on the recording's second (RecordingFit.untilNextSecond: its start plus the slack),
    /// the add saturating, so a damaged journal's start near Int64.max never traps Home (#758 r1 F01).
    static func tick(_ startWallMs: Int64) -> Date {
        let start = startWallMs.addingReportingOverflow(RecordingFit.TICK_SLACK_MS)
        return Date(timeIntervalSince1970: Double(start.overflow ? Int64.max : start.partialValue) / 1000)
    }

    /// The readings' and the ribbon's names, each full then short: Trip, Battery, Range, the ribbon's label.
    static var names: [[String]] { [[L.rideMomentTrip], [L.rideMomentBattery], L.rideMomentRange, L.rideMomentSpeed] }

    let look: RecordingPill.Look
    let problem: String?
    let problemShort: String?
    let started: String
    let readings: [RecordingReading]
    let speedNow: String?
    let spoken: String

    init(model: AppModel, ride: RideStore.Summary, nowWall: Int64, units: String, saved: Bool = false) {
        let rides = model.rides
        let f = model.rideFacts()
        let link = RecordingMomentFacts.link(f, model.connection?.phase)
        let off = f.link.switchedOff
        // HubText.recordingPaused before a link problem: while saving is paused, that matters most.
        let paused: String? = L.ridePaused(rides.pause, full: true)
        let pausedShort: String? = L.ridePaused(rides.pause, full: false)
        let elapsed = RecordingFit.elapsedMs(ride, nowWall)
        // RecordingView.ended: the stopped ride reads as one, "Ride saved", the dot solid and still, no pause words.
        look = saved ? .SAVED : RecordingFit.look(elapsed, link, off: off, paused: paused != nil)
        let linkWords: String? = off ? L.rideScooterOff : link == .RECONNECTING ? L.rideReconnecting : link == .NOT_CONNECTED ? L.rideNotConnected : nil
        problem = saved ? nil : paused ?? (look == .RECORDING_PROBLEM ? linkWords : nil)
        problemShort = saved ? nil : pausedShort ?? (off && problem != nil ? L.off : problem)
        started = L.rideStarted(RideFormat.timeOfDay(ride.startWallMs, use24: RideFormat.uses24Hour()))
        let readings = model.connection?.readings
        let usable = { (km: Double?) -> Double? in km.flatMap { $0.isFinite ? $0 : nil } }
        // Trip as the saved ride and Just back show it (one decimal); Battery and Range as the parked card does.
        let km = usable(ride.distanceKm)
        let trip = RecordingReading(value: km.map { RideText.distance($0, units: units, decimals: 1) },
                                    shorter: km.flatMap { units == "dual" ? RideText.distance($0, units: "mi", decimals: 1) : nil }, live: true)
        let level = readings?.batteryPercent.map { max(0, min(100, $0)) }
        let battery = RecordingReading(value: level.map { RideFormatted.whole(L.percentText(String($0))) }, shorter: nil,
                                       live: readings?.batteryLive ?? false)
        let rangeKm = usable(readings?.range.raw)
        let range = RecordingReading(value: rangeKm.map { RangeFigure.approx($0, units: units) },
                                     shorter: rangeKm.flatMap { units == "dual" ? RangeFigure.approxPrimary($0, units: units) : nil },
                                     live: readings?.range.live ?? false)
        self.readings = [trip, battery, range]
        // The speed now beside the ribbon's label, in the first unit: only a reading riding mode would still show.
        let ageMs = rides.clock.nowMs &- f.speedMs
        let speedKmh = readings?.speed.raw
        let shown = speedKmh != nil && f.speedMs > 0 && RecordingFit.speedNowShown(
            live: readings?.speed.live ?? false, capturedWallMs: nowWall &- ageMs, wallNowMs: nowWall,
            linkGood: link == .CONNECTED && !off, paused: paused != nil)
        speedNow = shown && !saved ? speedKmh.map { L.rideMomentSpeedNow(RideText.speed($0, units: units == "dual" ? "mi" : units).text) } : nil
        let rangeSpoken = rangeKm.map { L.rideMomentAbout(RangeFigure.of($0, units: units).text) }
        spoken = saved ? TextCatalog.string("hub_recording_description", L.rideSaved) : L.rideMomentSpoken(elapsed, problem: problem, readings: [
            (L.rideMomentTrip, trip.value?.text ?? ""),
            (L.rideMomentBattery, RecordingMomentFacts.stale(battery.value?.text, live: battery.live)),
            (L.rideMomentRange[0], RecordingMomentFacts.stale(rangeSpoken, live: range.live))])
    }

    /// A dimmed (last known) reading says so, as Home's battery card does (L.staleAccessibility).
    private static func stale(_ value: String?, live: Bool) -> String {
        guard let value, !value.isEmpty else { return "" }
        let stale: String = L.staleAccessibility(live: live, hasValue: true)
        return stale.isEmpty ? value : TextCatalog.string("riding_reading_spoken", value, stale)
    }

    /// RidingFocus.Link for the moment, by riding mode's REC pill's own rule (RidingModel.status): connected only once the
    /// link is ready (not while a reconnect checks the owner, #758 r1 F02); reconnecting while it is on its way back.
    static func link(_ f: RideController.Facts, _ phase: ScooterConnection.Phase?) -> RidingFocus.Link {
        let ready = phase == .ready
        let reconnecting = !ready && phase.map { p -> Bool in
            switch p {
            case .reconnecting, .connecting, .searching, .checkingOwner, .opening, .waitingForBluetooth: return true
            default: return false
            }
        } ?? false
        return RidingFocus.link(ready: ready, reconnecting: reconnecting)
    }
}

/// Over every page: the short-ride Undo bar (ShortRideUndoBar: "Ride not saved, too short" and Undo, 8 seconds), and
/// a ride message for a moment.
struct RideOverlay: View {
    /// What this overlay shows: both (every page, at the foot), or riding mode's split: its messages at the foot and the
    /// Undo bar at the top, under the status bar (ShortRideUndoBar.show's atTop: MainActivity passes riding != null).
    enum Parts { case all, messages, undoAtTop }
    var parts: Parts = .all
    @EnvironmentObject private var model: AppModel
    var body: some View { OverlayContent(rides: model.rides, parts: parts) }
}

private struct OverlayContent: View {
    @ObservedObject var rides: RideController
    let parts: RideOverlay.Parts

    var body: some View {
        let top = parts == .undoAtTop
        VStack(spacing: 8) {
            if parts != .undoAtTop, let message = rides.message {
                Text(message.text)
                    .font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Capsule().fill(VoltPalette.raised))
                    .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("ride-message")
                    // Each message is its own view, so one replacing another while it shows (a control's failure over a
                    // ride refusal) appears, and is announced, too (#844 r1 F03).
                    .onAppear { RideMessageVoice.announce(message, from: rides) }
                    .id(message.serial)
            }
            // An offer made out of sight waits (ten minutes) for Volt to come back; its ~8 s start then.
            if parts != .messages, let offer = rides.undoOffer, offer.onScreen {
                UndoBar(offer: offer, remainingMs: { rides.undoBarRemainingMs() }, top: top, appeared: { rides.undoBarAppeared(offer.rideId) },
                        undo: { shownMs, assistive in rides.undoTapped(offer.rideId, shownMs: shownMs, assistive: assistive) },
                        expired: { rides.undoExpired(offer.rideId) })
                // One bar per ride: a VoiceOver focus kept on ride A's bar can't act on ride B's (#1080 r2 F02).
                .id(offer.rideId)
            }
        }
        // ShortRideUndoBar: at most 560 wide, 12 from the sides, and 12 from the foot (or from the status bar at the top).
        .frame(maxWidth: CGFloat(ShortRideUndoLayout.maxWidth))
        .padding(.horizontal, CGFloat(ShortRideUndoLayout.margin))
        .padding(top ? .top : .bottom, CGFloat(ShortRideUndoLayout.margin))
        // The bar's own transition times its arrival and departure (ShortRideUndoMotion); this only opens the change.
        .voltAnimation(ShortRideUndoMotion.enter, value: rides.undoOffer)
        .voltAnimation(.easeOut(duration: 0.2), value: rides.message)
    }
}

/// How a ride message is announced to VoiceOver (tests listen in): once, however many overlays draw it (the app's and a
/// sheet's; #852 r1).
@MainActor
enum RideMessageVoice {
    static var post: (String) -> Void = { UIAccessibility.post(notification: .announcement, argument: $0) }
    private static var last: (rides: ObjectIdentifier, serial: Int)?

    static func announce(_ message: RideController.Message, from rides: RideController) {
        let key = (rides: ObjectIdentifier(rides), serial: message.serial)
        if let last, last.rides == key.rides && last.serial == key.serial { return }
        last = key
        post(message.text)
    }
}

/// ShortRideUndoBar's sizes (dp): at most 560 wide, 12 from the window's edges, 16 of travel in and out.
enum ShortRideUndoLayout {
    static let maxWidth = 560, margin = 12, travel = 16
}

/// ShortRideUndoBar's motion (C24; Motion.floatIn and floatOut, Motion.java:1109-1134): it rises 16 into place over
/// ENTER_MS (260), the travel on STANDARD and the fade on FADE_IN, and sinks 16 while it fades out over EXIT_MS (150) on
/// FADE_OUT; with Reduce Motion it is simply there, then gone.
enum ShortRideUndoMotion {
    static let enterMs = 260, exitMs = 150
    /// Motion.STANDARD, FADE_IN and FADE_OUT's control points.
    static let standardCurve: [Double] = [0.2, 0, 0, 1], fadeInCurve: [Double] = [0, 0, 0.2, 1], fadeOutCurve: [Double] = [0.4, 0, 1, 1]

    private static func curve(_ c: [Double], _ ms: Int) -> Animation {
        .timingCurve(c[0], c[1], c[2], c[3], duration: Double(ms) / 1000)
    }
    static var enter: Animation { curve(standardCurve, enterMs) }

    static func transition(top: Bool, reduce: Bool) -> AnyTransition {
        if reduce { return .identity }
        let dy = CGFloat(top ? -ShortRideUndoLayout.travel : ShortRideUndoLayout.travel)
        return .asymmetric(
            insertion: AnyTransition.offset(y: dy).animation(VoltMotion.animation(curve(standardCurve, enterMs), reduce: reduce))
                .combined(with: AnyTransition.opacity.animation(VoltMotion.animation(curve(fadeInCurve, enterMs), reduce: reduce))),
            removal: AnyTransition.offset(y: dy).combined(with: .opacity)
                .animation(VoltMotion.animation(curve(fadeOutCurve, exitMs), reduce: reduce)))
    }
}

/// ShortRideUndoBar: the words (14) and Undo in a raised, outlined 16-corner bar at least 56 high, sliding up from the
/// foot, or down from the top in riding mode. Its Undo ignores touches and keys for ShortRideUndoGuard's 500 ms after the
/// bar appears, but not VoiceOver's or Switch Control's activation (#1080 F01; RideController.undoTapped). A bar shown
/// again late in its time stays until a moment after its fresh guard (RideController.undoBarAppeared, #1080 F02).
struct UndoBar: View {
    let offer: RideController.UndoOffer
    /// How long the bar still shows (RideController.undoBarRemainingMs): read again when its wait ends, since a bar
    /// shown again late may have moved it.
    let remainingMs: () -> Int64
    let top: Bool
    /// This bar appeared: the rides' clock (ms) at that moment (RideController.undoBarAppeared).
    let appeared: () -> Int64
    /// Undo tapped, with when this bar appeared and whether by VoiceOver or Switch Control.
    let undo: (Int64, Bool) -> Void
    let expired: () -> Void
    /// Whether an accessibility activation comes from VoiceOver or Switch Control, which skip the guard (#1080 F01). Full
    /// Keyboard Access and Voice Control keep it, as Android's keys do. Tests stand in for the running screen reader.
    static var assistive: () -> Bool = { UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning }
    /// When this bar appeared (the rides' clock): the tap guard counts from here, or from its offer's start if later.
    /// Until it is stamped every tap counts as one on the arriving bar.
    @State private var appearedMs: Int64 = .max
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Text(L.rideNotSavedShort).font(VoltTypeSpec(.regular, 14, .body).font).foregroundStyle(VoltPalette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button(L.undo) { undo(appearedMs, false) }
                .font(VoltType.button.font).foregroundStyle(VoltPalette.text)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
                .accessibilityIdentifier("short_ride_undo_button")
                // VoiceOver's double-tap and Switch Control arrive here (TalkBack's ACTION_CLICK on Android).
                .accessibilityAction { undo(appearedMs, UndoBar.assistive()) }
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
        .frame(minHeight: 56)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.raised).shadow(radius: 6, y: 2))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
        .transition(ShortRideUndoMotion.transition(top: top, reduce: reduceMotion))
        .accessibilityIdentifier("short_ride_undo")
        .onAppear { appearedMs = appeared() }
        .task(id: offer) {
            UIAccessibility.post(notification: .announcement, argument: L.rideNotSavedShort)
            // Waits out the bar's time, read again on waking: a bar shown again late may have moved it (#1080 F02).
            while !Task.isCancelled {
                let left = remainingMs()
                if left <= 0 { expired(); return }
                try? await Task.sleep(nanoseconds: UInt64(left) * 1_000_000)
            }
        }
    }
}
