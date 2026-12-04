// Controls (HubPages.CONTROLS): the controls CapabilityResolver offers this model, in Android's page order.

import SwiftUI
import VoltKit

extension Route {
    static let controls = Route(HubPages.controls)
}

final class ControlsArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.controls.page) { _ in ControlsView() }
        for sub in [HubPages.controlsAssists, HubPages.controlsLimits] { r.page(sub) { _ in ControlsView(page: sub) } }
        r.subject(HubPages.controls, opens: .controls, summary: { $0.controlsSummary() })
        #if DEBUG
        r.scene(where: { $0 == "controls" || $0.hasPrefix("controls@") }) { s, model, router in
            // controls@<page>: that page of the tree (Controls, its sub-pages, Lights & sound and its, Security).
            let page = s.contains("@") ? String(s[s.index(after: s.firstIndex(of: "@")!)...]) : HubPages.controls
            model.startSimulation()
            router.path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
        }
        r.scene(where: { $0.hasPrefix("controls-lastknown@") || $0.hasPrefix("controls-lastknown-speed@") }) { s, model, router in
            // A status too short for Low Battery Mode's field (offset 32), or (-speed) for every field from Maximum
            // speed's (offset 25), after one that had them: their last known values.
            let c = model.startSimulation()
            let page = String(s[s.index(after: s.firstIndex(of: "@")!)...])
            router.path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
            let keep = s.hasPrefix("controls-lastknown-speed@") ? 26 : 33
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if let scene = c.simulationScene, let status = scene.scooter.replies[.vehicle] {
                    scene.scooter.replies[.vehicle] = Array(status.prefix(keep))
                }
            }
        }
        r.scene(["controls-identify"]) { _, model, router in
            // A saved scooter of a model Volt can't tell (serial family 3990, no advertised model ID), answered by a
            // simulated one: the "Limited controls on this model" banner with Identify (synthetic serial only).
            let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                     advertisedPid: "", serial: "N3990000US0000001")
            model.store.put(saved)
            model.select(saved.id)
            try? model.keys.save(SimulationScene.ownerKey, for: saved.id)
            model.makeTransport = { _, scheduler in UnknownModelRenderTransport(scheduler: scheduler, peripheral: saved.peripheralID!) }
            router.path = [.controls]
            model.connect(saved.id)
        }
        #endif
    }
}

#if DEBUG
/// Renders only: a saved scooter of an unidentified model answered by a simulated one, as if over Bluetooth.
private final class UnknownModelRenderTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private let scheduler: SessionScheduler
    private let peripheral: UUID
    private var scooter: SimulatedScooter?
    init(scheduler: SessionScheduler, peripheral: UUID) { self.scheduler = scheduler; self.peripheral = peripheral }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { ScooterCandidate(peripheralID: peripheral) }
    var advertisedPid: String? { nil }
    func open() {
        scooter = SimulatedScooter(owner: SimulationScene.ownerKey, style: .aes, serial: "N3990000US0000001", scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}
#endif
