// Battery alerts (ChargeAlertHub, ChargeAlertViews): over every page, the alert that fires in sight (Volt's dialog)
// and the alerts sheet (from the Battery page's rows and Home's Alerts action); and their renders (ChargeAlertRenders).
// The rows themselves sit on the Battery page (BatteryView, one line).

import SwiftUI
import VoltKit

final class ChargeAlertsArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.root { content in ChargeAlertsRoot(content: content) }
        #if DEBUG
        r.scene(where: { $0.hasPrefix("alerts-") && !$0.hasPrefix("alerts-home") }) { s, model, router in
            ChargeAlertRenders.prepare(s, model: model, router: router)
        }
        // Home with the Alerts quick action (a GT3 Max's defaults): a saved GT3 Max answered by a simulated one on its
        // charger, with the charge alert on (alerts-home-on) or off (alerts-home-off).
        r.scene(["alerts-home-on", "alerts-home-off"]) { s, model, router in
            let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                     advertisedPid: "24182", serial: "N2418000US0000001")
            model.store.put(saved)
            model.select(saved.id)
            try? model.keys.save(SimulationScene.ownerKey, for: saved.id)
            model.chargeAlerts.set(ChargeAlertPolicy.Settings(s == "alerts-home-on", 80, false, 20, true, false))
            model.makeTransport = { _, scheduler in GT3MaxRenderTransport(scheduler: scheduler, peripheral: saved.peripheralID!) }
            router.path = []
            model.connect(saved.id)
        }
        #endif
    }
}

private struct ChargeAlertsRoot: View {
    let content: AnyView
    @EnvironmentObject private var model: AppModel
    var body: some View { content.modifier(ChargeAlertDialog(hub: model.chargeAlerts)) }
}

#if DEBUG
/// Renders only: a saved GT3 Max (serial N2418…, no charge limit of its own) answered by the simulated scene on its
/// charger, as if over Bluetooth.
private final class GT3MaxRenderTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private let scheduler: SessionScheduler
    private let peripheral: UUID
    private var scene: SimulationScene
    private var running = false
    init(scheduler: SessionScheduler, peripheral: UUID) {
        self.scheduler = scheduler; self.peripheral = peripheral
        scene = SimulationScene(scheduler: scheduler, charge: SimulationScene.Charge(startPercent: 62, limit: 100),
                                serial: "N2418000US0000001")
    }
    var link: ScooterLink { scene.scooter }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { ScooterCandidate(peripheralID: peripheral) }
    var advertisedPid: String? { "24182" }
    func open() {
        running = true
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in self?.events?.transportReady(); self?.tick() }
    }
    func attach(_ session: Session) { scene.scooter.session = session }
    func shutdown() { running = false; scene.scooter.close() }
    private func tick() {
        scheduler.after(1_000) { [weak self] in
            guard let self, self.running else { return }
            self.scene.step(); self.tick()
        }
    }
}
#endif
