// The read-only compatibility check as the app runs it (Android's BleController.startDiscovery guard and MainActivity's
// report offer): starting and stopping it, Volt's once-per-new-model offer to run it and email the report (an answer
// per Model ID kept in settings: "never", "sent" or "later:<ms>"; one offer per Model ID per app session), and the
// email itself, through Report an issue's sheet with the compatibility report in its diagnostics file.
import Foundation
import VoltKit

/// One run of Help support your model's sheet: Volt's offer, then "Which scooter is this?" while the check runs, then
/// the email. From the Compatibility test page's Email to Volt it starts at "Which scooter is this?" with the finished
/// check's report and stores no answer to the offer.
struct CompatFlow: Identifiable, Hashable {
    let id = UUID()
    /// The advertised Model ID the offer's answer is kept under ("" when the scooter has none).
    let model: String
    /// The saved scooter the check runs on: a report never goes out for another one.
    let scooter: UUID?
    /// Opened by Volt's offer (its answers are stored).
    let invite: Bool
    /// The check the page already finished, or nil when this flow runs its own.
    let finished: CompatibilityReport?

    static func ==(a: CompatFlow, b: CompatFlow) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension AppModel {
    /// Models offered this app session (Android's static reportInvited: it survives the screen being rebuilt).
    @MainActor static var reportInvited = Set<String>()

    /// A ride, a charge recording or a measuring hold: the check waits for them (BleController's recording flag).
    var checkBlockedByRecording: Bool { let r = workReasons; return r.recording || r.chargeRecording || r.holding }

    /// Starts the check on the connected scooter; the words to show when it can't start, or nil once it runs.
    func startCompatibilityCheck() -> String? {
        guard let c = connection else { return TextCatalog.string("ble_connect_first") }
        // While the ride library is opening (and may resume a ride it recovers), a ride may still be about to record. A
        // failed open recovers nothing, so it doesn't hold the check (#788 r1 P3).
        if rides.openingLibrary && !c.isSimulated { return L.serviceStarting }
        return c.startCheck(recording: checkBlockedByRecording)
    }

    /// A ride or charge recording (or a measuring hold) that starts while the check runs stops it, so the recording gets
    /// its battery reads again at once (BleController.visibility: `if(started&&discovering)stopDiscovery()`). A
    /// simulation's check runs on, as Android's simulated link has no recording flag. Called on every recording change.
    func stopCheckForRecording() {
        guard let c = connection, c.checking, !c.isSimulated, checkBlockedByRecording else { return }
        c.stopCheck()
    }

    /// BleController.discoveryAllowed: connected, no check running, nothing recording, no change in flight.
    var compatibilityCheckAllowed: Bool {
        guard let c = connection, c.phase == .ready, !c.checking else { return false }
        if c.isSimulated { return true }
        return !checkBlockedByRecording && !rides.openingLibrary && c.session?.pendingChange == nil
    }

    /// The Model ID Volt should offer to check now, or nil (MainActivity.maybeInviteReport, given a settled connection):
    /// a real scooter of a model Volt has no report for, not offered yet this session, whose stored answer lets Volt ask.
    @MainActor func reportInviteModel(nowMs: Int64) -> String? {
        guard let c = connection, !c.isSimulated, compatibilityCheckAllowed else { return nil }
        let pid = ReportInvite.model(c.session?.descriptor)
        guard !pid.isEmpty, !AppModel.reportInvited.contains(pid),
              ReportInvite.due(settings.string(forKey: ReportInvite.PREFIX + pid), nowMs: nowMs) else { return nil }
        return pid
    }

    /// BleController.markReported: the journal entries a sent (or saved) report included keep their results but may now
    /// be pruned; an entry changed since the report was built stays unreported. A failure leaves them unreported.
    func markReported(_ report: CompatibilityReport?) {
        guard let report, !report.included.isEmpty else { return }
        try? testJournal.markReported(report.included, wallMs: Int64(Date().timeIntervalSince1970 * 1000))
    }

    /// The owner's answer to the offer for this Model ID: "never", "sent" or ReportInvite.later(now).
    func answerReportInvite(_ pid: String, _ answer: String) {
        guard !pid.isEmpty else { return }
        settings.set(answer, forKey: ReportInvite.PREFIX + pid)
    }

    /// The report email for a finished check (MainActivity.finishReport → showEmailSheet): the owner's model answer
    /// first, the report as its preview shows it, the drive modes the owner named (DriveModeStep) with the answers, and
    /// the diagnostics file carrying the same report. Sending it stores "sent" for the offer and thanks the owner.
    func compatibilityDraft(_ report: CompatibilityReport, flow: CompatFlow, choice: ScooterModels.Choice?,
                            modes: DriveModeSurvey? = nil) -> ReportDraft {
        let pid = flow.model
        var draft = ReportDraft(subject: ReportInvite.subject(pid), body: ReportInvite.body(report, model: choice, modes: modes, modelId: pid),
                                file: diagnosticsFile(report: report)) { [weak self] in
            // Its tries now travel with a report the owner is sending (MainActivity's onSent: markReported).
            self?.markReported(report)
            self?.answerReportInvite(pid, "sent")
            self?.rides.notify(TextCatalog.string("main_report_thanks_report"))
        }
        draft.attachedBody = ReportInvite.body(report, model: choice, modes: modes, modelId: pid, attached: true)
        return draft
    }
}
