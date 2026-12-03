// Ride (HubPages.RIDE): the Ride page, its Home subject, the short-ride Undo bar and ride messages over every page,
// and the ride renders.

import SwiftUI
import VoltKit

extension Route {
    /// HubPages.RIDE: the Ride page (RidesScreen's summary).
    static let ride = Route(HubPages.ride)
}

final class RidesArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.ride.page) { _ in RidePageView() }
        r.subject(HubPages.ride, opens: .ride, summary: { $0.rideSummary() })
        // The short-ride Undo bar and the ride messages, over every page (ShortRideUndoBar sits in the window's decor).
        r.root { content in content.overlay(alignment: .bottom) { RideOverlay() } }
        #if DEBUG
        let ridesRoot = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-rides", isDirectory: true)
        r.scene(where: { $0.hasPrefix("rides-") || $0 == "home-recording" || $0 == "home-undo" }, savedScooters: true, options: { screen in
            try? FileManager.default.removeItem(at: ridesRoot)
            return AreaRegistry.ModelOptions(ridesRoot: ridesRoot) { model in
                if screen == "rides-three" || screen == "rides-loading" { RenderRides.seed(ridesRoot) }
                if screen == "rides-loading" { model.rides.beforeEachRead = { Thread.sleep(forTimeInterval: 1.2) } }
            }
        }) { s, model, router in
            // A saved scooter answered by a simulated one, riding: its speed and odometer pushed every second.
            guard let saved = model.activeScooter, let peripheral = saved.peripheralID else { return }
            var transport: RenderSimulatedTransport?
            model.makeTransport = { _, scheduler in
                let t = RenderSimulatedTransport(scheduler: scheduler, peripheral: peripheral)
                transport = t
                return t
            }
            model.connect(saved.id)
            model.rides.open()
            router.path = s.hasPrefix("rides-") ? [.ride] : []
            var odometer = 12_340
            let pushes = Timer(timeInterval: 1, repeats: true) { _ in
                odometer += 1
                transport?.ride(speedTenths: s == "home-undo" ? 0 : 184, odometerTenths: odometer)
                model.rides.linkChanged()
            }
            RunLoop.main.add(pushes, forMode: .common)
            func at(_ seconds: Double, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }
            if s == "rides-recording" || s == "home-recording" || s == "home-undo" { at(1.5) { model.rides.start() } }
            if s == "home-undo" { at(3) { model.rides.stop() } }
        }
        #endif
    }
}

#if DEBUG
/// Renders only: four synthetic finished rides (today, yesterday, three days ago and twelve days ago), each a few
/// minutes of made-up readings, so the Ride page shows its three recent rides and every totals tile.
enum RenderRides {
    static func seed(_ root: URL) {
        guard let library = try? RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true),
                                             heldDirectory: root.appendingPathComponent("rides-held", isDirectory: true)) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let day: Int64 = 86_400_000
        let starts: [Int64] = [now - 2 * 3_600_000, now - day - 5 * 3_600_000, now - 3 * day, now - 12 * day]
        let minutes = [14, 22, 9, 31]
        for (i, start) in starts.enumerated() {
            guard (try? library.start(scooterId: "render-scooter", label: "", wallMs: start, monoMs: 0)) != nil else { continue }
            let seconds = minutes[i] * 60
            for t in stride(from: 0, to: seconds, by: 2) {
                let ms = Int64(t) * 1000
                let km = 100.0 + Double(t) * 0.0055
                let battery = 80.0 - Double(t) / Double(seconds) * Double(6 + i * 3)
                let readings: [(key: String, reading: RideJournal.Reading?)] = [
                    ("speed_kmh", RideJournal.Reading(number: 19.8, sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: km, sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("battery_percent", RideJournal.Reading(number: battery.rounded(), sourceCmd: 0x72, updatedMonoMs: ms)),
                    ("voltage_v", RideJournal.Reading(number: 52.1, unit: "V", sourceCmd: 0x72, updatedMonoMs: ms)),
                    ("current_a", RideJournal.Reading(number: 6.4, unit: "A", sourceCmd: 0x72, updatedMonoMs: ms))]
                try? library.sample(wallMs: start + ms, monoMs: ms, readings: readings)
            }
            _ = try? library.stop(wallMs: start + Int64(seconds) * 1000, monoMs: Int64(seconds) * 1000)
        }
    }
}

#endif
