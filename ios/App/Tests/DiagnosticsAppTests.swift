// The report diagnostics in the app: a connection's events reach the connection log, the file a report attaches is built
// from the model with no key, serial, address or name in it, and the report email goes to Mail, or to the share sheet
// where Mail can't send, with the file only while Include diagnostics is on.
import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"
private let testSerial = "N2538000US0000001"

/// A saved scooter's Bluetooth stand-in: a SimulatedScooter answers each open.
private final class DiagnosticsTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter?
    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) { self.scheduler = scheduler; self.candidate = candidate }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    func open() {
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: testSerial, scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}

final class DiagnosticsAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var folder: URL!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private let key = testKey
    private let serial = testSerial
    private let scooterName = "Synthetic Blue Rocket"

    override func setUpWithError() throws {
        suite = "volt-diagnostics-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        clock = ManualScheduler(startMs: 0)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: folder)
        model.makeTransport = { [unowned self] _, _ in
            DiagnosticsTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        scooter.name = scooterName
        scooter.serial = serial
        model.store.put(scooter)
        try model.keys.save(key, for: scooter.id)
    }

    override func tearDownWithError() throws {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func flushMain() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

    func testAConnectionsEventsReachTheLogAndTheFileKeepsNothingPrivate() throws {
        model.appVisible(true)
        flushMain(); clock.advance(3_000); flushMain()
        XCTAssertEqual(model.connection?.phase, .ready)
        model.connection?.close()
        let reasons = model.connectionLog.snapshot().map(\.reason)
        XCTAssertTrue(reasons.contains(.CONNECT_ATTEMPT), "\(reasons)")
        XCTAssertTrue(reasons.contains(.AUTHENTICATED_READY), "\(reasons)")
        XCTAssertEqual(reasons.last, .EXPLICIT_DISCONNECT)
        XCTAssertEqual(model.connectJournal.records(scooter.id.uuidString).count, reasons.count, "this session's attempts for the offer (P8)")
        // A setting holding a serial shows only as "(set)".
        settings.set(serial, forKey: "theme")
        let file = try XCTUnwrap(model.diagnosticsFile())
        XCTAssertTrue(file.contains("\"connection_log\""))
        XCTAssertTrue(file.contains("\"AUTHENTICATED_READY\""))
        XCTAssertTrue(file.contains("\"theme\": \"(set)\""))
        for secret in [key, key.uppercased(), serial, "02:00:00:00:00:01", "020000000001", scooter.id.uuidString, scooterName] {
            XCTAssertFalse(file.uppercased().contains(secret.uppercased()), secret)
        }
    }

    func testAFileCarryingAScootersNameIsWithheld() throws {
        // A name that leaks into a value (here a setting shaped like a choice) withholds the whole file.
        scooter.name = "BlueRocket7"
        model.store.put(scooter)
        settings.set("BlueRocket7", forKey: "theme")
        XCTAssertNil(model.diagnosticsFile())
        settings.set("dark", forKey: "theme")
        XCTAssertNotNil(model.diagnosticsFile())
    }

    func testTheReportGoesToMailOrTheShareSheetWithTheFileOnlyWhenIncluded() {
        XCTAssertEqual(ReportDraft.delivery(canSendMail: true), .mail)
        XCTAssertEqual(ReportDraft.delivery(canSendMail: false), .share)
        let draft = ReportDraft(subject: "s", body: "b", file: "{}\n")
        XCTAssertEqual(draft.attachment(include: true), "{}\n")
        XCTAssertNil(draft.attachment(include: false))
        XCTAssertNil(ReportDraft(subject: "s", body: "b", file: nil).attachment(include: true))
        XCTAssertTrue(draft.shareText.contains(ReportInvite.ADDRESS), "a share sheet has no recipient: the address is in the text")
        // Report an issue's draft: Volt's version, iOS and the iPhone model in Android's places; never the scooter's name.
        let issue = ReportDraft.issue(model)
        XCTAssertTrue(issue.subject.hasPrefix("Volt issue report · Volt "))
        XCTAssertTrue(issue.body.contains(" · iOS "))
        XCTAssertFalse(issue.body.contains(scooterName))
        XCTAssertNotNil(issue.file)
    }

    /// A simulation that ended still names its model on Home: Report an issue marks that model as simulated, never as
    /// the rider's scooter (#770 r1 F09).
    func testAnEndedSimulationIsReportedAsSimulated() throws {
        let c = model.startSimulation()
        clock.advance(3_000); flushMain()
        XCTAssertEqual(c.phase, .ready)
        XCTAssertTrue(ReportDraft.issue(model).body.contains(" (simulated)"))
        c.close()
        XCTAssertEqual(c.phase, .closed)
        let body = ReportDraft.issue(model).body
        XCTAssertTrue(body.contains(" (simulated)"), body)
        // Back on the saved scooter: its own model, unmarked.
        model.exitSimulation()
        flushMain(); clock.advance(3_000); flushMain()
        XCTAssertFalse(ReportDraft.issue(model).body.contains("(simulated)"))
    }

    /// Where Mail can't send, the share sheet gets the text and the file: a new snapshot each time (this write trapped
    /// before #770 r1's fix, so the fallback crashed whenever diagnostics were included).
    func testTheShareFallbackCarriesTheFile() throws {
        let caches = folder.appendingPathComponent("caches")
        let draft = ReportDraft(subject: "s", body: "b", file: "{\"format\": \"volt-diagnostics-v1\"}\n")
        for _ in 0..<2 {
            let items = ReportShareSheet.items(draft, attachment: draft.attachment(include: true), caches: caches, nowMs: 1_800_000_000_000)
            XCTAssertEqual(items.count, 2)
            XCTAssertEqual(items.first as? String, draft.shareText)
            let file = try XCTUnwrap(items.last as? URL)
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), draft.file)
        }
        XCTAssertEqual(ReportShareSheet.items(draft, attachment: draft.attachment(include: false), caches: caches, nowMs: 0).count, 1, "Include off: text only")
    }

    /// The report's font scale is the iPhone's text size exactly, as the page column reads it (VoltPageColumn.systemScale):
    /// 19/17 at xLarge and 21/17 at xxLarge, which UIFontMetrics' pixel-rounded value read as 1 and 1.33 on a 3x screen;
    /// so font_scale_percent is 112 and 124. An unspecified size is the default's 100.
    func testTheReportsFontScaleIsTheBodyFontsRatio() {
        let sizes: [(UIContentSizeCategory, Float)] = [(.large, 1), (.extraLarge, 19.0 / 17), (.extraExtraLarge, 21.0 / 17),
                                                        (.extraExtraExtraLarge, 23.0 / 17), (.unspecified, 1)]
        for (category, scale) in sizes {
            XCTAssertEqual(AppModel.diagnosticsFontScale(category), scale, accuracy: 0.0001, category.rawValue)
        }
        for t: DynamicTypeSize in [.small, .large, .xLarge, .xxLarge, .accessibility3] {
            XCTAssertEqual(AppModel.diagnosticsFontScale(UIContentSizeCategory(t)), Float(VoltPageColumn.systemScale(t)), accuracy: 0.0001)
        }
        XCTAssertEqual(Int((AppModel.diagnosticsFontScale(.extraLarge) * 100).rounded()), 112)
        XCTAssertEqual(Int((AppModel.diagnosticsFontScale(.extraExtraLarge) * 100).rounded()), 124)
    }

    /// The logs' folder stays out of iCloud backups (Android keeps them in no-backup storage).
    func testTheLogsFolderIsKeptOutOfBackups() throws {
        let values = try AppModel.diagnosticsFolder(folder).resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }
}
