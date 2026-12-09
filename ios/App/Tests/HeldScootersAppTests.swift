// Saved scooter data Volt can't read, in the app (design A, Android #993): while the list is held, Add a scooter,
// setup's typed and made keys, Forget and Release are refused with "First set aside…" before any key, record or
// command; My scooters' Set it aside moves the rest to the Keychain and the list works again. Renders of My scooters'
// notice at 320 and 375 pt, default and largest text, written only when RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class HeldScootersAppTests: XCTestCase {
    let mine = SavedScooter(id: UUID(uuidString: "C0000000-0000-4000-8000-000000000001")!, name: "Commuter",
                            hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382", serial: "N2538000US0000001")
    let key = "0123456789AB"
    let sighting = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382", address: HardwareAddress(text: "02:00:00:00:00:09"))
    var first: String { TextCatalog.string("more_scooters_unreadable_first") }

    /// A model over a list with this phone's scooter (with its key) and one entry it can't read.
    func heldModel() throws -> (AppModel, InMemoryScooterListStorage, InMemorySecretBackend, Data) {
        var text = String(decoding: try JSONEncoder().encode([mine]), as: UTF8.self)
        text.removeLast()
        let data = Data((text + ",{\"id\":\"D0000000-0000-4000-8000-00000000000D\",\"advertisedPid\":\"\"}]").utf8)
        let storage = InMemoryScooterListStorage(data), secrets = InMemorySecretBackend()
        let model = AppModel(storage: storage, secrets: secrets, makeScheduler: { ManualScheduler() })
        try model.keys.save(key, for: mine.id)
        // The ride library opens first (scooterChangeUnavailable's "starting"), as other app tests wait for it.
        let deadline = Date().addingTimeInterval(5)
        while model.rides.awaitingLibrary && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(model.store.held)
        XCTAssertEqual(model.saved.map(\.id), [mine.id], "the scooter it can read shows")
        return (model, storage, secrets, data)
    }

    func testForgetIsRefusedAndTheKeyStays() throws {
        let (model, storage, _, data) = try heldModel()
        AppBackup.recordSaved(settings: model.settings, keys: model.keys, mine.id)
        XCTAssertFalse(model.forget(mine.id))
        XCTAssertEqual(model.keys.keyText(for: mine.id), key, "the key stays with its record")
        XCTAssertEqual(storage.data, data)
        XCTAssertEqual(model.heldRefusal(), first)
    }

    func testAddAndSetupSaveNoKeyWhileHeld() throws {
        let (model, storage, secrets, data) = try heldModel()
        XCTAssertThrowsError(try model.add(sighting, keyText: "ABCDEF012345", name: "")) {
            XCTAssertEqual($0 as? AppModel.AddError, .changeUnavailable(first))
        }
        // Setup's typed key and made key: refused before any record, key or connection (OnboardingScreen's held check).
        for made in [false, true] {
            let session = SetupSession()
            if made { session.unownedTicked = true; session.makeKey() } else { session.identityText = "ABCDEF012345" }
            XCTAssertNotNil(session.key)
            XCTAssertNil(SetupConnectView.add(sighting, model: model, session: session))
            XCTAssertEqual(session.error, first)
            XCTAssertNil(model.connection)
        }
        XCTAssertEqual(secrets.accounts, [mine.id.uuidString], "no key saved")
        XCTAssertEqual(storage.data, data)
        XCTAssertNil(NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings))).get(NewOwnerKey.key(mine.id.uuidString)))
    }

    func testReleaseIsRefusedBeforeAnythingIsSent() throws {
        let (model, _, _, _) = try heldModel()
        XCTAssertEqual(model.releaseRefusal(mine.id), first)
        var outcome: OwnerRelease.Outcome?
        model.release(mine.id) { outcome = $0 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(outcome, .NOT_SENT)
        XCTAssertEqual(model.keys.keyText(for: mine.id), key)
    }

    /// Set it aside: the entry moves to the Keychain byte for byte, the list is clean, and Forget works as before.
    func testSetAsideThenTheListWorks() throws {
        let (model, storage, secrets, _) = try heldModel()
        var renamed = mine
        renamed.name = "Renamed"
        model.store.put(renamed)
        XCTAssertTrue(model.setAsideUnreadable())
        XCTAssertFalse(model.store.held)
        XCTAssertNil(model.heldRefusal())
        XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(secrets)),
                       ["{\"id\":\"D0000000-0000-4000-8000-00000000000D\",\"advertisedPid\":\"\"}"])
        XCTAssertEqual(SavedScooterList.read(storage.data).scooters.map(\.name), ["Renamed"], "this session's change saved")
        AppBackup.recordSaved(settings: model.settings, keys: model.keys, mine.id)
        XCTAssertTrue(model.forget(mine.id))
        XCTAssertTrue(SavedScooterList.read(storage.data).scooters.isEmpty)
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let (model, _, _, _) = try heldModel()
        for width in [320, 375] {
            for (label, size) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
                let image = render(model, CGFloat(width), size)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("scooters-held-\(width)-\(label).png"))
            }
        }
    }

    @MainActor
    private func render(_ model: AppModel, _ width: CGFloat, _ type: DynamicTypeSize) -> UIImage {
        let frame = CGRect(x: 0, y: 0, width: width, height: 667)
        let page = NavigationStack { ScootersView() }
            .environment(\.dynamicTypeSize, type)
            .environmentObject(model).environmentObject(Router())
        let host = UIHostingController(rootView: page)
        host.overrideUserInterfaceStyle = .light
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: frame)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.4)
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
