// Couldn't connect (MainActivity.showConnectionReportOffer and showConnectionPicker): Volt's offer at the app's root,
// then "Which scooter is this?", then the email to read before sending, in one sheet. Diagnostics/AppModel+ConnectReport
// decides when it is due and writes the email.
import MessageUI
import SwiftUI
import VoltKit

/// Asks once a second whether the offer is due (MainActivity runs maybeOfferConnectionReport on each connection
/// change), never over another sheet, riding mode or setup, and only with Volt in front.
struct ConnectReportRoot: View {
    let content: AnyView
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @Environment(\.scenePhase) private var scenePhase
    @State private var flow: ConnectReportFlow?
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        content
            .sheet(item: $flow) { ConnectReportSheet(flow: $0, stage: renderStage) }
            .onReceive(tick) { now in offer(now) }
            #if DEBUG
            // Renders: "connect-report-offer" and "connect-report-picker" open the sheet on the saved scooter.
            .onAppear {
                guard let screen = RenderSetup.current?.screen, screen.hasPrefix("connect-report"), let s = model.saved.first else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { flow = ConnectReportFlow(scooter: s.id) }
            }
            #endif
    }

    private var renderStage: ConnectReportSheet.Stage {
        #if DEBUG
        if RenderSetup.current?.screen == "connect-report-picker" { return .picker }
        #endif
        return .offer
    }

    private func offer(_ now: Date) {
        #if DEBUG
        if RenderSetup.current != nil { return }
        #endif
        guard flow == nil,
              CompatRootSheet.screenAllows(path: router.path, sheetsOpen: !router.sheets.isEmpty || router.compatFlow != nil,
                                           covered: RidingHost.pageCovered(), active: scenePhase == .active),
              let s = model.connectReportScooter(nowMs: Int64(now.timeIntervalSince1970 * 1000)) else { return }
        AppModel.connectOffered.insert(s.id.uuidString)
        flow = ConnectReportFlow(scooter: s.id)
    }
}

/// The offer (title, why, who it goes to, what it holds; Send details, Not now, Don't ask again), then the model
/// question with Send, which opens the email. Closing the question, or swiping the sheet away, asks again in three days.
struct ConnectReportSheet: View {
    let flow: ConnectReportFlow
    var stage: Stage = .offer
    enum Stage { case offer, picker }
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var shown: Stage?
    @State private var choice: ScooterModels.Choice?
    @State private var mail: ReportDraft?
    @State private var share: ReportDraft?
    /// Answered (Not now, Don't ask again, or sent): nothing more to store when the sheet goes.
    @State private var answered = false

    var body: some View {
        Group {
            switch shown ?? stage {
            case .offer: offer
            case .picker: picker
            }
        }
        .background(VoltPalette.background.ignoresSafeArea())
        // The question closed without sending asks again in three days (showConnectionPicker's close). The offer itself
        // dismissed without an answer stores nothing: it was offered this session, and asks again next time Volt opens.
        .onDisappear { if !answered && (shown ?? stage) == .picker { model.answerConnectReport(flow.scooter, ReportInvite.later(nowMs())) } }
        .sheet(item: $mail) { d in
            MailDraft(draft: d, attachment: nil) { sent in
                mail = nil
                if sent { answered = true; d.sent?(); dismiss() }
            }
            .ignoresSafeArea()
        }
        .sheet(item: $share) { d in
            ReportShareSheet(draft: d, attachment: nil) { completed in
                share = nil
                if completed { answered = true; d.sent?(); dismiss() }
            }
        }
    }

    private func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// Android's offer: the title, its words, then Send details, Not now and Don't ask again (no round close: Not now
    /// is the answer; a swipe down asks again next time Volt opens).
    private var offer: some View {
        VoltSheet(title: L.connectReportTitle, roundClose: false) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L.connectReportBody).font(VoltType.body.font).foregroundStyle(VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                Text(L.reportTo(ReportDraft.to)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).textSelection(.enabled)
                Text(L.connectReportPrivacy).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
            }
        } bottom: {
            VStack(spacing: 10) {
                Button(L.connectReportSendDetails) { shown = .picker }
                    .buttonStyle(VoltPrimaryButtonStyle()).accessibilityIdentifier("connect-report-send-details")
                Button(L.reportNotNow) { answer(ReportInvite.later(nowMs())) }
                    .buttonStyle(VoltSecondaryButtonStyle()).accessibilityIdentifier("connect-report-not-now")
                Button(L.reportDontAsk) { answer("never") }
                    .buttonStyle(VoltSecondaryButtonStyle()).accessibilityIdentifier("connect-report-never")
            }
        }
    }

    private func answer(_ value: String) {
        model.answerConnectReport(flow.scooter, value)
        answered = true
        dismiss()
    }

    private var picker: some View {
        // sheetContent's head (Android's showTallSheet): the title bold on the left and the round close.
        let title = VoltSheetHeader(title: L.reportWhich, close: { dismiss() }).padding(.bottom, 6)
        return VStack(alignment: .leading, spacing: 0) {
            if typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) { title; ModelPickerList(choice: $choice, scrolls: false).padding(.horizontal, VoltMetrics.pageSide) }
                }
                .scrollDismissesKeyboard(.immediately)
            } else {
                title
                ModelPickerList(choice: $choice, scrolls: true).padding(.horizontal, VoltMetrics.pageSide)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(choice == nil ? L.connectReportChooseSend : L.connectReportEmailNext)
                    .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4).padding(.top, 12)
                    .accessibilityIdentifier("connect-report-status")
                Button(L.connectReportSend) { send() }.buttonStyle(VoltPrimaryButtonStyle()).disabled(choice == nil)
                    .padding(.top, 10).accessibilityIdentifier("connect-report-send")
            }
            .padding(.horizontal, VoltMetrics.pageSide)
        }
        .padding(.bottom, 20)
    }

    /// Send: the email opens (Mail, or the share sheet where Mail isn't set up) for the owner to read and send.
    private func send() {
        guard let choice else { return }
        // showConnectionPicker's send: the owner's answer is kept on the scooter first (rememberModel, Not sure never
        // clearing an earlier one), whether or not the email goes.
        model.rememberModel(flow.scooter, choice, cleared: false)
        let draft = model.connectReportDraft(flow.scooter, choice: choice)
        switch ReportDraft.delivery(canSendMail: MFMailComposeViewController.canSendMail()) {
        case .mail: mail = draft
        case .share: share = draft
        }
    }
}

extension L {
    static var connectReportTitle: String { TextCatalog.string("main_report_failure_title") }
    static var connectReportBody: String { TextCatalog.string("main_report_failure_body") }
    static var connectReportPrivacy: String { TextCatalog.string("ios_report_failure_privacy") }
    static var connectReportSendDetails: String { TextCatalog.string("main_report_send_details") }
    static var connectReportSend: String { TextCatalog.string("main_report_send") }
    static var connectReportEmailNext: String { TextCatalog.string("main_report_email_next") }
    static var connectReportChooseSend: String { TextCatalog.string("main_report_choose_send") }
}
