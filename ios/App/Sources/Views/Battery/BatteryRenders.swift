// DEBUG renders of Battery & charging (RenderSetup's -voltRender battery…): the simulated UT5 MAX on its charger,
// driven through the page's own actions, so every write goes through the gated session to the simulated scooter.
#if DEBUG
import Foundation
import VoltKit

enum BatteryRenders {
    static func prepare(_ screen: String, model: AppModel, router: Router) {
        let idle = screen == "battery-idle"
        let c = model.startSimulation(charge: idle ? SimulationScene.Charge(startPercent: 80, limit: 80) : SimulationScene.Charge())
        router.path = [.battery]
        let hub = model.chargeSchedule
        func at(_ seconds: Double, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }
        switch screen {
        case "battery-disconnected": at(4) { c.close() }
        case "battery-scheduled":
            at(2.5) {
                let start = try? ChargeScheduleController.nextOccurrence(hub.nowWall(), 23 * 60, hub.zone())
                if let start { hub.setManualStart(start) }
            }
            at(5) { hub.setManual(true) }
        case "battery-doneby", "battery-doneby-sheet", "battery-doneby-time": at(3) { hub.setDoneBy(true) }
        case "battery-measuring": at(2.5) { hub.renderMeasuring(9) }
        // The schedule test's questions on Battery estimates: its intro, and (a test started first) Keep testing / Cancel.
        case "battery-test-intro": router.path = [.battery, Route(HubPages.batteryEstimates)]
        case "battery-test-running":
            router.path = [.battery, Route(HubPages.batteryEstimates)]
            at(2.5) { _ = hub.startTest() }
        case "battery-result": at(2.5) { hub.setManual(true) }
        default: break
        }
    }

    /// battery-doneby-sheet: the Charge done by sheet opens over the page.
    static var opensDoneBySheet: Bool { RenderSetup.current?.screen.hasPrefix("battery-doneby-sheet") == true || opensDoneByTime }
    /// battery-doneby-time: the finish time's picker opens over the sheet.
    static var opensDoneByTime: Bool { RenderSetup.current?.screen == "battery-doneby-time" }
    /// battery-missed-start: a saved scooter (not connected) whose Scheduled charging start, an hour ago at 41%, never
    /// began charging: Android's saved record of that miss (version 5), so the missed-start alert shows over the page.
    /// The record is written before the scooter is saved or chosen, so no earlier look at its schedule (the hub keeps
    /// what it read) can have found it empty (#923 r1 F01).
    static func seedMissedStart(_ model: AppModel) {
        let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                 advertisedPid: "25382", serial: "N2538000US0000001")
        let id = saved.id
        let hour: Int64 = 3_600_000
        let start = (Int64(Date().timeIntervalSince1970 * 1000) / hour - 1) * hour
        // version, mode, minute, start, wire, deadline, armed, target, estimate, retired, manualStart, calculatedWire,
        // capturedSoc, armedSoc, outcome (MISSED), outcomeMs, outcomeStart, outcomeSoc, outcomeMode (Scheduled charging),
        // outcomeEnabled, outcomeWire, alert (pending), outcomeArmedSoc, started, then the schedule test's six (none).
        let fields = ["5", "0", "480", "0", "0", "0", "0", "100.0", "0.0", "false", "0", "0", "-1.0", "41.0",
                      String(ChargeScheduleController.Outcome.missed.ordinal), "\(start + hour / 60)", "\(start)", "41.0", "1", "1", "-1",
                      "1", "41.0", "false", "0", "0", "0", "0", "-1", "false"]
        model.settings.set(fields.joined(separator: "|"), forKey: ChargeScheduleHub.Store.key(id.uuidString))
        model.store.put(saved)
        model.select(id)
    }

    /// battery-invite: the page with a saved scooter chosen, so the charge invite shows; battery-invite-sheet: its sheet open.
    static let inviteScenes = ["battery-invite", "battery-invite-sheet"]
    /// battery-measure-offer: Charge done by's measuring offer (Measure first) opens over the page.
    static var offersMeasure: Bool { RenderSetup.current?.screen == "battery-measure-offer" }
    /// battery-invite-sheet: the charge invite's sheet opens over the page.
    static var opensInviteSheet: Bool { RenderSetup.current?.screen == "battery-invite-sheet" }
}
#endif
