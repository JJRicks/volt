// Service › Issue reports and the report email (Android's MoreScreen.reportLink/reportIssue and MainActivity's
// showEmailSheet/showDiagnosticsPreview). The sheet says who the email goes to, offers the diagnostics file (on by
// default, its choice kept: report_diagnostics), shows the exact file on Preview, and Open email opens a Mail draft
// the owner reads and sends. Where Mail isn't set up the share sheet takes the same text and file. Volt never sends
// anything itself and calls no server.
import MessageUI
import SwiftUI
import UIKit
import VoltKit

/// One report email: the words and the file it may carry, fixed when the sheet opens.
struct ReportDraft: Identifiable, Hashable {
    let id = UUID()
    let subject: String
    let body: String
    /// The diagnostics file (DiagnosticsBundle.json), or nil when it couldn't be prepared or would carry a private value.
    let file: String?
    /// Runs once the owner sent it (Mail says sent, or the share sheet completed): a compatibility report's "sent".
    var sent: (() -> Void)?
    /// The words when the file goes with them, where they say so (the compatibility email); nil: the same as `body`.
    var attachedBody: String?

    /// The words for this email: `attachedBody` when the file goes with it.
    func body(attached: Bool) -> String { attached ? attachedBody ?? body : body }

    static let to = ReportInvite.ADDRESS

    /// How the email leaves Volt: a Mail draft, or the share sheet when Mail can't send.
    enum Delivery: Equatable { case mail, share }
    static func delivery(canSendMail: Bool) -> Delivery { canSendMail ? .mail : .share }

    /// The file goes only when there is one and the owner left Include diagnostics on.
    func attachment(include: Bool) -> String? { include ? file : nil }

    /// The share sheet's text: the address first (a share sheet has no recipient), then the subject and body.
    var shareText: String { shareText(attached: false) }
    func shareText(attached: Bool) -> String { L.reportTo(ReportDraft.to) + "\n" + subject + "\n\n" + body(attached: attached) }

    static func ==(a: ReportDraft, b: ReportDraft) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Report an issue (IssueReport): Volt's and iOS's versions, the iPhone model and the selected scooter's model line.
    static func issue(_ model: AppModel) -> ReportDraft {
        let version = AppModel.appVersion
        // The model line and its "(simulated)" mark come from the same connection: a simulation that ended still
        // names its model on Home, so the report says it was simulated (Android's descriptor.simulated).
        let simulated = model.homeConnection?.isSimulated == true
        let line = ModelRegistry.modelLineWithId(model.homeDescriptor)
        let body = IssueReport.body(appVersion: version, iosVersion: AppModel.iosVersion, phone: AppModel.phoneModel, scooterModel: line,
                                    simulated: simulated)
        return ReportDraft(subject: IssueReport.subject(version), body: body, file: model.diagnosticsFile())
    }
}

/// Service › Issue reports: Report an issue, centred, as Android's link.
struct IssueReportsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    var body: some View {
        VoltPage(title: L.serviceReports, page: HubPages.serviceReports) {
            IssueReportLink()
                .searchAnchor(HubSearchTables.settingReportIssue)
        }
    }
}

/// MoreScreen.reportLink: "Report an issue", centred, 13.5 sp medium in the accent, at least 48 dp tall with 16 dp at
/// each side. Android draws the same link under Settings' version footer and on Service › Issue reports.
struct IssueReportLink: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    static let type = VoltTypeSpec(.medium, 13.5, .footnote)
    static let minHeight: CGFloat = 48, sidePadding: CGFloat = 16

    var body: some View {
        Button { router.reportDraft = ReportDraft.issue(model) } label: {
            Text(L.reportIssue)
                .font(Self.type.font)
                .foregroundStyle(VoltPalette.accentText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Self.sidePadding)
                .frame(minHeight: Self.minHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("more-report-issue")
    }
}

/// The report email sheet (MainActivity.showEmailSheet).
struct ReportSheet: View {
    let draft: ReportDraft
    @AppStorage(PrefsRegistry.App.reportDiagnostics.name) private var include = true
    @State private var previewing = false
    @State private var mail: ReportDraft?
    @State private var share: ReportDraft?
    @State private var refusal: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L.reportEmailTitle).font(VoltType.pageTitle.font).foregroundStyle(VoltPalette.text).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button(L.close) { dismiss() }.font(VoltType.button.font).foregroundStyle(VoltPalette.accentText)
                }
                Text(L.reportTo(ReportDraft.to)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).textSelection(.enabled)
                    .padding(.horizontal, 4)
                VStack(alignment: .leading, spacing: 6) {
                    includeRow
                    Text(draft.file == nil ? L.reportNoBundle : L.reportDiagnosticsNoteIos)
                        .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .accessibilityIdentifier("diagnostics-note")
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.surface))
                Button(action: open) {
                    Text(L.reportOpenEmail).font(VoltType.button.font).frame(maxWidth: .infinity, minHeight: 48)
                        .background(Capsule().fill(VoltPalette.accent)).foregroundStyle(.white)
                }
                .buttonStyle(.voltRow)
                .accessibilityIdentifier("email-open")
            }
            .padding(20)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .sheet(isPresented: $previewing) { if let file = draft.file { DiagnosticsPreview(file: file) } }
        #if DEBUG
        .onAppear { if RenderSetup.current?.screen == "report-preview" { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { previewing = true } } }
        #endif
        .sheet(item: $mail) { d in
            MailDraft(draft: d, attachment: d.attachment(include: include)) { sent in mail = nil; if sent { d.sent?(); dismiss() } }.ignoresSafeArea()
        }
        .sheet(item: $share) { d in
            ReportShareSheet(draft: d, attachment: d.attachment(include: include)) { completed in share = nil; if completed { d.sent?() }; dismiss() }
        }
        .alert(refusal ?? "", isPresented: Binding(get: { refusal != nil }, set: { if !$0 { refusal = nil } })) { Button(L.close, role: .cancel) {} }
    }

    /// The Include diagnostics row: a check box, the label's narrow ladder (full, then short), Preview beside it; where
    /// even the short label and Preview don't fit on one line (the largest text on a small iPhone), Preview goes below.
    private var includeRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { includeToggle(L.reportInclude); previewButton }
            HStack(spacing: 6) { includeToggle(L.reportIncludeShort); previewButton }
            VStack(alignment: .leading, spacing: 0) { includeToggle(L.reportIncludeShort, fixed: false); previewButton }
        }
    }

    private func includeToggle(_ label: String, fixed: Bool = true) -> some View {
        let enabled = draft.file != nil
        let on = enabled && include
        return Button { if enabled { include.toggle() } } label: {
            HStack(spacing: 6) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22)).foregroundStyle(!enabled ? VoltPalette.muted : on ? VoltPalette.accent : VoltPalette.muted)
                    .frame(width: 36, height: 36)
                Text(label)
                    .font(VoltType.cardHeading.font)
                    .foregroundStyle(enabled ? VoltPalette.text : VoltPalette.muted)
                    .fixedSize(horizontal: fixed, vertical: true)
                    .lineLimit(fixed ? 1 : nil)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .disabled(!enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.reportInclude)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("diagnostics-row")
    }

    @ViewBuilder private var previewButton: some View {
        if draft.file != nil {
            Button(L.reportPreview) { previewing = true }
                .font(VoltType.button.font).foregroundStyle(VoltPalette.accentText).lineLimit(1).fixedSize()
                .frame(minWidth: 48, minHeight: 48)
                .accessibilityLabel(L.reportPreviewDescription)
                .accessibilityIdentifier("diagnostics-preview")
        }
    }

    private func open() {
        switch ReportDraft.delivery(canSendMail: MFMailComposeViewController.canSendMail()) {
        case .mail: mail = draft
        case .share: share = draft
        }
    }
}

/// The exact diagnostics file, in blocks of 40 lines (DiagnosticsBundle.previewBlocks), so a large file opens at once.
struct DiagnosticsPreview: View {
    let file: String
    @Environment(\.dismiss) private var dismiss
    /// The report's monospaced text: 12 pt at the default size (Android's 12 sp), scaled with the iPhone's text size, and
    /// with Volt's own Text size where it's drawn.
    @ScaledMetric(relativeTo: .caption) private var monoSize: CGFloat = 12

    var body: some View {
        let bytes = file.utf8.count
        let size = bytes < 1024 ? L.reportSizeBytes(bytes) : L.reportSizeKb(String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), Double(bytes) / 1024))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L.reportDiagnosticsTitle).font(VoltType.pageTitle.font).foregroundStyle(VoltPalette.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(L.close) { dismiss() }.font(VoltType.button.font).foregroundStyle(VoltPalette.accentText)
            }
            Text(L.reportPreviewBody(DiagnosticsSnapshots.NAME, size)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(DiagnosticsBundle.previewBlocks(file).enumerated()), id: \.offset) { _, block in
                        Text(block).font(.system(size: monoSize * VoltTextScale.factor(for: .caption), design: .monospaced)).foregroundStyle(VoltPalette.text).textSelection(.enabled)
                    }
                }
                .padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.surface))
            .accessibilityIdentifier("diagnostics-preview-list")
        }
        .padding(20)
        .background(VoltPalette.background.ignoresSafeArea())
    }
}

/// A Mail draft the owner reads and sends; Volt sends nothing itself.
struct MailDraft: UIViewControllerRepresentable {
    let draft: ReportDraft
    let attachment: String?
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = context.coordinator
        mail.setToRecipients([ReportDraft.to])
        mail.setSubject(draft.subject)
        mail.setMessageBody(draft.body(attached: attachment != nil), isHTML: false)
        if let attachment { mail.addAttachmentData(Data(attachment.utf8), mimeType: DiagnosticsSnapshots.TYPE, fileName: DiagnosticsSnapshots.NAME) }
        return mail
    }
    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let done: (Bool) -> Void
        init(_ done: @escaping (Bool) -> Void) { self.done = done }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            // Only a sent email counts (a saved draft may never go): Android can't tell and counts the hand-off.
            done(result == .sent)
        }
    }
}

/// The share sheet with the report's text and, when included, the file (a snapshot written for this report).
struct ReportShareSheet: UIViewControllerRepresentable {
    let draft: ReportDraft
    let attachment: String?
    let done: (_ completed: Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let items = ReportShareSheet.items(draft, attachment: attachment, caches: caches, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in done(completed) }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    /// What the share sheet gets: the text, then (when included) the file as a fresh snapshot (DiagnosticsSnapshots).
    static func items(_ draft: ReportDraft, attachment: String?, caches: URL?, nowMs: Int64) -> [Any] {
        guard let attachment, let caches, let file = try? DiagnosticsSnapshots.write(attachment, in: caches, nowMs: nowMs) else {
            return [draft.shareText(attached: false)]
        }
        return [draft.shareText(attached: true), file]
    }
}

extension L {
    static var serviceReports: String { TextCatalog.string("hub_page_service_reports") }
    static var reportIssue: String { TextCatalog.string("more_report_issue") }
    static var reportEmailTitle: String { TextCatalog.string("main_report_email_title") }
    static func reportTo(_ address: String) -> String { TextCatalog.string("main_report_to", address) }
    static var reportInclude: String { TextCatalog.string("main_report_include") }
    static var reportIncludeShort: String { TextCatalog.string("main_report_include_short") }
    static var reportPreview: String { TextCatalog.string("main_report_preview") }
    static var reportPreviewDescription: String { TextCatalog.string("main_report_preview_description") }
    static var reportNoBundle: String { TextCatalog.string("main_report_no_bundle") }
    /// Android's note promises the selected scooter's charging history too, which the iPhone's file doesn't carry yet
    /// (no charge evidence on the iPhone): this one names only what goes.
    static var reportDiagnosticsNoteIos: String { TextCatalog.string("ios_report_diagnostics_note") }
    static var reportOpenEmail: String { TextCatalog.string("main_report_open_email") }
    static var reportDiagnosticsTitle: String { TextCatalog.string("main_report_diagnostics_title") }
    static func reportPreviewBody(_ name: String, _ size: String) -> String { TextCatalog.string("main_report_preview_body", name, size) }
    static func reportSizeBytes(_ bytes: Int) -> String { TextCatalog.plural("main_report_size_bytes", bytes, bytes) }
    static func reportSizeKb(_ kb: String) -> String { TextCatalog.string("main_report_size_kb", kb) }
}
