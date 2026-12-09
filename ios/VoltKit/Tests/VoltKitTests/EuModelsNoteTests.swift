import XCTest
@testable import VoltKit

/// Android's tests/EuModelsNoteTest.java (#1010), case for case: when the scooter pages' "Limited features on EU models"
/// note applies (ModelRegistry.regionLimitedBanner), its dismissal per saved scooter (EuModelsNote, session-only while
/// simulating), and its backup row (a per-scooter Scooter preference; prefs-v1.json's parity covers the round trip).
final class EuModelsNoteTests: XCTestCase {
    private static let A = "11111111-1111-1111-1111-111111111111", B = "22222222-2222-2222-2222-222222222222"
    private func serial(_ s: String) -> DeviceDescriptor { DeviceDescriptor.of(serial: s, advertisedPid: "") }
    private func both(_ s: String, _ pid: String) -> DeviceDescriptor { DeviceDescriptor.of(serial: s, advertisedPid: pid, advertisedWallMs: 1) }
    private func advertised(_ pid: String) -> DeviceDescriptor { DeviceDescriptor.of(serial: "", advertisedPid: pid, advertisedWallMs: 1) }
    private func note(_ d: DeviceDescriptor?) -> Bool { ModelRegistry.regionLimitedBanner(d) }

    func testWhenItApplies() {
        for d in [serial("Q2547ZZ9ES7777777"), serial("Q2547ZZ9DE7777777"), both("Q2401ZZ9ES7777777", "24431")] {
            XCTAssertTrue(ModelRegistry.limitedBanner(d) && !note(d), "unidentified or conflicting: the old banner only, never the EU note: \(d)")
        }
        for area in ["DE", "FR", "ES", "IT", "NE", "GB"] {
            let models = [serial("Q2538ZZ9\(area)7777777"), both("Q2443ZZ9\(area)7777777", "24431"), DeviceDescriptor.simulated("24182", region: area)]
            for d in models {
                XCTAssertTrue(d.region == area && !ModelRegistry.limitedBanner(d), "fixture: identified with region \(area): \(d)")
                XCTAssertEqual(ModelRegistry.rule("maximum_speed", d, nil, nil).reason, .regionRule, "fixture: Top speed is region-ruled in \(area)")
                XCTAssertTrue(note(d), "identified + \(area) + a region-ruled control: the EU note shows: \(d)")
            }
        }
        for area in ["US", "CN", "RU"] {
            for d in [serial("Q2538ZZ9\(area)7777777"), both("Q2443ZZ9\(area)7777777", "24431"), DeviceDescriptor.simulated("24182", region: area)] {
                XCTAssertFalse(note(d), "USA bucket \(area): no EU note: \(d)")
            }
        }
        let advertisedOnly = advertised("24431")
        XCTAssertTrue(advertisedOnly.region == nil && advertisedOnly.sku == "EUR"
                      && ModelRegistry.rule("maximum_speed", advertisedOnly, nil, nil).reason == .regionRule,
                      "fixture: a group S model without a serial region has Top speed region-ruled")
        for d in [advertisedOnly, serial("Q2538ZZ9DE777777"), DeviceDescriptor.simulated(""), DeviceDescriptor.simulated("24182"),
                  DeviceDescriptor.simulated("24182", region: "de")] {
            XCTAssertTrue(d.region == nil && !note(d), "region unknown: no EU note: \(d)")
        }
        XCTAssertFalse(note(nil), "no descriptor: no note")
        for model in [("2504", "25041"), ("2808", "28081")] {
            let d = both("Q\(model.0)ZZ9DE7777777", model.1)
            XCTAssertTrue(!ModelRegistry.limitedBanner(d) && d.region == "DE", "fixture: identified in DE: \(d)")
            let anyRegionRule = ScooterCommands.catalog().contains { ModelRegistry.rule($0.key, d, nil, nil).reason == .regionRule }
            XCTAssertTrue(!anyRegionRule && ModelRegistry.rule("maximum_speed", d, nil, nil).reason == .modelExcluded,
                          "fixture: \(model.1) has no Top speed and nothing region-ruled")
            XCTAssertFalse(note(d), "no region-ruled control: no EU note: \(d)")
        }
    }

    private func shows(_ applies: Bool, _ id: String, _ stored: [String: Bool]) -> Bool {
        EuModelsNote.shows(applies, id, EuModelsNote.dismissed(false, stored[EuModelsNote.key(id)] ?? false, false))
    }

    func testDismissal() {
        let A = EuModelsNoteTests.A, B = EuModelsNoteTests.B
        var stored: [String: Bool] = [:]
        XCTAssertEqual(EuModelsNote.key(A), "eu_models_note_hidden" + A, "the key is the prefix and the profile id")
        XCTAssertTrue(shows(true, A, stored) && shows(true, B, stored), "not dismissed: shows for each scooter")
        stored[EuModelsNote.key(A)] = true
        XCTAssertFalse(shows(true, A, stored), "dismissed: never again for that scooter")
        XCTAssertTrue(shows(true, B, stored), "another scooter still shows it")
        XCTAssertFalse(shows(false, B, stored), "a model the note doesn't apply to: none")
        XCTAssertTrue(!EuModelsNote.shows(true, nil, false) && !EuModelsNote.shows(true, "", false), "no saved scooter to remember the × against: none")
        XCTAssertTrue(EuModelsNote.stored(false) && !EuModelsNote.stored(true), "only a real connection's × is stored")
        XCTAssertTrue(EuModelsNote.dismissed(false, true, false) && !EuModelsNote.dismissed(false, false, true), "real connection: the stored answer only")
        XCTAssertTrue(EuModelsNote.dismissed(true, false, true) && !EuModelsNote.dismissed(true, true, false), "simulating: this session's answer only")
        // A × while simulating: nothing on the phone, hidden for the session; the real scooter still shows its note.
        var phone: [String: Bool] = [:]
        var session = Set<String>()
        func dismiss(_ simulating: Bool) { if EuModelsNote.stored(simulating) { phone[EuModelsNote.key(A)] = true } else { session.insert(A) } }
        dismiss(true)
        XCTAssertTrue(phone.isEmpty && session.contains(A), "a × while simulating writes nothing to the phone's preferences")
        XCTAssertFalse(EuModelsNote.shows(true, A, EuModelsNote.dismissed(true, phone[EuModelsNote.key(A)] ?? false, session.contains(A))), "hidden for the session")
        XCTAssertTrue(EuModelsNote.shows(true, A, EuModelsNote.dismissed(false, phone[EuModelsNote.key(A)] ?? false, session.contains(A))),
                      "the real scooter still shows its note on a real connection")
        dismiss(false)
        XCTAssertEqual(phone[EuModelsNote.key(A)], true, "a real connection's × is stored")
    }

    /// Backup: a per-scooter Boolean in Scooter preferences (BackupRegistry's row; prefs-v1.json covers the round trip).
    func testBackupRow() {
        let rule = PrefsRegistry.rule("app_settings", EuModelsNote.key(EuModelsNoteTests.A))
        XCTAssertTrue(rule != nil && rule!.category == .scooterPreferences && rule!.perProfile && rule!.type == .boolean,
                      "registered per scooter with the Scooter preferences: \(String(describing: rule))")
        XCTAssertEqual(PrefsRegistry.App.euModelsNoteHidden.rule.key, EuModelsNote.PREFIX)
    }
}
