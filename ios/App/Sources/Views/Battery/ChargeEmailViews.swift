// Battery & charging › Charge history & recordings › Email to Volt (MoreScreen.sendChargeRecordings and MainActivity's
// emailChargeRecordings/openChargeEmail): this scooter's charge recordings, exported as Export charge recordings does,
// attached to an email to Volt's report address. A Mail draft the person reads and sends; where Mail isn't set up, the
// share sheet takes the same words and file. Volt sends nothing itself and calls no server. The file is named as
// Android's (volt-charge-recordings.json, gzip-compressed over 25 MB: ChargeSend.prepare); the subject is fixed English
// for the developer's inbox and names the model taken at the tap (a simulated scooter's is left out: the recordings are
// the saved scooter's); the body is Volt's version and that model only. The invite to record charges counts as answered
// (ChargeInvite.SENT) only once the email was sent, or the share sheet completed. The prepared email goes through the
// mailbox (ChargeEmailPost), presented from the app's root, so a page rebuilt or left meanwhile never loses it.

import MessageUI
import SwiftUI
import UIKit
import VoltKit

/// One Email to Volt: the prepared file and the words, fixed at the tap.
struct ChargeEmail: Identifiable {
    let id = UUID()
    /// The recordings, ready to attach (ChargeSend.ready), in their own temporary folder.
    let file: URL
    let subject: String
    let body: String

    /// The words for this version and model line (IssueReport.chargeRecordingsSubject and chargeRecordingsBody).
    init(file: URL, version: String, model: String) {
        self.file = file
        subject = IssueReport.chargeRecordingsSubject(version, model.isEmpty ? nil : model)
        body = IssueReport.chargeRecordingsBody(version, model)
    }

    /// How the file is attached: its name and type (compressed exactly when it is *.gz).
    var attachment: ChargeSend.Attachment { ChargeSend.of(file) }

    /// The share sheet's text: the address first (a share sheet has no recipient), then the subject and body.
    var shareText: String { L.reportTo(ReportInvite.ADDRESS) + "\n" + subject + "\n\n" + body }

    /// The model line taken at the tap: the scooter whose recordings go, never a simulation's (ModelRegistry.modelLineWithId).
    static func modelLine(_ descriptor: DeviceDescriptor?, simulated: Bool) -> String {
        ModelRegistry.modelLineWithId(simulated ? nil : descriptor)
    }

    /// An export made ready to attach, off the main thread (ChargeRecordingController.export's prepare): renamed to the attachment's own name, then compressed when it
    /// is over 25 MB (ChargeSend.prepare). Nil when it couldn't be prepared (nothing it made is left).
    static func prepare(_ export: URL) -> URL? {
        let named = export.deletingLastPathComponent().appendingPathComponent(ChargeSend.NAME)
        do {
            if named != export {
                try? FileManager.default.removeItem(at: named)
                try FileManager.default.moveItem(at: export, to: named)
            }
            return try ChargeSend.prepare(named)
        } catch {
            try? FileManager.default.removeItem(at: named)
            return nil
        }
    }
}

/// The Mail draft with the recordings attached; `done` hears whether it was sent (a saved draft may never go).
struct ChargeMailDraft: UIViewControllerRepresentable {
    let email: ChargeEmail
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients([ReportInvite.ADDRESS])
        mail.setSubject(email.subject)
        mail.setMessageBody(email.body, isHTML: false)
        let attachment = email.attachment
        if let data = try? Data(contentsOf: email.file, options: .mappedIfSafe) {
            mail.addAttachmentData(data, mimeType: attachment.type, fileName: attachment.name)
        }
        return mail
    }
    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let done: (Bool) -> Void
        init(_ done: @escaping (Bool) -> Void) { self.done = done }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            done(result == .sent)
        }
    }
}

/// The share sheet with the words and the file, where Mail isn't set up; `done` hears whether it completed.
struct ChargeEmailShare: UIViewControllerRepresentable {
    let email: ChargeEmail
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [email.shareText, email.file], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in done(completed) }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The Email to Volt card: its row (disabled with no scooter chosen or while an export is written) and its footnote.
struct ChargeSendCard: View {
    @ObservedObject var charges: ChargeRecordingController
    let model: AppModel
    /// Where its refusals are said (the page's message card).
    let say: (String) -> Void

    var body: some View {
        let profile = model.activeScooter?.id.uuidString
        let enabled = ChargeSend.rowEnabled(true, profile != nil, charges.exporting)
        VStack(alignment: .leading, spacing: 6) {
            chargeGroupCard {
                Button { send(profile) } label: {
                    ChargeSubtitledRow(symbol: "envelope", title: L.chargeSendRow, sub: nil, muted: !enabled || charges.recording)
                }
                .buttonStyle(.voltRow)
                .disabled(!enabled)
                .accessibilityIdentifier("charge-send-action")
            }
            Text(L.chargeSendNote)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .accessibilityIdentifier("charge-send-note")
        }
    }

    /// MoreScreen.sendChargeRecordings: refused while a charge is recorded (said) or an export is written (quiet). The
    /// prepared file, or the failure, goes to the mailbox: whichever screen shows Volt then presents it (ChargeEmailHost).
    private func send(_ profile: String?) {
        guard let profile else { say(L.chooseScooterFirst); return }
        if charges.recording { say(L.chargeSendBusy); return }
        let line = ChargeEmail.modelLine(model.connection?.session?.descriptor ?? model.homeDescriptor,
                                         simulated: model.connection?.isSimulated == true)
        let post = model.chargeEmails
        // Prepared (renamed, compressed over 25 MB) while the export still counts as running (#817 r1).
        let started = charges.export(profile: profile, prepare: ChargeEmail.prepare) { ready in
            post.deliver(ready.map { ChargeSend.Export($0, line) } ?? ChargeSend.Export.failed(charges.statusText))
        }
        if !started && charges.recording { say(L.chargeSendBusy) }
    }
}

/// Email to Volt's hand-over (ChargeSend.MAILBOX): a prepared email waits here for whichever screen shows Volt, so a page
/// rebuilt or left while a large export was prepared (a text-size change, Back) never loses it, nor one riding mode covers.
final class ChargeEmailPost: ObservableObject {
    let mailbox = ChargeSend.Mailbox()
    /// The email the app's root presents now (Mail, or the share sheet where Mail isn't set up).
    @Published var mail: ChargeEmail?
    @Published var share: ChargeEmail?
    /// A failed export, said where Volt shows (the rides' message, Android's toast).
    var say: (String) -> Void = { _ in }
    private var receiver: ChargeSend.Receiver?
    let now: () -> Int64

    init(now: @escaping () -> Int64 = { SessionClock.continuousMs() }) { self.now = now }

    func deliver(_ export: ChargeSend.Export) { mailbox.deliver(export, now()) }

    /// The roots on screen now (a rebuild may show the new one before the old one goes) and the export that arrived with
    /// none on screen: riding mode's full-screen cover hides the root for a whole ride, longer than the mailbox's two
    /// minutes, so the post stays registered and keeps it itself until a root shows again (#826 round 1 follow-up).
    private var shownRoots = 0
    private(set) var waiting: ChargeSend.Export?

    /// A root shows: register once (the post lives as long as the app), then present what waited for it.
    func rootAppeared() {
        if receiver == nil {
            let r = ChargeSend.Receiver { [weak self] export in DispatchQueue.main.async { self?.arrived(export) } }
            receiver = r
            mailbox.register(r, now())
        }
        shownRoots += 1
        // On the next turn: a cover going away finishes before a sheet can show.
        if let w = waiting { waiting = nil; DispatchQueue.main.async { [weak self] in self?.arrived(w) } }
    }

    /// A root went (riding mode covered it, or a rebuild replaced it): what arrives now waits for the next one.
    func rootGone() { shownRoots = max(0, shownRoots - 1) }

    func arrived(_ export: ChargeSend.Export) {
        guard shownRoots > 0 else {
            // One at a time, as the mailbox holds: an older one waiting is dropped and its file deleted.
            if let old = waiting, old !== export, old.file == nil || old.file != export.file { old.discard() }
            waiting = export
            return
        }
        present(export)
    }

    private func present(_ export: ChargeSend.Export) {
        if let failure = export.failure { let text = failure(); say(text.isEmpty ? L.chargeExportFailed : text); return }
        guard let file = export.file else { return }
        // One email at a time: one already open keeps its place, and this one's file goes.
        if mail != nil || share != nil { ChargeRecordingController.removeExport(file); return }
        let email = ChargeEmail(file: file, version: AppModel.appVersion, model: export.model)
        if MFMailComposeViewController.canSendMail() { mail = email } else { share = email }
    }
}

/// The app root's presenter for Email to Volt's prepared email (Android's activity, which emails what the mailbox hands it).
struct ChargeEmailHost: ViewModifier {
    @EnvironmentObject private var model: AppModel

    func body(content: Content) -> some View { content.modifier(ChargeEmailSheets(post: model.chargeEmails, model: model)) }
}

private struct ChargeEmailSheets: ViewModifier {
    @ObservedObject var post: ChargeEmailPost
    let model: AppModel

    func body(content: Content) -> some View {
        content
            .onAppear { post.say = { [weak model] in model?.rides.notify($0) }; post.rootAppeared() }
            .onDisappear { post.rootGone() }
            .sheet(item: $post.mail, onDismiss: { ChargeRecordingController.removeExport(post.mail?.file) }) { email in
                ChargeMailDraft(email: email) { sent in finished(email, sent); post.mail = nil }.ignoresSafeArea()
            }
            .sheet(item: $post.share, onDismiss: { ChargeRecordingController.removeExport(post.share?.file) }) { email in
                ChargeEmailShare(email: email) { completed in finished(email, completed); post.share = nil }
            }
    }

    /// The email went (Mail says sent, or the share sheet completed): the invite counts as answered.
    private func finished(_ email: ChargeEmail, _ sent: Bool) {
        if sent { model.settings.set(ChargeInvite.SENT, forKey: ChargeInvite.KEY) }
        ChargeRecordingController.removeExport(email.file)
    }
}

extension L {
    /// HubText.chargeSendRow: "Email to Volt".
    static var chargeSendRow: String { TextCatalog.string("compat_email") }
    static var chargeSendNote: String { TextCatalog.string("hub_charge_send_note") }
    static var chargeSendBusy: String { TextCatalog.string("hub_charge_send_busy") }
}
