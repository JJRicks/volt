// Renders only (DEBUG): `-voltWidgetFixture <name>` writes the widgets' snapshot for the owner page's SpringBoard shots
// (Tests/WidgetShots). Made-up data through the real pipeline: a simulated UT5 MAX called "Commuter" runs until its
// readings arrive, then HomeWidgets.snapshot builds the snapshot from Home's own state, as for a real scooter (the
// simulation guard is the writer's, not the builder's), and it goes to the App Group with the model's photo. The real
// writer stays off in this mode, so nothing overwrites the fixture.
//   charging  the UT5 MAX on its charger at 67%, limit 80%, link up (current)
//   parked    off the charger at 67%, link up
//   stale     parked, heard 2 h ago: the readings last known, "Last seen …"
//   locked / unlocked   the lock, link up
//   none      no snapshot (the widgets' empty form)

#if DEBUG
import Foundation
import UIKit
import VoltKit
import WidgetKit

enum HomeWidgetFixtures {
    static var requested: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-voltWidgetFixture"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// Writes `name`'s snapshot once the simulation has its readings (about 3 s), then reloads the widgets.
    static func run(_ name: String, model: AppModel) {
        guard let folder = VoltWidgetStore.container() else { return }
        let fm = FileManager.default
        try? fm.removeItem(at: folder.appendingPathComponent(VoltWidgetStore.snapshotFile))
        try? fm.removeItem(at: folder.appendingPathComponent(VoltWidgetStore.photoFile))
        guard name != "none" else { WidgetCenter.shared.reloadAllTimelines(); return }
        let charge = SimulationScene.Charge(startPercent: 67, limit: 80, pluggedIn: name == "charging", locked: name != "unlocked")
        let c = model.startSimulation(charge: charge)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            let now = Date()
            var s = HomeWidgets.snapshot(DashboardState(c), name: "Commuter", rawPercent: HomeWidgets.rawPercent(c), photo: false,
                                         photoLabel: ParkedPhoto.label(for: descriptor), now: now)
            if name == "stale" {
                let heard = now.addingTimeInterval(-2 * 3_600)
                s.freshUntil = nil
                s.seen = HomeWidgets.seenParts(heard, now: now)
            }
            if let image = ParkedPhoto.image(for: descriptor), let png = HomeWidgets.downscaled(image, width: 360).pngData(),
               (try? png.write(to: folder.appendingPathComponent(VoltWidgetStore.photoFile), options: .atomic)) != nil {
                s.photo = true
            }
            if let data = try? VoltWidgetStore.encode(s) {
                try? data.write(to: folder.appendingPathComponent(VoltWidgetStore.snapshotFile), options: .atomic)
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// The simulation's model (the UT5 MAX), for its photo.
    private static var descriptor: DeviceDescriptor? {
        DeviceDescriptor.of(serial: SimulationScene.serial, advertisedPid: SimulationScene.advertisedPid, advertisedWallMs: 1)
    }
}
#endif
