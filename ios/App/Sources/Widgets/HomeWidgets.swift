// The home-screen widgets' writer (VoltLive's Battery overview, Charging and Lock bar widgets). Android has none; the
// owner picked these looks (work/council/owner-pages/ios-home-widgets-options.html: 1A, 2A, 3A and the Lock Screen
// accessories). A widget never talks to the scooter: it draws what Volt last heard, written here for it.
//
// - What: the active scooter's last known battery (Widgets Home's battery cell), charging (Clean Home's charging view)
//   and lock state, in Home's own words and numbers (DashboardState, BatteryCellLook, ChargingDisplay, the lock bar's
//   words), with "last seen" as Home says it. Only the active scooter's, and never a simulation's: a simulated
//   connection writes nothing of its own and leaves the real scooter's snapshot as it was, but for the saved scooter's
//   own name and photo, which follow an edit made meanwhile.
// - Where: the App Group's container, two files only (the snapshot and the model's photo). A switch to another scooter,
//   or forgetting or releasing the active one, clears both before anything else is written.
// - When: a change of what the widgets show as state (the link, charging, the lock, the scooter, the words) is written
//   at once; readings alone (the level, the time to full) at most every `readingsGapMs`; while the link is up, again
//   every `heartbeatMs` so the readings stay current (they turn last known `freshMs` after a write); and as Volt leaves
//   the screen. When the real link goes (dropped for a simulation or Back up & restore, or lost), the last snapshot is
//   written again as last seen, at once. Each write reloads the widgets' timelines. iOS budgets reloads made while Volt
//   is in the background (tens a day; those made in front don't count), so there readings and the heartbeat wait
//   `backgroundGapMs` and stay current `backgroundFreshMs`: an overnight charge is about 25 reloads.

import Combine
import Foundation
import UIKit
import VoltKit
import WidgetKit

final class HomeWidgets {
    static let readingsGapMs: Int64 = 120_000
    static let heartbeatMs: Int64 = 600_000
    static let freshMs: Int64 = 900_000
    /// In the background: readings and the heartbeat at most every 20 minutes, each current for 25.
    static let backgroundGapMs: Int64 = 1_200_000
    static let backgroundFreshMs: Int64 = 1_500_000
    /// The lock state's own freshness: a minute past the background heartbeat (so it doesn't flip to last seen between
    /// beats), not the readings' 25, and never longer than theirs (15 in front).
    static let lockFreshMs: Int64 = backgroundGapMs + 60_000

    let folder: URL
    private weak var model: AppModel?
    /// Tests: the clock, and the reloads asked for.
    var now: () -> Date = { Date() }
    var reload: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    /// Where willResignActive comes from (tests: their own center, so the rest of the app never hears their post).
    var notifications: NotificationCenter = .default
    /// Whether Volt is in front (reloads then don't count against iOS's budget).
    var inFront: () -> Bool = { UIApplication.shared.applicationState == .active }
    private(set) var written: VoltWidgetSnapshot?
    private var writtenMs: Int64 = 0
    private var writtenFor: UUID?
    /// The battery as the parked view draws it, kept with each write: a dropped link's last-seen copy shows it (not
    /// Charging), as Home does once the link is gone.
    private var writtenParked: VoltWidgetSnapshot.Battery?
    private var photoKey: String?
    private var watches: [AnyCancellable] = []
    private var queued = false
    private var stopped = false

    init(model: AppModel, folder: URL) {
        self.model = model
        self.folder = folder
        writtenFor = model.activeScooter?.id
    }

    /// Follows the model and its connection, as the Live Activity does.
    func watch() {
        guard let model else { return }
        watches = [model.objectWillChange.sink { [weak self] _ in self?.changed() },
                   model.$connection.map { $0?.objectWillChange.map { _ in () }.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher() }
                       .switchToLatest().sink { [weak self] in self?.changed() },
                   notifications.publisher(for: UIApplication.willResignActiveNotification)
                       .sink { [weak self] _ in self?.refresh(force: true, leaving: true) }]
        changed()
    }

    /// The model is being replaced (AppSession.restart): this writer writes nothing more.
    func stop() {
        stopped = true
        watches = []
    }

    /// Something changed: looked at once the change has landed (coalesced).
    func changed() {
        guard !queued, !stopped else { return }
        queued = true
        DispatchQueue.main.async { [weak self] in self?.queued = false; self?.refresh() }
    }

    /// Writes what the widgets should show, when it differs enough from what they show (or `force`). `leaving`: Volt is
    /// going to the background (willResignActive, where UIKit still says active): the write lasts as the background's do,
    /// since the next one waits the background's heartbeat.
    func refresh(force: Bool = false, leaving: Bool = false) {
        guard let model, !stopped else { return }
        let active = model.activeScooter
        // Another scooter (or none): the old one's snapshot goes first, so a widget never shows one scooter as another.
        if active?.id != writtenFor {
            clear()
            writtenFor = active?.id
        }
        guard let active else { return }
        let date = now()
        let nowMs = Int64(date.timeIntervalSince1970 * 1000)
        guard let c = model.connection, c.scooterID == active.id, !c.isSimulated else {
            guard var last = written else { return }
            var due = false
            // The real link is gone (a simulation or Back up & restore dropped it): what was current is last seen now.
            if last.freshUntil != nil {
                last = HomeWidgets.lastSeen(last, parked: writtenParked, at: date)
                due = true
            }
            // The saved scooter's own name and photo follow it meanwhile (Edit scooter's name or model answer, in a
            // simulation too, #977 r1 F05); the simulation's own readings never reach the widgets.
            let name = model.displayName(active), label = HomeWidgets.photoLabel(active), pictured = photo(for: active)
            if last.name != name || last.photoLabel != label || last.photo != pictured {
                last.name = name
                last.photoLabel = label
                last.photo = pictured
                due = true
            }
            // A forced write (Volt leaving) words the kept snapshot in the language shown now: a language switch
            // meanwhile reaches the lock's words, the titles, "last seen" and the percent sign (#1036 r1 F07).
            if force {
                let reworded = HomeWidgets.reworded(last)
                if reworded != last { last = reworded; due = true }
            }
            if due { write(last, nowMs: nowMs) }
            return
        }
        let front = !leaving && inFront()
        let state = DashboardState(c, profileLastConnectedMs: model.profileLastConnectedMs(c))
        let raw = HomeWidgets.rawPercent(c)
        let next = HomeWidgets.snapshot(state, name: model.displayName(active), rawPercent: raw,
                                        photo: photo(for: active), photoLabel: HomeWidgets.photoLabel(active), now: date,
                                        freshForMs: front ? HomeWidgets.freshMs : HomeWidgets.backgroundFreshMs)
        if HomeWidgets.due(written, next, sinceMs: nowMs - writtenMs, inFront: front) == .none && !force { return }
        writtenParked = HomeWidgets.batteryPart(state, rawPercent: raw, charging: false)
        write(next, nowMs: nowMs)
    }

    /// The last current snapshot once the link is gone: last seen at `date`, and not charging as far as Volt knows (the
    /// parked view, `parked`, as Home shows a lost link).
    static func lastSeen(_ last: VoltWidgetSnapshot, parked: VoltWidgetSnapshot.Battery?, at date: Date) -> VoltWidgetSnapshot {
        var down = last
        down.freshUntil = nil
        down.lockFreshUntil = nil
        down.written = date
        if down.charging != nil {
            down.charging = nil
            if let parked { down.battery = parked }
        }
        down.seen = seenParts(date, now: date)
        return down
    }

    enum Due: Equatable { case none, readings, state }

    /// Whether `next` should be written over `last`: a change of state at once, readings alone after `readingsGapMs`, and
    /// with the link up a renewal every `heartbeatMs`; in the background both wait `backgroundGapMs`.
    static func due(_ last: VoltWidgetSnapshot?, _ next: VoltWidgetSnapshot, sinceMs: Int64, inFront: Bool = true) -> Due {
        guard let last else { return .state }
        if stateKey(last) != stateKey(next) { return .state }
        let gap = inFront ? readingsGapMs : backgroundGapMs, beat = inFront ? heartbeatMs : backgroundGapMs
        if readingsKey(last) != readingsKey(next) && sinceMs >= gap { return .readings }
        if next.freshUntil != nil && sinceMs >= beat { return .readings }
        return .none
    }

    /// What the widgets show as state: the scooter, the link, charging, the lock, the words and the photo, and which
    /// values are kept ones. "Last seen" counts only with the link down (fixed then): up, it is the current minute,
    /// which would be a write (and a reload) every minute.
    private static func stateKey(_ s: VoltWidgetSnapshot) -> [String] {
        [s.name, s.freshUntil == nil ? "down" : "up", s.charging == nil ? "parked" : "charging", s.charging?.pill.first ?? "",
         s.charging?.timeTag ?? "", s.charging?.timeLabel.first ?? "", s.lock.state.rawValue, s.lock.words, s.lock.live == false ? "kept" : "",
         s.words.battery, s.photo ? "photo" : "", s.freshUntil == nil ? (s.seen.first?.rungs.first ?? "") : "",
         s.battery.amount == "—" ? "none" : "level", s.battery.live == false ? "kept" : ""]
    }

    private static func readingsKey(_ s: VoltWidgetSnapshot) -> [String] {
        [s.battery.amount, s.battery.line.first ?? "", s.charging?.timeValue.first ?? ""]
    }

    private func write(_ snapshot: VoltWidgetSnapshot, nowMs: Int64) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? VoltWidgetStore.encode(snapshot) else { return }
        do {
            try data.write(to: folder.appendingPathComponent(VoltWidgetStore.snapshotFile), options: .atomic)
        } catch { return }
        written = snapshot
        writtenMs = nowMs
        reload()
    }

    /// Both files gone (another scooter, forgotten, released); the widgets then show that no scooter is chosen.
    func clear() {
        let fm = FileManager.default
        let had = written != nil || fm.fileExists(atPath: folder.appendingPathComponent(VoltWidgetStore.snapshotFile).path)
        try? fm.removeItem(at: folder.appendingPathComponent(VoltWidgetStore.snapshotFile))
        try? fm.removeItem(at: folder.appendingPathComponent(VoltWidgetStore.photoFile))
        written = nil
        writtenMs = 0
        photoKey = nil
        if had { reload() }
    }

    /// Both files gone with no writer to do it (a restore whose new model has none): the shared container's, never in
    /// tests (theirs is a temporary folder of their own).
    static func clearContainer() {
        guard NSClassFromString("XCTestCase") == nil, let folder = VoltWidgetStore.container() else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(VoltWidgetStore.snapshotFile))
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(VoltWidgetStore.photoFile))
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The model's photo in the container (written once per model), downscaled for a widget; false without one.
    private func photo(for s: SavedScooter) -> Bool {
        let d = HomeWidgets.descriptor(s)
        guard let file = ScooterPhotoFiles.file(for: d) else {
            if photoKey != nil { try? FileManager.default.removeItem(at: folder.appendingPathComponent(VoltWidgetStore.photoFile)); photoKey = nil }
            return false
        }
        if photoKey == file { return true }
        guard let image = ParkedPhoto.image(for: d), let png = HomeWidgets.downscaled(image, width: 360).pngData() else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? png.write(to: folder.appendingPathComponent(VoltWidgetStore.photoFile), options: .atomic)) != nil else { return false }
        photoKey = file
        return true
    }

    static func descriptor(_ s: SavedScooter) -> DeviceDescriptor? { s.descriptor }

    static func photoLabel(_ s: SavedScooter) -> String { ParkedPhoto.label(for: descriptor(s)) }

    static func downscaled(_ image: UIImage, width: CGFloat) -> UIImage {
        guard image.size.width > width, image.size.width > 0 else { return image }
        let size = CGSize(width: width, height: (image.size.height * width / image.size.width).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// The level as reported, unrounded (BatteryWidget's percent), so the widget rounds it as Home does.
    static func rawPercent(_ c: ScooterConnection) -> Double? {
        c.readings.groups.lazy.flatMap(\.metrics).first { $0.key == "battery_percent" }?.numericValue
    }

    /// The snapshot from Home's own state: the battery cell (BatteryWidget), the charging view (ChargingDisplay), the
    /// lock bar's words, and "last seen" as Home says it, ahead to the day it changes.
    static func snapshot(_ state: DashboardState, name: String, rawPercent: Double?, photo: Bool, photoLabel: String,
                         now: Date, freshForMs: Int64 = freshMs) -> VoltWidgetSnapshot {
        let battery = batteryPart(state, rawPercent: rawPercent, charging: state.r.charging == true)
        let live = state.live
        // Heard now while the link is up; else when Volt last heard it (Home's own last seen).
        let heard: Date? = live ? now : state.lastSeen
        return VoltWidgetSnapshot(
            written: now,
            freshUntil: live ? now.addingTimeInterval(Double(freshForMs) / 1000) : nil,
            name: name, battery: battery,
            charging: state.charging.map { chargingPart($0, preferred: state.chargeTimePreferred, spoken: battery.spoken,
                                                        spokenStale: battery.spokenStale) },
            lock: lockPart(state.lockBar),
            seen: heard.map { seenParts($0, now: now) } ?? [],
            photo: photo, photoLabel: photoLabel,
            words: words(),
            lockFreshUntil: live ? now.addingTimeInterval(Double(min(freshForMs, lockFreshMs)) / 1000) : nil)
    }

    /// The widgets' own words (the cells' titles, the dash, "last known") in the language shown now.
    static func words() -> VoltWidgetSnapshot.Words {
        VoltWidgetSnapshot.Words(battery: TextCatalog.string("dashboard_battery"), charging: TextCatalog.string("dashboard_charging"),
                                 lock: TextCatalog.string("dashboard_model_type_lockbar"),
                                 lockOpens: TextCatalog.string("dashboard_model_type_lockbar"), none: L.noReading, lastKnown: L.lastKnown)
    }

    /// A kept snapshot (the real scooter's, while a simulation or no link runs) worded again in the language shown now,
    /// from what it holds: the lock's words by its state, the titles, "last seen" from when it was heard (as written
    /// then), the level's percent sign, and the range line with VoiceOver's sentences from their source (#1036 r2 F03;
    /// an older snapshot without one keeps its line and sentences). The charging view's words wait for the next real
    /// snapshot.
    static func reworded(_ s: VoltWidgetSnapshot) -> VoltWidgetSnapshot {
        var out = s
        out.words = words()
        out.lock.words = lockWords(s.lock.state)
        if let heard = s.seen.first?.from { out.seen = seenParts(heard, now: s.written) }
        if let level = s.battery.percent {
            let parts = BatteryCellLook.percentParts(BatteryCellLook.rounded(level))
            out.battery.before = parts.before
            out.battery.unit = parts.unit
        } else {
            out.battery.amount = L.noReading
        }
        if let source = s.battery.source {
            let range = rangeRungs(source)
            out.battery.line = line(range, charging: source.charging)
            out.battery.spoken = spoken(s.battery.percent, range: range, rangeLive: source.rangeLive, charging: source.charging, live: true)
            out.battery.spokenStale = spoken(s.battery.percent, range: range, rangeLive: source.rangeLive, charging: source.charging,
                                             live: false)
        }
        return out
    }

    /// The range line's rungs as Home's battery card says them, from a battery part's source ([] with no range).
    static func rangeRungs(_ source: VoltWidgetSnapshot.Source) -> [String] {
        guard let km = source.rangeKm else { return [] }
        let range = ReadingValue(number: nil, unit: "", raw: km, live: source.rangeLive)
        return DashboardReadings.shownRange(range, units: source.units).text.map(BatteryCellLook.rangeRungs) ?? []
    }

    /// The battery cell's line: Charging while charging, else the range's rungs.
    static func line(_ range: [String], charging: Bool) -> [String] {
        charging ? [BatteryCellLook.line(charging: true, detail: "")] : range
    }

    /// The battery cell's part (BatteryWidget): the level, its words and colours, charging or `charging: false` (the
    /// parked view's range).
    static func batteryPart(_ state: DashboardState, rawPercent: Double?, charging: Bool) -> VoltWidgetSnapshot.Battery {
        let r = state.r
        let percent: Double? = r.batteryPercent == nil ? nil : (rawPercent ?? r.batteryPercent.map(Double.init))
        let range = r.range.text.map(BatteryCellLook.rangeRungs) ?? []
        let level = BatteryCellLook.level(percent)
        let parts = level.map { BatteryCellLook.percentParts(BatteryCellLook.rounded($0)) } ?? (before: "", amount: L.noReading, unit: "")
        func paints(_ live: Bool, dark: Bool) -> VoltWidgetSnapshot.Paints {
            let p = BatteryCellLook.paints(percent, charging: charging, live: live, dark: dark)
            return VoltWidgetSnapshot.Paints(track: p.track, texture: p.texture, fill: p.fill, border: p.border, inkInside: p.inkInside, inkAbove: p.inkAbove)
        }
        return VoltWidgetSnapshot.Battery(
            percent: level, before: parts.before, amount: parts.amount, unit: parts.unit,
            line: line(range, charging: charging),
            light: paints(true, dark: false), dark: paints(true, dark: true),
            lightStale: paints(false, dark: false), darkStale: paints(false, dark: true),
            spoken: spoken(percent, range: range, rangeLive: r.range.live, charging: charging, live: true),
            spokenStale: spoken(percent, range: range, rangeLive: r.range.live, charging: charging, live: false),
            live: r.batteryLive,
            source: VoltWidgetSnapshot.Source(rangeKm: r.range.text == nil ? nil : r.range.raw, units: state.units,
                                              rangeLive: r.range.live, charging: charging))
    }

    /// The battery as Home's cell says it (BatteryCellView): the range with its own freshness, so a kept range beside a
    /// current level is said "last known", and with no level a kept range takes the stale sentence.
    static func spoken(_ percent: Double?, range: [String], rangeLive: Bool, charging: Bool, live: Bool) -> String {
        BatteryCellLook.spoken(percent, detail: BatteryCellView.spokenDetail(range, live: rangeLive, levelLive: live),
                               charging: charging, live: live, detailLive: rangeLive)
    }

    /// The charging view's part, with the time Home shows (its chosen reading, ChargingHero's shownIndex) and that
    /// time's chip (Low current).
    static func chargingPart(_ d: ChargingDisplay, preferred: Int, spoken: String, spokenStale: String? = nil) -> VoltWidgetSnapshot.Charging {
        let time = d.readings.isEmpty ? nil : d.readings[min(d.shownIndex(preferred: preferred), d.readings.count - 1)]
        let words = [d.pillRungs.first, time.map { ($0.labels.first ?? "") + " " + $0.value }, time?.tag].compactMap { $0 }
        return VoltWidgetSnapshot.Charging(pill: d.pillRungs, pillKind: d.pill.rawValue, level: d.level, limit: d.limit,
                                           timeLabel: time?.labels ?? [], timeValue: time.map { $0.valueRungs.isEmpty ? [$0.value] : $0.valueRungs } ?? [],
                                           timeMuted: time?.muted ?? false, timeTag: time?.tag,
                                           spoken: (words + [spoken]).filter { !$0.isEmpty }.joined(separator: ", "),
                                           spokenStale: spokenStale.map { (words + [$0]).filter { !$0.isEmpty }.joined(separator: ", ") })
    }

    /// The lock bar's state as last known: Locked, Unlocked, or the dash (never guessed; SettingTileWords.lock).
    static func lockPart(_ bar: ControlPanel.LockBar) -> VoltWidgetSnapshot.Lock {
        switch bar.state {
        case .locked: return .init(state: .locked, words: lockWords(.locked), live: bar.live)
        case .unlocked: return .init(state: .unlocked, words: lockWords(.unlocked), live: bar.live)
        case .unknown: return .init(state: .unknown, words: lockWords(.unknown), live: bar.live)
        }
    }

    /// A lock state's words: Locked, Unlocked or the dash.
    static func lockWords(_ state: VoltWidgetSnapshot.Lock.State) -> String {
        switch state {
        case .locked: return L.locked
        case .unlocked: return L.unlocked
        case .unknown: return L.noReading
        }
    }

    /// "Last seen 9:41 PM" (and "9:41 PM" alone) from `heard` on, then as it reads after the next midnight
    /// ("04 DEC · 9:41 PM"); the words never change after that (DisplayTime.recent).
    static func seenParts(_ heard: Date, now: Date, zone: TimeZone = .current) -> [VoltWidgetSnapshot.Seen] {
        func rungs(at date: Date) -> [String] {
            let when = DashboardState.lastSeenText(heard, now: date, zone: zone)
            return when.isEmpty ? [] : [TextCatalog.string("dashboard_last_seen", when), when]
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var parts = [VoltWidgetSnapshot.Seen(from: heard, rungs: rungs(at: max(now, heard)))]
        if let midnight = calendar.nextDate(after: heard, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime) {
            let later = rungs(at: midnight)
            if later != parts[0].rungs { parts.append(.init(from: midnight, rungs: later)) }
        }
        return parts.filter { !$0.rungs.isEmpty }
    }
}

/// Volt's own links (volt://, VoltIdentifiers.urlScheme): the Lock bar widget's tap opens Home, where the lock bar is. A
/// link only ever navigates: it never locks, unlocks or writes anything, and a link Volt doesn't know is ignored.
final class VoltLinks: ObservableObject {
    static let shared = VoltLinks()
    enum Place: Equatable { case homeLock }
    static let homeLock = VoltIdentifiers.homeLockURL
    /// Bumped by each link the root should follow; Home's root watches it.
    @Published private(set) var request: (place: Place, serial: Int)?
    private var serial = 0

    static func place(_ url: URL) -> Place? {
        guard isVolts(url), url.host?.lowercased() == "home", url.path == "/lock",
              url.query == nil, url.fragment == nil else { return nil }
        return .homeLock
    }

    /// True when `url` has Volt's own scheme.
    static func isVolts(_ url: URL) -> Bool {
        let scheme = VoltIdentifiers.urlScheme.lowercased()
        return !scheme.isEmpty && url.scheme?.lowercased() == scheme
    }

    /// True when `url` is Volt's own (followed or ignored here); false for anything else.
    @discardableResult
    func open(_ url: URL) -> Bool {
        guard VoltLinks.isVolts(url) else { return false }
        guard let place = VoltLinks.place(url) else { return true }
        serial += 1
        request = (place, serial)
        return true
    }

    /// Where a followed link leaves the app: Home (the page stack emptied; the lock bar is Home's), with riding mode's
    /// full-screen cover closed over it, as the rider's own Back closes it.
    static func follow(_ place: Place, router: Router, riding: RidingHost = .shared) {
        switch place {
        case .homeLock:
            if riding.model != nil { riding.riderClosed() }
            router.path = []
        }
    }
}
