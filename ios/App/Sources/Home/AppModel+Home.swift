// Clean Home's model side (HubSubjects.summary, HomeQuickActions' storage, CleanHomeScreen's quick actions): the
// subjects' one-line summaries from the connection, and the four quick actions per scooter under Android's key
// home_quick_v1_<profile id> (the saved scooter's id). The stored four are never rewritten because the iPhone lacks
// something: they travel in a backup and come back to Android intact. A simulation keeps its four in memory only.

import Foundation
import ObjectiveC
import VoltKit

extension AppModel {
    // MARK: Subjects (HubSubjects.summary)

    /// The connection Home shows: the simulation while one runs, else the active scooter's.
    var homeConnection: ScooterConnection? {
        guard let c = connection else { return nil }
        if c.isSimulated { return c }
        return c.scooterID == activeScooter?.id ? c : nil
    }

    /// A control offered as an ordinary row (not only as a Lab try) and its value as the row reads it (live, else last seen).
    private func ordinaryRow(_ key: String) -> ControlPanel.Row? {
        homeConnection?.controls.sections.lazy.flatMap(\.rows).first { $0.key == key && $0.kind != .experimental }
    }

    func batterySummary() -> String? {
        guard let c = homeConnection else { return nil }
        let r = c.readings
        let percent: Int? = r.batteryLive ? r.batteryPercent : nil
        let limitRow = ordinaryRow("charge_limit")
        // HubSubjects.chargeLimit through ordinaryValue: a value the model's variant doesn't define (the OEM limit's 0)
        // is unknown, never "Limit 0%" (HubSummaries.known), then 0-100 only.
        let variant: FeatureVariant? = c.session?.decision("charge_limit").variant
        let known: Int? = HubSummaries.known(variant, limitRow?.current)
        let limit: Int? = known.flatMap { (0...100).contains($0) ? $0 : nil }
        guard let b = HubSummaries.battery(limitOffered: limitRow != nil, limit: limit, level: percent, charging: r.charging) else { return nil }
        return HubSummaryText.battery(b)
    }

    func controlsSummary() -> String? {
        guard let c = homeConnection, c.phase == .ready else { return nil }
        guard let cruise = HubSummaries.cruise(ordinaryRow("cruise_control")?.current) else { return nil }
        guard c.readings.driveModeLive, let mode = HubSummaries.driveMode(c.readings.driveMode) else { return nil }
        return HubSummaryText.controls(mode: mode, cruiseOn: cruise)
    }

    func lightsSummary() -> String? {
        guard homeConnection != nil else { return nil }
        let auto = ordinaryRow("auto_sensor")
        guard let l = HubSummaries.lights(autoOffered: auto != nil, tailLight: ordinaryRow("headlight")?.current, autoSensor: auto?.current) else { return nil }
        return HubSummaryText.lights(l)
    }

    /// Security's summary needs the PIN and proximity unlock states, which the iPhone doesn't read yet: none (never a guess).
    func securitySummary() -> String? { nil }

    func serviceSummary() -> String? {
        guard let s = maintenance.summary(maintenanceScope) else { return nil }
        return ServiceHomeTileSummary.line(s)
    }

    func serviceDue() -> Bool { maintenance.summary(maintenanceScope)?.dot == true }

    /// The connection's saved scooter's lastConnected (Home's last seen takes the newer of it and the readings' time); 0
    /// for a simulation or none.
    func profileLastConnectedMs(_ c: ScooterConnection) -> Int64 {
        guard !c.isSimulated, let id = c.scooterID else { return 0 }
        return AppBackupStorage.profileLastConnected(defaults: settings, id)
    }

    /// A ride's time so far, never negative, saturating: a start no phone could have written never overflows Home's
    /// refresh (#827 r1). An unset start (0, as the replay reads an impossible one) is unknown: the time the recording
    /// itself counted, `recorded`, stands instead (#867 r2).
    static func elapsedMs(now: Int64, start: Int64, recorded: Int64 = 0) -> Int64 {
        guard DisplayTime.shows(start) else { return max(0, recorded) }
        let (difference, overflow) = now.subtractingReportingOverflow(start)
        if overflow { return start < 0 ? Int64.max : 0 }
        return max(0, difference)
    }

    /// CleanSubjects.scanRides: the finished ride that ended last (the greatest shownEndWallMs; the first of equals),
    /// not the one that started last. An end no phone could have written counts as the earliest (#846 r1), so a damaged
    /// ride never stands in for the last one. With `now`, so does an end later than now by more than futureEndMarginMs
    /// (a clock set back, a damaged row: #867 r1). With `start` (Just back), ends within the margin of the latest are a
    /// near-tie that the newest start breaks (the first of equals), as Android's Just back takes the newest ride (#867 r2).
    static func endedLast<T>(_ rides: [T], active: (T) -> Bool, end: (T) -> Int64, now: Int64? = nil,
                             start: ((T) -> Int64)? = nil, dismissed: ((T) -> Bool)? = nil) -> T? {
        func bounded(_ ride: T) -> Int64 { let e = end(ride); return shownEnd(e, now: now) ? e : Int64.min }
        var best: T?
        for ride in rides where !active(ride) {
            if let b = best, bounded(ride) <= bounded(b) { continue }
            best = ride
        }
        guard let start, let latest = best.map(bounded), latest != Int64.min else { return best }
        // The ride ending last started "after" its end (the clock went back during it): its start can't be compared, so
        // no tie is broken against it and it stays, rather than an older ride ending just before it (#904 r1). Unless
        // its Just back was already closed: after the clock went back again, a ride just saved can end before it, within
        // the margin, and then the near-tie decides, so the new ride gets its Just back (#918 F01).
        if let b = best, start(b) > end(b), dismissed?(b) != true { return b }
        let floor = latest.subtractingReportingOverflow(futureEndMarginMs)
        let near = floor.overflow ? Int64.min : floor.partialValue
        var newest: T?
        // A start later than its own end is no evidence of a newer ride: it never wins the tie (#895 r1).
        for ride in rides where !active(ride) && bounded(ride) >= near && start(ride) <= end(ride) {
            if let n = newest, start(ride) <= start(n) { continue }
            newest = ride
        }
        return newest ?? best
    }

    /// How far past now a ride's end may be and still count (a little clock drift between writing and reading).
    static let futureEndMarginMs: Int64 = 60_000

    /// A ride's end Home may show: one a phone could have written, and (with `now`) not later than now by more than the
    /// margin.
    static func shownEnd(_ end: Int64, now: Int64?) -> Bool {
        guard DisplayTime.shows(end) else { return false }
        guard let now else { return true }
        let (limit, overflow) = now.addingReportingOverflow(futureEndMarginMs)
        return overflow || end <= limit
    }

    func rideSummary(now: Date = Date()) -> String? {
        if let active = rides.active {
            let elapsed = AppModel.elapsedMs(now: Int64(now.timeIntervalSince1970 * 1000), start: active.startWallMs, recorded: active.elapsedMs)
            return HubSummaryText.rideRecording(RideFormat.clock(elapsed))
        }
        guard rides.history == .loaded else { return nil }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        guard let last = AppModel.endedLast(rides.rides, active: \.active, end: \.shownEndWallMs, now: nowMs) else { return HubSummaryText.rideNone }
        // CleanSubjects.rideSummary: no line for a ride with no distance; one decimal (the rides list has two).
        guard let km = last.distanceKm, km.isFinite else { return nil }
        // An end no phone could have written has no day to say: no line (#846 r1).
        guard AppModel.shownEnd(last.shownEndWallMs, now: nowMs) else { return nil }
        let distance = RideText.distance(km, units: UnitPreferences.units(), decimals: 1).text
        let end = Date(timeIntervalSince1970: Double(last.shownEndWallMs) / 1000)
        let calendar = Calendar.current
        if calendar.isDateInToday(end) { return HubSummaryText.rideLastToday(distance) }
        if calendar.isDateInYesterday(end) { return HubSummaryText.rideLastYesterday(distance) }
        let date = end.formatted(.dateTime.month(.abbreviated).day().locale(AppSettingsState.displayLocale))
        return HubSummaryText.rideLastOn(distance, date)
    }

    // MARK: Quick actions (HomeQuickActions, HomeQuickDefaults)

    /// The scooter Home's defaults follow: the open session's model, else the saved scooter's advertised one.
    var homeDescriptor: DeviceDescriptor? {
        if let d = homeConnection?.session?.descriptor { return d }
        // A simulation that ended keeps its model (Android: the simulated one while simulating decides the photo).
        if homeConnection?.isSimulated == true {
            return DeviceDescriptor.of(serial: nil, advertisedPid: SimulationScene.advertisedPid, advertisedWallMs: 1)
        }
        return activeScooterDescriptor
    }

    /// The saved active scooter's model as its profile records it (BleController.descriptor offline), or nil with none.
    var activeScooterDescriptor: DeviceDescriptor? {
        guard let saved = activeScooter else { return nil }
        let pid = saved.advertisedPid
        return DeviceDescriptor.of(serial: saved.serial, advertisedPid: pid, advertisedWallMs: pid.isEmpty ? 0 : 1)
    }

    /// The four Home shows: the stored ones (or the defaults) as HomeQuickActions.load reads them.
    func homeQuickIDs() -> [String] {
        let defaults = HomeQuickActions.defaults(for: homeDescriptor)
        if homeConnection?.isSimulated == true { return HomeQuickActions.load(homeQuickSimulation, defaults) }
        guard let id = activeScooter?.id else { return HomeQuickActions.load(nil, defaults) }
        return HomeQuickActions.load(settings.string(forKey: HomeQuickActions.key(id.uuidString)), defaults)
    }

    /// Edit Home's save: this scooter's four (a simulation's stay in memory, never a real scooter's).
    func saveHomeQuick(_ ids: [String]) {
        objectWillChange.send()
        if homeConnection?.isSimulated == true { homeQuickSimulation = HomeQuickActions.encode(ids); return }
        guard let id = activeScooter?.id else { return }
        settings.set(HomeQuickActions.encode(ids), forKey: HomeQuickActions.key(id.uuidString))
    }

    private static var simulationQuickKey: UInt8 = 0
    /// The simulation's four, in memory (on this model object: no stored property needed in AppModel.swift).
    var homeQuickSimulation: String? {
        get { objc_getAssociatedObject(self, &AppModel.simulationQuickKey) as? String }
        set { objc_setAssociatedObject(self, &AppModel.simulationQuickKey, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }

    /// The battery card's two overview readings (HomeReadings, Settings › Home style): this scooter's, a simulation's in
    /// memory, or the defaults (Odometer, Drive mode).
    func homeReadingKeys() -> [String] {
        if homeConnection?.isSimulated == true { return homeReadingsSimulation ?? HomeReadings.defaults }
        guard let id = activeScooter?.id else { return HomeReadings.defaults }
        return HomeReadings.load({ [settings] in settings.string(forKey: $0) }, id.uuidString)
    }

    /// Picks a reading for a slot (a reading the other slot shows changes places with this slot's).
    func chooseHomeReading(_ slot: Int, _ key: String) {
        objectWillChange.send()
        let next = HomeReadings.choose(homeReadingKeys(), slot, key)
        if homeConnection?.isSimulated == true { homeReadingsSimulation = next; return }
        guard let id = activeScooter?.id else { return }
        settings.set(next[0], forKey: HomeReadings.key(0, id.uuidString))
        settings.set(next[1], forKey: HomeReadings.key(1, id.uuidString))
    }

    /// forgetHomeReadings: Settings › Home style's two go back to the stock pair (Odometer, Drive mode).
    func forgetHomeReadings() {
        objectWillChange.send()
        if homeConnection?.isSimulated == true { homeReadingsSimulation = nil; return }
        guard let id = activeScooter?.id else { return }
        settings.removeObject(forKey: HomeReadings.key(0, id.uuidString))
        settings.removeObject(forKey: HomeReadings.key(1, id.uuidString))
    }

    /// MainActivity.renameScooter: the scooter Home shows gets the typed name (no longer a restore's default name), and
    /// Home's header follows at once (Android rebuilds Home); false with no scooter saved, or in the simulation, whose
    /// scooter isn't a saved one (#813 r1 F02).
    func renameActiveScooter(_ name: String) -> Bool {
        guard connection?.isSimulated != true, var s = activeScooter else { return false }
        s.name = name
        store.put(s)
        AppBackupStorage.nameTyped(defaults: settings, s.id)
        if let c = connection, c.scooterID == s.id { c.renamed(displayName(s)) }
        objectWillChange.send()
        return true
    }

    private static var simulationReadingsKey: UInt8 = 0
    var homeReadingsSimulation: [String]? {
        get { objc_getAssociatedObject(self, &AppModel.simulationReadingsKey) as? [String] }
        set { objc_setAssociatedObject(self, &AppModel.simulationReadingsKey, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }
}
