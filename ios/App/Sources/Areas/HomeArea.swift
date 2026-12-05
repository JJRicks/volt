// Home (HubPages.HOME): the render scenes of Home itself, its lock bar and the Bluetooth states. Home is the root of
// the page stack; its one page is Settings › Home style (HubPages.SETTINGS_HOME).

import SwiftUI
import VoltKit

/// Edit Home's sheet over the whole app: its style and slots (Clean Home's Edit), the slots alone (Settings › Home style's
/// Quick actions: HomeStyleScreen.showSlots), or the picker for one slot (renders).
enum HomeEditSheet: Hashable, Identifiable {
    case slots
    case quick
    case picker(Int)
    var id: String {
        switch self { case .slots: return "slots"; case .quick: return "quick"; case .picker(let i): return "picker-\(i)" }
    }
}

extension Router {
    var homeEdit: HomeEditSheet? {
        get { sheets["home"]?.base as? HomeEditSheet }
        set { sheets["home"] = newValue.map(AnyHashable.init) }
    }
}

private struct HomeEditRootSheet: View {
    let content: AnyView
    @EnvironmentObject private var router: Router
    var body: some View {
        content.sheet(item: $router.homeEdit) { which in
            switch which {
            case .picker(let i): EditHomeSheet(picking: i)
            case .quick: EditHomeSheet(style: false)
            case .slots: EditHomeSheet()
            }
        }
    }
}

final class HomeArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.root { content in HomeEditRootSheet(content: content) }
        r.page(HubPages.settingsHome) { _ in HomeStylePage() }
        #if DEBUG
        r.scene(["home-charging-estimating", "home-charging-76"]) { screen, model, router in
            // The charging view at a charge's start (Time to full still "Estimating"), and at 76% to 100%.
            model.startSimulation(charge: SimulationScene.Charge(startPercent: screen == "home-charging-76" ? 76 : 41.5, limit: 100))
            router.path = []
        }
        r.scene(["home-parked", "home-parked-readings"]) { screen, model, router in
            // Connected and not charging (Android's Parked scene): the battery card with the model's photo; -readings
            // shows Voltage and Battery temperature as the overview readings.
            let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
            c.simulationScene?.pluggedIn = false
            if screen == "home-parked-readings" { model.chooseHomeReading(1, "voltage_v") }
            router.path = []
        }
        r.scene(["home-style", "home-readings-sheet", "home-readings-picker"]) { _, model, router in
            // Settings › Home style; -readings-sheet opens Overview readings' sheet, -picker its second slot's picker.
            model.startSimulation()
            router.path = [.settings, Route(HubPages.settingsHome)]
        }
        // Home's quick-action caution (#sheets G02): the titled alert the Controls page shows, for Traction control off on a
        // model whose official app asks first (the simulated UT5 MAX's own rules never ask; the alert is opened as such).
        r.scene(["home-quick-caution"]) { _, model, router in
            model.startSimulation()
            router.path = []
        }
        r.scene(["home-parked-low"]) { _, model, router in
            // Parked under 15%: the bar in orange (OverviewCard's Bar).
            model.startSimulation(charge: SimulationScene.Charge(startPercent: 12, limit: 100, pluggedIn: false))
            router.path = []
        }
        r.scene(["home-edit", "home-edit-picker"]) { screen, model, router in
            model.startSimulation()
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { router.homeEdit = screen == "home-edit" ? .slots : .picker(3) }
        }
        r.scene(["home-due"], savedScooters: true) { _, model, router in
            // Home with a maintenance check due (the Service subject's dot), from the made-up reminders.
            model.startSimulation()
            MaintenanceRenderSeed.seed(model, on: true, reminders: true)
            router.path = []
        }
        r.scene(where: { $0.hasPrefix("page@") }) { screen, model, router in
            // A page of the tree on the simulation: page@controls.assists, page@lights.star, page@security.
            let page = String(screen.dropFirst("page@".count))
            model.startSimulation()
            router.path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
        }
        r.scene(where: { $0.hasPrefix("pagestale@") }) { screen, model, router in
            // A page of the tree after the simulation's link ended: its header's connection line (HubPages.headerConnectionLine).
            let page = String(screen.dropFirst("pagestale@".count))
            let c = model.startSimulation()
            router.path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { c.close() }
        }
        r.scene(["dashboard", "lock-locked", "home-connection"]) { _, model, router in
            // The charging picture's pulses held at one moment, so renders compare (ChargePictureValidation's tour).
            ChargePictureTour.seconds = 3
            model.startSimulation()
            router.path = []
        }
        r.scene(["charging-early", "charging-mid", "charging-top", "charging-mid-note", "charging-folded", "charging-photo",
                 "charging-nophoto", "charging-live"]) { screen, model, router in
            // The picture's moment held still; -folded shows a folded still (GT3 Max's), -photo the model's photo with no
            // picture, -nophoto neither (a model without a photo); -live runs the pulses as the app does.
            ChargePictureTour.seconds = screen == "charging-live" ? nil : 3
            ChargePictureTour.key = screen == "charging-folded" ? "gt3max" : screen == "charging-photo" ? "-photo"
                : screen == "charging-nophoto" ? "-nophoto" : nil
            let charge = screen == "charging-early" ? SimulationScene.Charge(startPercent: 22.3, limit: 100)
                : screen.hasPrefix("charging-mid") || ["charging-folded", "charging-photo", "charging-nophoto", "charging-live"].contains(screen)
                    ? SimulationScene.Charge(startPercent: 55.4, limit: 80)
                : SimulationScene.Charge(startPercent: 96.5, limit: 100)
            model.startSimulation(charge: charge)
            router.path = []
        }
        r.scene(["home-plug-in", "home-plug-out", "home-plug-in-photo"]) { screen, model, router in
            // Plug in (ChargeTransition): the charger plugged in on the parked simulation, or pulled out while it charges;
            // -voltPlugAt holds the change part way. -photo: a model that keeps its photo (no charging picture).
            ChargePictureTour.key = screen == "home-plug-in-photo" ? "-photo" : nil
            let out = screen == "home-plug-out"
            let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 55.4, limit: 80, pluggedIn: out))
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { c.simulationScene?.pluggedIn = !out }
        }
        r.scene(["bluetooth-off", "bluetooth-denied", "bluetooth-unsupported"], savedScooters: true) { screen, model, _ in
            let why: BluetoothAvailability = screen == "bluetooth-off" ? .off : screen == "bluetooth-denied" ? .unauthorized : .unsupported
            model.makeTransport = { _, _ in UnavailableTransport(why) }
            if let id = model.activeScooter?.id { model.connect(id) }
        }
        r.scene(["home-paused", "home-note"], savedScooters: true) { screen, model, _ in
            // A saved scooter answered by a simulated one. home-paused: connected, then the background stop's pause.
            // home-note: the first attempt finds another scooter (no key, a note), the next one connects.
            guard let saved = model.activeScooter, let peripheral = saved.peripheralID else { return }
            var transport: RenderSimulatedTransport?
            model.makeTransport = { _, scheduler in
                let t = RenderSimulatedTransport(scheduler: scheduler, peripheral: screen == "home-note" ? UUID() : peripheral)
                transport = t
                return t
            }
            let c = model.connect(saved.id)
            func at(_ seconds: Double, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }
            if screen == "home-paused" {
                at(3) { c?.pause() }
            } else {
                at(2) { transport?.peripheral = peripheral; model.connect(saved.id) }
            }
        }
        r.scene(["home-odometer-carry", "home-odometer-carry-sheet", "home-odometer-carry-undo"], savedScooters: true) { _, model, _ in
            // A saved scooter whose record last read 1,500 km two days ago, answered by a simulated one reading less:
            // its first two readings carry the difference over (synthetic numbers only).
            guard let saved = model.activeScooter, let peripheral = saved.peripheralID else { return }
            let wall = Int64(Date().timeIntervalSince1970 * 1000) - 2 * 86_400_000
            model.odometerCarry.observe(saved.id.uuidString, 1500, bits: MaintenanceDistance.bits32, frame: 1, wall: wall)
            var transport: RenderSimulatedTransport?
            model.makeTransport = { _, scheduler in
                let t = RenderSimulatedTransport(scheduler: scheduler, peripheral: peripheral)
                transport = t
                return t
            }
            model.connect(saved.id)
            // Parked: its odometer reported every second (1,234.0 km), so the first two readings confirm the drop.
            let pushes = Timer(timeInterval: 1, repeats: true) { _ in transport?.ride(speedTenths: 0, odometerTenths: 12_340) }
            RunLoop.main.add(pushes, forMode: .common)
        }
        r.scene(["home-offline"], savedScooters: true) { _, _, _ in }
        // Home's Find it nearby card on the saved scooter (DashboardContent.findCard shows it for this render).
        r.scene(["home-find-nearby"], savedScooters: true) { _, _, _ in }
        // Its sheet over Home, with the demo sightings heard (-voltFindConfirm YES: the first picked, its confirmation open).
        // As setup-find: the saved scooter's address (02:00:00:00:00:09) isn't among them, so picking one asks first
        // (#923 r1 F02).
        r.scene(["home-find-nearby-sheet"]) { _, model, _ in
            let s = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:09",
                                 advertisedPid: "25382", serial: "N2538000US0000001")
            model.store.put(s)
            try? model.keys.save(RenderSetup.demoKey, for: s.id)
            model.select(s.id)
            // A ride recorded inside the render reads the phone's stand-in, never its real location or motion (#938 F01).
            model.phone.useRenderHardware(RenderPhoneHardware(refused: false))
            model.bluetooth.showDemoSightings()
            // Connect answers from the render's simulated scooter on the first demo sighting (the one -voltFindConfirm YES
            // picks), as the other connect scenes do: never a real Bluetooth search (#923 r2 F01).
            let picked = model.bluetooth.sightings.first
            model.makeTransport = { _, scheduler in
                RenderSimulatedTransport(scheduler: scheduler, peripheral: picked?.id ?? UUID(), address: picked?.address)
            }
        }
        r.scene(["home-connecting"], savedScooters: true) { _, model, _ in
            // Bluetooth in the Simulator never finds the scooter: the connection stays in its first, busy phase.
            if let id = model.activeScooter?.id { model.connect(id) }
        }
        r.scene(["stale", "lock-disconnected"]) { _, model, router in
            // The simulation's link ends after a few seconds: last-known values, "Disconnected · last seen".
            let c = model.startSimulation()
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { c.close() }
        }
        r.scene(["lock-unlocked", "lock-pending", "lock-refused", "lock-notconfirmed"]) { screen, model, router in
            // The lock bar's states, through the real gated path on the simulated scooter.
            let c = model.startSimulation()
            router.path = []
            func at(_ seconds: Double, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }
            switch screen {
            case "lock-unlocked": at(2) { c.lock(false) }
            case "lock-pending":
                // The scooter never answers the write: the bar waits (and would end "not confirmed" after 6.5 s).
                at(2) { c.simulationScene?.scooter.acknowledgesChanges = false; c.lock(false) }
            case "lock-refused":
                at(1.5) { c.lock(false) }
                at(3) { c.simulationScene?.speedRaw = 120 }
                at(4.5) { c.lock(true) }
            default:
                at(1.5) { c.simulationScene?.scooter.acknowledgesChanges = false; c.lock(false) }
            }
        }
        #endif
    }
}
