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
        // Lane P6's states: controls-off@<page> (the connection closed: the Last seen banner over the last values),
        // controls-wait@<key> (a change that hasn't confirmed: its spinner after a second), controls-sheet@<key> (that
        // row's choice or slider sheet open).
        // controls-caution@<key>: that row's caution open (ControlRenders.caution), as a model the official app asks on.
        r.scene(where: { name in ["controls-off@", "controls-wait@", "controls-sheet@", "controls-caution@"].contains { name.hasPrefix($0) } }) { s, model, router in
            let c = model.startSimulation()
            let arg = String(s[s.index(after: s.firstIndex(of: "@")!)...])
            let page = s.hasPrefix("controls-off@") ? arg : ControlsPages.pageOf(arg) ?? HubPages.controls
            router.path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
            if s.hasPrefix("controls-sheet@") { ControlRenders.sheetKey = arg }
            if s.hasPrefix("controls-caution@") { ControlRenders.cautionKey = arg }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if s.hasPrefix("controls-off@") { c.close(); return }
                guard s.hasPrefix("controls-wait@"),
                      let row = c.controls.sections.flatMap(\.rows).first(where: { $0.key == arg }),
                      let value = row.options.first(where: { $0.value != row.current })?.value else { return }
                c.simulationScene?.scooter.appliesChanges = false
                c.change(arg, to: value)
            }
        }
        r.scene(["controls-identify", "controls-identify-battery", "controls-identified"]) { s, model, router in
            // A saved scooter of a model Volt can't tell (serial family 3990, no advertised model ID), answered by a
            // simulated one: the "Limited controls on this model" banner with Identify (synthetic serial only).
            // controls-identified: an identified model outside the UT5 MAX layer (group S's 24431, its serial agreeing).
            let identified = s == "controls-identified"
            let serial = identified ? "N2443000US0000001" : "N3990000US0000001"
            let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                     advertisedPid: identified ? "24431" : "", serial: serial)
            model.store.put(saved)
            model.select(saved.id)
            try? model.keys.save(SimulationScene.ownerKey, for: saved.id)
            model.makeTransport = { _, scheduler in
                UnknownModelRenderTransport(scheduler: scheduler, peripheral: saved.peripheralID!, serial: serial)
            }
            router.path = s == "controls-identify-battery" ? [.battery] : [.controls]
            model.connect(saved.id)
        }
        #endif
    }
}

#if DEBUG
/// Renders: the row whose sheet opens by itself (controls-sheet@<key>), and the row whose caution does (controls-caution@<key>).
enum ControlRenders {
    static var sheetKey: String?
    static var cautionKey: String?
    /// A choice or slider row's caution: asked over its sheet, as a tap there asks it (#923 r2 F02).
    static var sheetCautionKey: String?

    /// Where a row's caution opens: a choice or slider row's over its sheet (the sheet opens first), a switch's over the
    /// page.
    static func cautionOverSheet(_ kind: ControlPanel.Row.Kind) -> Bool { kind == .choice || kind == .slider }

    /// The caution a sheet for `key` asks as it opens (once), or nil.
    static func takeSheetCaution(_ key: String) -> (value: Int, words: String)? {
        guard sheetCautionKey == key else { return nil }
        sheetCautionKey = nil
        return caution(key)
    }

    /// The caution the official app shows for a value of this control on its mapped models (ModelRegistry.caution's
    /// words; the simulated UT5 MAX's layer asks none), or nil. Never a speed.
    static func caution(_ key: String) -> (value: Int, words: String)? {
        switch key {
        case "traction_control": return (0, ControlsText.cautionTractionControl(ControlsText.cautionAsks))
        case "low_power": return (0, ControlsText.cautionLowPower(ControlsText.cautionAsks))
        case "dual_drive": return (0, ControlsText.cautionDualDrive(ControlsText.cautionAsks))
        case "energy_recovery": return (0, ControlsText.cautionEnergyRecovery(ControlsText.cautionShows))
        case "start_speed": return (2, ControlsText.cautionStartSpeed(ControlsText.cautionShows))
        default: return nil
        }
    }
}

/// Renders only: a saved scooter of an unidentified model answered by a simulated one, as if over Bluetooth.
private final class UnknownModelRenderTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private let scheduler: SessionScheduler
    private let peripheral: UUID
    private var scooter: SimulatedScooter?
    private let serial: String
    init(scheduler: SessionScheduler, peripheral: UUID, serial: String = "N3990000US0000001") {
        self.scheduler = scheduler; self.peripheral = peripheral; self.serial = serial
    }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { ScooterCandidate(peripheralID: peripheral) }
    var advertisedPid: String? { nil }
    func open() {
        scooter = SimulatedScooter(owner: SimulationScene.ownerKey, style: .aes, serial: serial, scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}
#endif
