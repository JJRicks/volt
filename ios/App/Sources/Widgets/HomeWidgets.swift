// The home-screen widgets' writer (VoltLive's Battery overview, Charging and Lock bar widgets). Android has none; the
// owner picked these looks (work/council/owner-pages/ios-home-widgets-options.html: 1A, 2A, 3A and the Lock Screen
// accessories). A widget never talks to the scooter: it draws what Volt last heard, written here for it.
//
// - What: the active scooter's last known battery (Widgets Home's battery cell), charging (Clean Home's charging view)
//   and lock state, in Home's own words and numbers (DashboardState, BatteryCellLook, ChargingDisplay, the lock bar's
//   words), with "last seen" as Home says it. Only the active scooter's, and never a simulation's: a simulated
//   connection writes nothing and leaves the real scooter's snapshot as it was.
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

    let folder: URL
    private weak var model: AppModel?
    /// Tests: the clock, and the reloads asked for.
    var now: () -> Date = { Date() }
    var reload: () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    /// Whether Volt is in front (reloads then don't count against iOS's budget).
    var inFront: () -> Bool = { UIApplication.shared.applicationState == .active }
    private(set) var written: VoltWidgetSnapshot?
    private var writtenMs: Int64 = 0
    private var writtenFor: UUID?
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
                   NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
                       .sink { [weak self] _ in self?.refresh(force: true) }]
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

    /// Writes what the widgets should show, when it differs enough from what they show (or `force`).
    func refresh(force: Bool = false) {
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
            // The real link is gone (a simulation or Back up & restore dropped it): what was current is last seen now.
            if var down = written, down.freshUntil != nil {
                down.freshUntil = nil
                down.written = date
                down.seen = HomeWidgets.seenParts(date, now: date)
                write(down, nowMs: nowMs)
            }
            return
        }
        let front = inFront()
        let next = HomeWidgets.snapshot(DashboardState(c, profileLastConnectedMs: model.profileLastConnectedMs(c)),
                                        name: model.displayName(active), rawPercent: HomeWidgets.rawPercent(c),
                                        photo: photo(for: active), photoLabel: HomeWidgets.photoLabel(active), now: date,
                                        freshForMs: front ? HomeWidgets.freshMs : HomeWidgets.backgroundFreshMs)
        if HomeWidgets.due(written, next, sinceMs: nowMs - writtenMs, inFront: front) == .none && !force { return }
        write(next, nowMs: nowMs)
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
         s.charging?.timeTag ?? "", s.lock.state.rawValue, s.lock.words, s.lock.live == false ? "kept" : "",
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

    static func descriptor(_ s: SavedScooter) -> DeviceDescriptor? {
        DeviceDescriptor.of(serial: s.serial, advertisedPid: s.advertisedPid, advertisedWallMs: s.advertisedPid.isEmpty ? 0 : 1)
    }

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
        let r = state.r
        let percent: Double? = r.batteryPercent == nil ? nil : (rawPercent ?? r.batteryPercent.map(Double.init))
        let charging = r.charging == true
        let range = r.range.text.map(BatteryCellLook.rangeRungs) ?? []
        let level = BatteryCellLook.level(percent)
        let parts = level.map { BatteryCellLook.percentParts(BatteryCellLook.rounded($0)) } ?? (before: "", amount: L.noReading, unit: "")
        func paints(_ live: Bool, dark: Bool) -> VoltWidgetSnapshot.Paints {
            let p = BatteryCellLook.paints(percent, charging: charging, live: live, dark: dark)
            return VoltWidgetSnapshot.Paints(track: p.track, texture: p.texture, fill: p.fill, border: p.border, inkInside: p.inkInside, inkAbove: p.inkAbove)
        }
        let battery = VoltWidgetSnapshot.Battery(
            percent: level, before: parts.before, amount: parts.amount, unit: parts.unit,
            line: charging ? [BatteryCellLook.line(charging: true, detail: "")] : range,
            light: paints(true, dark: false), dark: paints(true, dark: true),
            lightStale: paints(false, dark: false), darkStale: paints(false, dark: true),
            spoken: BatteryCellLook.spoken(percent, detail: range.first ?? "", charging: charging, live: true),
            spokenStale: BatteryCellLook.spoken(percent, detail: range.first ?? "", charging: charging, live: false),
            live: r.batteryLive)
        let live = state.live
        // Heard now while the link is up; else when Volt last heard it (Home's own last seen).
        let heard: Date? = live ? now : state.lastSeen
        return VoltWidgetSnapshot(
            written: now,
            freshUntil: live ? now.addingTimeInterval(Double(freshForMs) / 1000) : nil,
            name: name, battery: battery,
            charging: state.charging.map { chargingPart($0, preferred: state.chargeTimePreferred, spoken: battery.spoken) },
            lock: lockPart(state.lockBar),
            seen: heard.map { seenParts($0, now: now) } ?? [],
            photo: photo, photoLabel: photoLabel,
            words: VoltWidgetSnapshot.Words(battery: TextCatalog.string("dashboard_battery"),
                                            charging: TextCatalog.string("dashboard_charging"),
                                            lock: TextCatalog.string("dashboard_model_type_lockbar"),
                                            lockOpens: TextCatalog.string("dashboard_model_type_lockbar"),
                                            none: L.noReading))
    }

    /// The charging view's part, with the time Home shows (its chosen reading, ChargingHero's shownIndex) and that
    /// time's chip (Low current).
    static func chargingPart(_ d: ChargingDisplay, preferred: Int, spoken: String) -> VoltWidgetSnapshot.Charging {
        let time = d.readings.isEmpty ? nil : d.readings[min(d.shownIndex(preferred: preferred), d.readings.count - 1)]
        let words = [d.pillRungs.first, time.map { ($0.labels.first ?? "") + " " + $0.value }, time?.tag].compactMap { $0 }
        return VoltWidgetSnapshot.Charging(pill: d.pillRungs, pillKind: d.pill.rawValue, level: d.level, limit: d.limit,
                                           timeLabel: time?.labels ?? [], timeValue: time.map { $0.valueRungs.isEmpty ? [$0.value] : $0.valueRungs } ?? [],
                                           timeMuted: time?.muted ?? false, timeTag: time?.tag,
                                           spoken: (words + [spoken]).filter { !$0.isEmpty }.joined(separator: ", "))
    }

    /// The lock bar's state as last known: Locked, Unlocked, or the dash (never guessed; SettingTileWords.lock).
    static func lockPart(_ bar: ControlPanel.LockBar) -> VoltWidgetSnapshot.Lock {
        switch bar.state {
        case .locked: return .init(state: .locked, words: L.locked, live: bar.live)
        case .unlocked: return .init(state: .unlocked, words: L.unlocked, live: bar.live)
        case .unknown: return .init(state: .unknown, words: L.noReading, live: bar.live)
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

/// Volt's own links (volt://): the Lock bar widget's tap opens Home, where the lock bar is. A link only ever navigates:
/// it never locks, unlocks or writes anything, and a link Volt doesn't know is ignored.
final class VoltLinks: ObservableObject {
    static let shared = VoltLinks()
    enum Place: Equatable { case homeLock }
    static let homeLock = URL(string: "volt://home/lock")!
    /// Bumped by each link the root should follow; Home's root watches it.
    @Published private(set) var request: (place: Place, serial: Int)?
    private var serial = 0

    static func place(_ url: URL) -> Place? {
        guard url.scheme?.lowercased() == "volt", url.host?.lowercased() == "home", url.path == "/lock",
              url.query == nil, url.fragment == nil else { return nil }
        return .homeLock
    }

    /// True when `url` is Volt's own (followed or ignored here); false for anything else.
    @discardableResult
    func open(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "volt" else { return false }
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
