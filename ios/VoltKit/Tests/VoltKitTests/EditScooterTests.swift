// My scooters › Edit scooter (F3): the owner's model answer on a saved scooter (ScooterProfiles.Profile.ownerModel and
// ModelRegistry.ownerModel / modelName / photo), the dialog's rules (MoreScreen.editScooter, MainActivity.rememberModel)
// and DriveModeStep's live-mode rule. ModelRegistry's own answer rules are golden-tested in ControlsParityTests.
import XCTest
@testable import VoltKit

final class EditScooterTests: XCTestCase {
    private let unknownPid = "39991"

    // MARK: the saved scooter

    func testAListSavedBeforeTheAnswerDecodesWithNone() throws {
        let old = #"[{"id":"C0000000-0000-4000-8000-00000000000C","name":"Mine","advertisedPid":"25382"}]"#
        let list = try JSONDecoder().decode([SavedScooter].self, from: Data(old.utf8))
        XCTAssertEqual(list.first?.ownerModel, "")
        XCTAssertEqual(list.first?.name, "Mine")
        let again = try JSONDecoder().decode([SavedScooter].self, from: try JSONEncoder().encode([SavedScooter(advertisedPid: unknownPid, ownerModel: "GT5 Max")]))
        XCTAssertEqual(again.first?.ownerModel, "GT5 Max", "kept across a restart")
    }

    /// ModelRegistry.modelName: Volt's own name first; the answer only while Volt can't name the scooter itself.
    func testTheAnswerNamesAndPicturesOnlyUntilVoltKnows() {
        let answered = SavedScooter(advertisedPid: unknownPid, ownerModel: "GT5 Max")
        XCTAssertEqual(answered.modelName, "GT5 Max")
        XCTAssertEqual(answered.descriptor.ownerModel, "GT5 Max")
        XCTAssertEqual(ModelRegistry.photo(answered.descriptor), ModelRegistry.photo(DeviceDescriptor.of(serial: nil, advertisedPid: "25462", advertisedWallMs: 1)),
                       "pictured as the model it names")
        XCTAssertFalse(ModelRegistry.photo(answered.descriptor).isEmpty)
        XCTAssertEqual(SavedScooter(advertisedPid: unknownPid).modelName, "", "no answer, no name")
        // Volt identifies it: the answer is ignored (and kept).
        XCTAssertEqual(SavedScooter(advertisedPid: "23452", ownerModel: "GT5 Max").modelName, "ST3 Pro")
        XCTAssertEqual(SavedScooter(advertisedPid: "25382", serial: "N2538000US0000001", ownerModel: "GT5 Max").modelName, "UT5 MAX")
        XCTAssertEqual(ModelRegistry.ownerModel(SavedScooter(advertisedPid: "23452", ownerModel: "GT5 Max").descriptor), "")
        // Only an exact listed name counts; an answer over MAX_TYPED is dropped by the descriptor.
        XCTAssertEqual(SavedScooter(advertisedPid: unknownPid, ownerModel: "gt5 max").modelName, "")
        XCTAssertEqual(SavedScooter(advertisedPid: unknownPid, ownerModel: "My own scooter").modelName, "")
        let long = String(repeating: "G", count: ScooterModels.maxTyped + 1)
        XCTAssertEqual(SavedScooter(advertisedPid: unknownPid, ownerModel: long).descriptor.ownerModel, "")
        // The simulator never takes an answer.
        XCTAssertEqual(ModelRegistry.ownerModel(DeviceDescriptor.simulated(unknownPid).withOwnerModel("GT5 Max")), "")
    }

    /// Session.descriptor carries the answer the app gives it (Profile.descriptor's withOwnerModel), and follows a change.
    func testTheLiveDescriptorCarriesTheAnswer() {
        final class Quiet: ScooterLink { func write(_ frame: OutboundFrame) {}; func close() {} }
        let link = Quiet()
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: unknownPid, link: link, scheduler: ManualScheduler())
        XCTAssertEqual(ModelRegistry.modelName(session.descriptor), "")
        session.ownerModel = "GT5 Max"
        XCTAssertEqual(ModelRegistry.modelName(session.descriptor), "GT5 Max")
        session.ownerModel = ""
        XCTAssertEqual(ModelRegistry.modelName(session.descriptor), "", "a cleared answer is gone at once")
    }

    // MARK: the dialog

    func testSaveNameTrimsAndRefusesABlankName() {
        XCTAssertEqual(EditScooter.savedName("  Commuter \n"), "Commuter")
        XCTAssertNil(EditScooter.savedName(""))
        XCTAssertNil(EditScooter.savedName("   "))
        XCTAssertEqual(EditScooter.nameLimit, 60)
    }

    /// #977 r1 F02: Save name writes only a real change; a name longer than the field's limit, opened and saved as it is,
    /// is no change.
    func testSaveNameWritesOnlyARealChange() {
        let long = String(repeating: "n", count: EditScooter.nameLimit + 10)
        XCTAssertFalse(EditScooter.nameChanged(long, opened: long))
        XCTAssertFalse(EditScooter.nameChanged("Commuter ", opened: "Commuter"), "the same name as Save keeps it")
        XCTAssertTrue(EditScooter.nameChanged(String(long.dropLast()), opened: long))
        XCTAssertTrue(EditScooter.nameChanged("Errands", opened: "Commuter"))
        XCTAssertTrue(EditScooter.nameChanged("", opened: "Commuter"))
    }

    func testTheModelQuestionShowsOnlyWhileVoltCantNameIt() {
        XCTAssertFalse(EditScooter.voltNames(SavedScooter(advertisedPid: unknownPid, ownerModel: "GT5 Max").descriptor))
        XCTAssertFalse(EditScooter.voltNames(SavedScooter().descriptor))
        XCTAssertTrue(EditScooter.voltNames(SavedScooter(advertisedPid: "23452").descriptor))
        XCTAssertTrue(EditScooter.voltNames(SavedScooter(advertisedPid: "25382", serial: "N2538000US0000001").descriptor))
        XCTAssertEqual(EditScooter.modelButtonKey(ownerModel: ""), "more_scooters_which_model")
        XCTAssertEqual(EditScooter.modelButtonKey(ownerModel: "GT5 Max"), "more_scooters_change_model")
    }

    /// MainActivity.rememberModel: listed replaces; Not sure clears only from Edit scooter; typed is never kept; the same
    /// answer writes nothing.
    func testRememberModel() {
        let gt5 = ScooterModels.Choice.listed("GT5 Max")
        XCTAssertNotNil(gt5)
        XCTAssertEqual(EditScooter.remembered(gt5, saved: "", cleared: false), "GT5 Max")
        XCTAssertEqual(EditScooter.remembered(gt5, saved: "UT3 Max", cleared: true), "GT5 Max")
        XCTAssertNil(EditScooter.remembered(gt5, saved: "GT5 Max", cleared: true), "unchanged")
        XCTAssertEqual(EditScooter.remembered(.unsure, saved: "GT5 Max", cleared: true), "", "Not sure in Edit scooter clears")
        XCTAssertNil(EditScooter.remembered(.unsure, saved: "GT5 Max", cleared: false), "Not sure in a report keeps the answer")
        XCTAssertNil(EditScooter.remembered(.unsure, saved: "", cleared: true), "nothing to clear")
        XCTAssertNil(EditScooter.remembered(.typedName("My own scooter"), saved: "GT5 Max", cleared: true), "a typed name is never kept")
        XCTAssertEqual(EditScooter.remembered(.typedName("gt5 max"), saved: "", cleared: false), "GT5 Max", "a typed listed name is the listed model")
        XCTAssertNil(EditScooter.remembered(nil, saved: "GT5 Max", cleared: true))
    }

    /// The listed-only sheet: the earlier answer chosen, Save only for a listed or Not sure row the search still shows.
    func testTheModelSheetSavesOnlyAShownRow() {
        XCTAssertEqual(EditScooter.initialChoice("GT5 Max"), ScooterModels.Choice.listed("GT5 Max"))
        XCTAssertNil(EditScooter.initialChoice(""))
        XCTAssertNil(EditScooter.initialChoice("gt5 max"), "only an exact listed answer is chosen")
        let gt5 = ScooterModels.Choice.listed("GT5 Max")
        XCTAssertTrue(EditScooter.choiceShown(gt5, query: ""))
        XCTAssertTrue(EditScooter.choiceShown(gt5, query: "gt5"))
        XCTAssertFalse(EditScooter.choiceShown(gt5, query: "ut3"), "the search hid it")
        XCTAssertTrue(EditScooter.choiceShown(.unsure, query: ""))
        XCTAssertFalse(EditScooter.choiceShown(.unsure, query: "gt"), "Not sure shows only with no search")
        XCTAssertFalse(EditScooter.choiceShown(nil, query: ""))
        XCTAssertTrue(EditScooter.maySave(gt5, shown: true))
        XCTAssertFalse(EditScooter.maySave(gt5, shown: false))
        XCTAssertTrue(EditScooter.maySave(.unsure, shown: true))
        XCTAssertFalse(EditScooter.maySave(.typedName("My own scooter"), shown: true))
        XCTAssertFalse(EditScooter.maySave(nil, shown: true))
    }

    // MARK: Name your drive modes

    private func metric(_ value: Double?, at ms: Int64) -> Metric {
        Metric(group: "ride", key: "driving_mode", label: "Driving mode (raw)", value: value.map { String($0) }, numericValue: value,
                         sourceCmd: 0x70, updatedMs: ms)
    }

    /// DriveModeStep.reading: live only while connected, read in the last 5 s, and since the last disconnection.
    func testTheLiveModeIsFreshAndSinceTheLastDisconnection() {
        var watch = DriveModeWatch()
        XCTAssertEqual(watch.reading(ready: true, metric: metric(3, at: 10_000), nowMs: 10_000), 3)
        XCTAssertEqual(watch.reading(ready: true, metric: metric(3, at: 10_000), nowMs: 15_000), 3, "5 s old is still live")
        XCTAssertNil(watch.reading(ready: true, metric: metric(3, at: 10_000), nowMs: 15_001), "older is stale")
        XCTAssertNil(watch.reading(ready: true, metric: nil, nowMs: 15_001))
        XCTAssertNil(watch.reading(ready: true, metric: metric(nil, at: 15_000), nowMs: 15_001), "no value")
        XCTAssertNil(watch.reading(ready: true, metric: metric(3, at: -1), nowMs: 1), "never read")
        XCTAssertNil(watch.reading(ready: true, metric: metric(2.5, at: 15_000), nowMs: 15_001), "not a mode number")
        XCTAssertNil(watch.reading(ready: true, metric: metric(256, at: 15_000), nowMs: 15_001), "beyond a byte")
        // Disconnected at 20 s: a reading from before (even a fresh one) no longer counts once connected again.
        XCTAssertNil(watch.reading(ready: false, metric: metric(3, at: 19_000), nowMs: 20_000))
        XCTAssertEqual(watch.lostMs, 20_000)
        XCTAssertNil(watch.reading(ready: true, metric: metric(3, at: 19_500), nowMs: 21_000), "read before the disconnection")
        XCTAssertNil(watch.reading(ready: true, metric: metric(3, at: 20_000), nowMs: 21_000), "read at the disconnection")
        XCTAssertEqual(watch.reading(ready: true, metric: metric(11, at: 20_500), nowMs: 21_000), 11, "read after it")
    }

    func testTheStepIsOfferedOnAConnectedScooterThatReportsAMode() {
        XCTAssertTrue(DriveModeWatch.offered(ready: true, driveMode: 2))
        XCTAssertFalse(DriveModeWatch.offered(ready: false, driveMode: 2))
        XCTAssertFalse(DriveModeWatch.offered(ready: true, driveMode: nil))
    }

    /// The step's survey, driven as the screen drives it: the answers go into the report's owner notes.
    func testNamedModesJoinTheReport() {
        let survey = DriveModeSurvey()
        XCTAssertTrue(survey.observe(2)); XCTAssertTrue(survey.name(.ECO))
        XCTAssertTrue(survey.observe(3)); XCTAssertTrue(survey.name(.SPORT))
        XCTAssertFalse(survey.observe(2)); XCTAssertTrue(survey.closed, "back at the first mode: the cycle is closed")
        XCTAssertEqual(survey.summary, "Eco → Sport")
        let notes = OwnerNotes.appendTo("Body", "39991", ScooterModels.Choice.listed("GT5 Max"), survey)
        XCTAssertTrue(notes.contains("Drive modes: Eco → Sport"))
        XCTAssertTrue(notes.contains("\"drive_mode_cycle_closed\": true"))
    }
}
