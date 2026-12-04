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
        case "battery-result": at(2.5) { hub.setManual(true) }
        default: break
        }
    }

    /// battery-doneby-sheet: the Charge done by sheet opens over the page.
    static var opensDoneBySheet: Bool { RenderSetup.current?.screen.hasPrefix("battery-doneby-sheet") == true || opensDoneByTime }
    /// battery-doneby-time: the finish time's picker opens over the sheet.
    static var opensDoneByTime: Bool { RenderSetup.current?.screen == "battery-doneby-time" }
    /// battery-invite: the page with a saved scooter chosen, so the charge invite shows; battery-invite-sheet: its sheet open.
    static let inviteScenes = ["battery-invite", "battery-invite-sheet"]
    /// battery-invite-sheet: the charge invite's sheet opens over the page.
    static var opensInviteSheet: Bool { RenderSetup.current?.screen == "battery-invite-sheet" }
}
#endif
