// #989 F06: Find your scooter's scan list after the same typed key was picked for another scooter and refused ("went to
// another scooter first"), with "Set up another way" under the refusal. A render at 375 pt, default and largest text,
// light, written only when RENDER_DIR is set (remote-test.sh --renders). The key and addresses are made up.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class SetupTiedWayOnRenderTests: XCTestCase {
    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let suite = "volt-setup-tied-render-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        let session = SetupSession.shared
        defer { session.reset(); settings.removePersistentDomain(forName: suite) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings)
        model.bluetooth.showDemoSightings()
        // W: setup's own scooter, never accepted, its typed key tied to W's address (the owner check's reply lost).
        let w = model.bluetooth.sightings[1]
        let key = "860012345678"
        let saved = SavedScooter(peripheralID: w.id, hardwareAddress: w.address?.text, advertisedPid: w.advertisedPid ?? "")
        model.store.put(saved)
        try model.keys.save(key, for: saved.id)
        _ = try AccountKeyOffers.Records(settings).write(NewOwnerKey.key(saved.id.uuidString), w.address!.text)
        session.reset()
        session.identityText = key
        session.createdID = saved.id
        session.scooterID = nil
        // R picked with the same key: refused (accountTiedElsewhere).
        session.error = TextCatalog.string("ble_failed_new_key_elsewhere")
        XCTAssertTrue(SetupConnectView.tiedTypedKey(model: model, session: session), "the way on shows")
        for (label, size, height) in [("default", DynamicTypeSize.large, 1000.0), ("largest", .accessibility5, 2600.0)] {
            let image = render(model, size, height: height)
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir)
                .appendingPathComponent("setup-connect-tied-375-\(label)-light.png"))
        }
    }

    @MainActor
    private func render(_ model: AppModel, _ type: DynamicTypeSize, height: Double) -> UIImage {
        let frame = CGRect(x: 0, y: 0, width: 375, height: height)
        let page = NavigationStack { SetupConnectView() }
            .environment(\.dynamicTypeSize, type)
            .environmentObject(model).environmentObject(model.bluetooth).environmentObject(Router())
        let host = UIHostingController(rootView: page)
        host.overrideUserInterfaceStyle = .light
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: frame)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.6)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }
}
