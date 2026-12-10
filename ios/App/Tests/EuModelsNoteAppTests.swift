// The scooter pages' "Limited features on EU models" note (Android #1010) in the app: shown on a simulated EU GT3 Max
// (identified, a serial region outside the official app's USA bucket, Top speed region-ruled) with a saved scooter to
// remember its × against, not on a US one; the × while simulating hides it for this session only and stores nothing.
// Renders of the Controls page with the note at 320 and 375 pt, default and largest text, written only when RENDER_DIR is
// set (remote-test.sh --renders). Synthetic data only.
import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class EuModelsNoteAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var root: URL!
    private var scooter: SavedScooter!

    override func setUp() {
        suite = "volt-eu-models-note-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, ridesRoot: root)
        historyOffIfListed(model)
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "24182")
        model.store.put(scooter)
        model.select(scooter.id)
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
    }

    private func simulate(_ region: String) {
        model.chooseSimulatedModel(SimulatorModels.find("24182", region))
        _ = model.startSimulation()
        clock.advance(4_000)
        XCTAssertEqual(model.connection?.phase, .ready, "fixture: the simulation is ready")
    }

    func testAnEuModelShowsItAndTheSimulatorsDismissalIsThisSessionsOnly() {
        simulate("EU")
        XCTAssertEqual(model.connection?.session?.descriptor.region, "EU", "fixture: the simulator's EU GT3 Max (its region groups are US and EU)")
        XCTAssertTrue(model.euModelsNoteShows(model.connection), "identified, EU, Top speed region-ruled, a saved scooter: the note")
        XCTAssertFalse(model.limitedModel(model.connection), "and not the old banner")
        model.dismissEuModelsNote()
        XCTAssertFalse(model.euModelsNoteShows(model.connection), "the × hides it")
        XCTAssertNil(settings.object(forKey: EuModelsNote.key(scooter.id.uuidString)), "while simulating nothing is stored on the saved scooter")
        XCTAssertTrue(model.euNotesHiddenInSimulation.contains(scooter.id.uuidString), "this session only")
    }

    func testAUsModelNeverShowsIt() {
        simulate("US")
        XCTAssertFalse(model.euModelsNoteShows(model.connection), "the official app's USA bucket: no note")
    }

    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        simulate("EU")
        for width in [CGFloat(320), 375] {
            for (label, type) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
                let page = NavigationStack { ControlsView() }.environmentObject(model).environmentObject(Router())
                let image = render(AnyView(page), width: width, height: type == .large ? 700 : 1400, type: type)
                try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("eu-models-note-w\(Int(width))-\(label).png"))
            }
        }
    }

    /// B row 30: the × closes the note inside Motion.reveal's glide, so the cards below glide up rather than jump. Frames
    /// before the ×, 90 ms into the glide (CHANGE_MS is 220) and after it, from a window of the test host's scene; the ×
    /// pressed as VoiceOver's double tap.
    func testTheCardsGlideUpWhenTheNoteClosesRender() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        simulate("EU")
        let was = TestAccessibility.turnOn()
        defer { TestAccessibility.restore(was) }
        func spin(_ seconds: TimeInterval) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "the test host's scene")
        let host = UIHostingController(rootView: NavigationStack { ControlsView() }.environmentObject(model).environmentObject(Router()))
        host.overrideUserInterfaceStyle = .dark
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 375, height: 700)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        spin(0.8)
        func shot(_ name: String) throws {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
            }
            try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("eu-note-glide-\(name).png"))
        }
        try shot("1-before")
        let close = try XCTUnwrap(TestAccessibility.elements(in: host.view).first { TestAccessibility.identifier($0) == EuModelsNote.TAG_DISMISS },
                                  "the note's ×")
        XCTAssertTrue(close.accessibilityActivate())
        spin(0.09)
        try shot("2-mid")
        spin(0.6)
        try shot("3-after")
        XCTAssertFalse(model.euModelsNoteShows(model.connection), "the × closed it")
    }

    private func render(_ view: AnyView, width: CGFloat, height: CGFloat, type: DynamicTypeSize) -> UIImage {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, type)))
        host.overrideUserInterfaceStyle = .dark
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let window = UIWindow(frame: bounds)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.5)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in host.view.drawHierarchy(in: bounds, afterScreenUpdates: true) }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }
}
