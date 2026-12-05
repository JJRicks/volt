// "Try it without a scooter": a connection to VoltKit's SimulatedScooter (SimulationScene), with no radio. The
// Simulator has no Bluetooth, so this is how every screen gets exercised and rendered. The scene's once-a-second
// reports run on the same scheduler as the session, so tests drive both with a ManualScheduler.

import Foundation
import VoltKit

final class SimulatedTransport: ConnectionTransport {
    weak var events: TransportEvents?
    /// The scene for the current attempt: each open builds a fresh one, because a scooter the session closed (after a
    /// suspension's silence, say) stays closed.
    private(set) var scene: SimulationScene
    private let scheduler: SessionScheduler
    private var running = false
    private var generation = 0
    private let charge: SimulationScene.Charge
    /// Developer options › Scene: applied at once. A reopen that builds a fresh simulated scooter (its lock, battery and
    /// counters start over) starts in the charge's own scene again, never riding unlocked (#795 r1). Nil: that scene.
    var sceneChoice: SimulationScene.Scene? {
        didSet { if let sceneChoice { scene.scene = sceneChoice } }
    }

    /// Developer options › Simulated model: the model each scene answers as (nil: the UT5 MAX simulator).
    let model: SimulatorModels.Entry?

    init(scheduler: SessionScheduler, charge: SimulationScene.Charge = SimulationScene.Charge(), model: SimulatorModels.Entry? = nil) {
        self.scheduler = scheduler
        self.charge = charge
        self.model = model
        scene = SimulationScene(scheduler: scheduler, charge: charge, model: model)
    }

    var link: ScooterLink { scene.scooter }
    var isSimulated: Bool { true }
    var candidate: ScooterCandidate? { nil }
    var advertisedPid: String? { scene.advertisedPid }

    func open() {
        generation += 1
        running = true
        if scene.scooter.closed {
            scene = SimulationScene(scheduler: scheduler, charge: charge, model: model)
            sceneChoice = nil
        }
        let g = generation
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            self.events?.transportReady()
            self.tick(g)
        }
    }

    func attach(_ session: Session) { scene.scooter.session = session }

    func shutdown() {
        running = false
        generation += 1
        scene.scooter.close()
    }

    private func tick(_ g: Int) {
        scheduler.after(1_000) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            self.scene.step()
            self.tick(g)
        }
    }
}
