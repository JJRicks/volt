// Home's estimate tips and Email to Volt on the iPhone (KeepOnViews' tip slot and sheets, EstimateTips; ChargeEmailViews):
// the tips' words and the sheets' buttons in Android's words (HubText.estimateTip*, recordTipSteps, chargerTipAction), and
// the charge recordings email's subject, body, model line and attachment (MainActivity.openChargeEmail). Synthetic files in
// the test's own folder; no real time.

import XCTest
import VoltKit
@testable import Volt

final class EstimateTipTests: XCTestCase {
    func testTheTipsWordsLadderAndSymbols() {
        for tip in ChargeEstimateTip.Tip.allCases {
            let words = EstimateTipText.words(tip), short = EstimateTipText.short(tip)
            XCTAssertFalse(words.isEmpty)
            XCTAssertFalse(short.isEmpty)
            XCTAssertLessThanOrEqual(short.count, words.count, "the short rung is never longer: \(tip)")
        }
        XCTAssertEqual(EstimateTipText.words(.noRecordings), "Improve this estimate")
        XCTAssertEqual(EstimateTipText.words(.otherCharger), "Record this charger")
        XCTAssertEqual(EstimateTipText.words(.keepOn), L.keepOnTip)
        XCTAssertEqual(EstimateTipText.symbol(.noRecordings), "chart.xyaxis.line")
        XCTAssertEqual(EstimateTipText.symbol(.otherCharger), "bolt")
        XCTAssertEqual(EstimateTipText.symbol(.keepOn), "lock")
        XCTAssertEqual(Set(ChargeEstimateTip.Tip.allCases.map(EstimateTipText.identifier)).count, 3)
    }

    func testTheSheetsWords() {
        // RecordTipSheet: the invite's points less its first, whose controls the sheet's buttons are.
        let steps = L.recordTipSteps
        XCTAssertEqual(steps, Array(L.chargeInviteSteps.dropFirst()))
        XCTAssertEqual(steps.count, 4)
        XCTAssertTrue(steps[3].contains(L.chargeHistoryPageTitle) && steps[3].contains(L.chargeSendRow), steps[3])
        XCTAssertEqual(L.recordTipTitle, "Record your charges")
        XCTAssertEqual(L.estimateTipHide, "Hide this tip")
        // ChargerTipSheet's main button names the charger.
        XCTAssertEqual(L.chargerTipAction(files: false, highSpeed: true), "Record this charge as " + L.chargerHighSpeed)
        XCTAssertEqual(L.chargerTipAction(files: false, highSpeed: false), "Record this charge as " + L.chargerStock)
        XCTAssertEqual(L.chargerTipAction(files: true, highSpeed: true), "Save this recording as " + L.chargerHighSpeed)
        XCTAssertEqual(L.chargerTipAction(files: true, highSpeed: false), "Save this recording as " + L.chargerStock)
        XCTAssertEqual(L.chargerTipTitle, "Different charger?")
        XCTAssertFalse(L.chargerTipText.isEmpty || L.chargerTipNotSaved.isEmpty)
    }

    // MARK: Email to Volt

    func testTheEmailsWords() {
        let file = URL(fileURLWithPath: "/nonexistent/" + ChargeSend.NAME)
        let email = ChargeEmail(file: file, version: "2.0.8", model: "UT5 MAX · 25382")
        XCTAssertEqual(email.subject, IssueReport.chargeRecordingsSubject("2.0.8", "UT5 MAX · 25382"))
        XCTAssertEqual(email.subject, "Volt charge recordings · Volt 2.0.8 · UT5 MAX · 25382")
        XCTAssertEqual(email.body, "Volt 2.0.8\nUT5 MAX · 25382\n")
        XCTAssertEqual(email.attachment, ChargeSend.named(ChargeSend.NAME))
        XCTAssertTrue(email.shareText.hasPrefix(L.reportTo(ReportInvite.ADDRESS) + "\n" + email.subject + "\n\n"), email.shareText)
        // No model known: neither line names one.
        let bare = ChargeEmail(file: file, version: "2.0.8", model: "")
        XCTAssertEqual(bare.subject, "Volt charge recordings · Volt 2.0.8")
        XCTAssertEqual(bare.body, "Volt 2.0.8\n")
        // A compressed file goes as gzip.
        let zipped = ChargeEmail(file: URL(fileURLWithPath: "/nonexistent/" + ChargeSend.COMPRESSED_NAME), version: "2.0.8", model: "")
        XCTAssertEqual(zipped.attachment, ChargeSend.named(ChargeSend.COMPRESSED_NAME))
        // A simulation's model is never named: the recordings are the saved scooter's.
        XCTAssertEqual(ChargeEmail.modelLine(nil, simulated: true), ModelRegistry.modelLineWithId(nil))
    }

    func testAnExportIsRenamedToItsAttachmentsName() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("charge-email-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let export = folder.appendingPathComponent("volt-charge-recordings-20261204.json")
        try Data("{\"sessions\":[]}".utf8).write(to: export)
        let ready = try XCTUnwrap(ChargeEmail.prepare(export))
        XCTAssertEqual(ready.lastPathComponent, ChargeSend.NAME, "small: attached as it is, under Android's name")
        XCTAssertFalse(FileManager.default.fileExists(atPath: export.path))
        XCTAssertEqual(try Data(contentsOf: ready), Data("{\"sessions\":[]}".utf8))
        // An export that is gone (each export has its own folder): nothing prepared, nothing left.
        let other = folder.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        XCTAssertNil(ChargeEmail.prepare(other.appendingPathComponent("missing.json")))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: other.path), [])
    }
}
