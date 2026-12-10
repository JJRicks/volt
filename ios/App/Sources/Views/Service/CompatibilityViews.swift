// Service › Compatibility test (Android's HubCompatibilityPage and CompatibilityPanel) and Help support your model
// (MainActivity's report offer, ModelPicker and the report email). The page shows the scooter's identity, runs the
// read-only check (reads only: every change but the lock waits, and the lock stops it), lists its results and previews
// the report; Email to Volt and the offer both ask "Which scooter is this?" from Volt's own list of models, then open
// Report an issue's email sheet with the report. Nothing leaves the phone unless the owner sends it.
// The running and unfinished Experimental controls tries' cards come after the check's buttons (TestReviewSection), and
// the review-only route (recovery: the Scooter banner's and Experimental controls' Review) shows Connect and the cards
// only (CompatibilityPanel.rebuild, java:69-76). Not here: the Save file button
// (the share sheet saves to Files), and Android's optional drive-mode naming step before the email.
import SwiftUI
import UIKit
import VoltKit

extension Route {
    static let compatibility = Route(HubPages.serviceCompatibility)
}

extension Router {
    /// Help support your model's sheet (the offer, "Which scooter is this?", the email), presented from the root.
    var compatFlow: CompatFlow? {
        get { sheets["compat"]?.base as? CompatFlow }
        set { sheets["compat"] = newValue.map(AnyHashable.init) }
    }
}

// MARK: the page

struct CompatibilityView: View {
    /// The review-only route: no new check or report, only the tries to review (CompatibilityPanel.recoveryOnly).
    var recovery = false
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    /// The result groups shown open (Android opens Reads and Controls).
    @State private var expanded: Set<String> = ["reads", "controls"]
    @State private var preview: CompatibilityReport?
    @State private var showJson = false
    /// The report's monospaced text: 12 pt at the default size (Android's 12 sp), scaled with the iPhone's text size, and
    /// with Volt's own Text size where it's drawn.
    @ScaledMetric(relativeTo: .caption) private var monoSize: CGFloat = 12
    @State private var sharing: CompatibilityReport?
    @State private var refusal: String?

    var body: some View {
        let c = model.connection
        let ready = c?.phase == .ready
        let running = c?.checking == true
        let check = c?.check
        VoltPage(title: L.compatTitle, page: HubPages.serviceCompatibility) {
          if recovery {
            TestReviewSection(recovery: true)
          } else {
            identity(c, ready: ready)
            if running, let check {
                progressCard(check)
                Button(L.compatStop) { c?.stopCheck() }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityIdentifier("compat-stop")
            } else if ready && !model.identifyOffered(c) && c?.session?.testing != true {
                Button(check == nil ? L.compatRunCheck : L.compatRunAgain) { run() }
                    .buttonStyle(VoltPrimaryButtonStyle()).accessibilityIdentifier("compat-run")
            }
            if let refusal { note(refusal) }
            if !running, let c, check != nil {
                // A finished check is one tap from Volt's inbox: "Which scooter is this?", then the email.
                Button(L.compatEmail) { email(c) }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityIdentifier("compatibility-email")
            }
            if !running { TestReviewSection(recovery: false) }
            if !running, let c, let check {
                results(c, check)
                if let preview { previewSection(preview) } else {
                    Button(L.compatPreviewReport) {
                        if let r = c.compatibilityReport() { preview = r; showJson = false } else { refusal = L.compatNoFinishedCheck }
                    }
                    .buttonStyle(VoltSecondaryButtonStyle()).accessibilityIdentifier("compat-preview")
                }
            }
            // Android's footer (CompatibilityPanel: ui.caption, 4/8/4/12 dp): the check only reads, tries are in Service ›
            // Experimental controls, and it never changes firmware.
            Text(TextCatalog.string("compat_footer")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(EdgeInsets(top: 8 - VoltMetrics.cardGap, leading: 4, bottom: 12, trailing: 4))
                .accessibilityIdentifier("compat-footer")
          }
        }
        // CompatibilityPanel.refresh: a preview whose tries changed (a review card resolved one, a try finished) is
        // rebuilt, so it never shows or shares a stale try (#908 r2 F01).
        .onChange(of: model.testJournal.revisions(model.connection?.checkSession?.discoveryProfileId ?? "")) { _, _ in
            if let preview, let c = model.connection, c.reportOutdated(preview) { self.preview = c.currentReport(preview) }
        }
        .onChange(of: running) { _, now in
            if now { preview = nil; refusal = nil }
            #if DEBUG
            // Renders: the preview right under the identity once the check is done.
            if !now && RenderSetup.current?.screen == "compat-preview", let r = c?.compatibilityReport() { expanded = []; preview = r }
            #endif
        }
        .sheet(item: $sharing) { r in
            ShareTextSheet(text: r.summary() + "\n" + r.json(), subject: "Volt compatibility report") { completed in
                // Its tries now travel with a report the owner sent: they keep their results but may be pruned. A cancelled
                // share leaves them unreported (BleController.markReported).
                if completed { model.markReported(r) }
                sharing = nil
            }
        }
    }

    private func run() {
        refusal = model.startCompatibilityCheck()
        preview = nil
    }

    private func email(_ c: ScooterConnection) {
        guard let report = c.compatibilityReport() else { refusal = L.compatNoFinishedCheck; return }
        let pid = c.session?.descriptor.rulePid ?? ""
        router.compatFlow = CompatFlow(model: pid, scooter: c.scooterID, invite: false, finished: report)
    }

    // MARK: identity

    @ViewBuilder private func identity(_ c: ScooterConnection?, ready: Bool) -> some View {
        VoltCard {
            VStack(alignment: .leading, spacing: 6) {
                if !ready || c?.session == nil {
                    Text(L.compatConnectToCheck).font(VoltType.body.font).foregroundStyle(VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                    Button(L.compatConnect) { _ = model.connectLast() }.buttonStyle(VoltPrimaryButtonStyle()).padding(.top, 6)
                } else if let c, let s = c.session {
                    let d = s.descriptor, r = ModelRegistry.resolve(d)
                    let line = ModelRegistry.modelLineWithId(d)
                    Text(line.isEmpty ? L.compatModelNotCaptured : line).font(VoltType.rowTitle.font.weight(.bold)).foregroundStyle(VoltPalette.text)
                        .accessibilityAddTraits(.isHeader)
                    if c.isSimulated { muted(L.compatSimulated) }
                    item(L.compatModelId, d.pidSource == .advertised ? L.compatModelIdAdvertised : d.pidSource == .serial ? L.compatModelIdSerial : L.compatModelIdNotCaptured)
                    if r.conflict { item(L.compatCheck, L.compatModelIdMismatch) }
                    item(L.compatRegion, d.region.map(L.compatRegionFromSerial) ?? L.compatRegionUnknown)
                    item(L.compatFirmware, d.firmware.meter ?? L.compatFirmwareNotRead)
                    item(L.compatRules, CompatibilityText.layer(r.layer))
                    let said = ModelRegistry.ownerModel(d)
                    if !said.isEmpty { item(L.compatYourAnswer, said) }
                    if model.identifyOffered(c) {
                        muted(L.compatIdentifyNote)
                        Button(L.compatIdentify) { if let why = model.identifyModel() { refusal = why.words } }
                            .buttonStyle(VoltPrimaryButtonStyle()).padding(.top, 6)
                    }
                }
            }
        }
    }
    private func item(_ title: String, _ value: String) -> some View {
        Text(L.compatIdentityLine(title, value)).font(VoltType.cardCaption.font).foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
    }
    private func muted(_ text: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
    }
    private func note(_ text: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4).accessibilityIdentifier("compat-note")
    }

    // MARK: running

    private func progressCard(_ check: DiscoveryCoordinator) -> some View {
        let fraction = min(1, Double(check.resolved) / Double(DiscoveryCoordinator.ORDER.count))
        return VoltCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(CompatibilityText.progress(check)).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("compat-progress")
                // Steps in place, no animation (so reduced motion needs nothing extra).
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(VoltPalette.raised)
                        Capsule().fill(VoltPalette.accent).frame(width: g.size.width * fraction)
                    }
                }
                .frame(height: 6).accessibilityHidden(true)
            }
        }
    }

    // MARK: results

    @ViewBuilder private func results(_ c: ScooterConnection, _ check: DiscoveryCoordinator) -> some View {
        if check.interrupted { note(L.compatCheckInterrupted) }
        group("reads", L.compatGroupReads) {
            ForEach(Array(check.reads.enumerated()), id: \.offset) { i, r in
                row(CompatibilityText.readTitle(r.cmd), CompatibilityText.readValue(r), r.outcome == .READ_SUPPORTED ? VoltPalette.ok : VoltPalette.muted, divider: i > 0)
            }
            row(L.compatReports, CompatibilityText.reportsSeen(check.passive), VoltPalette.muted, divider: true)
        }
        group("fields", L.compatGroupFields) {
            let s = c.checkSession?.discoveryStatus ?? .empty
            let layer = ModelRegistry.resolve(c.checkSession?.discoveryDescriptor).layer
            if !s.accepted {
                row(L.compatReadStatus, L.compatStatusNotReceived, VoltPalette.muted, divider: false)
            } else {
                let offsets = (0...CompatibilityReport.LAST_OFFSET).filter { CompatibilityReport.valueOffset($0) || CompatibilityReport.presenceOffset($0) }
                ForEach(Array(offsets.enumerated()), id: \.offset) { i, o in
                    let value = s.u8(o)
                    row(CompatibilityText.field(o, layer), value == nil ? L.compatFieldsValueAbsent
                        : CompatibilityReport.valueOffset(o) ? String(value!) : L.compatFieldsValuePresent,
                        value == nil ? VoltPalette.muted : VoltPalette.text, divider: i > 0)
                }
                row(L.compatStatusRead, CompatibilityText.age(SessionClock.continuousMs() - s.observedMs), VoltPalette.muted, divider: true)
            }
        }
        group("controls", L.compatGroupControls) {
            let ds = c.checkSession?.discoveryDecisions ?? []
            ForEach(Array(ds.enumerated()), id: \.offset) { i, d in
                let label = d.feature == "clock_sync" ? L.compatControlClock
                    : (ScooterCommands.catalog() + ScooterCommands.oemOnly()).first { $0.key == d.feature }?.label ?? d.feature
                row(label, CompatibilityText.control(d), d.available ? VoltPalette.ok : VoltPalette.muted, divider: i > 0)
            }
        }
    }

    /// A collapsible group: its heading toggles it (Show/Hide), the rows in a group card while open.
    @ViewBuilder private func group<Rows: View>(_ id: String, _ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        let open = expanded.contains(id)
        Button { if open { expanded.remove(id) } else { expanded.insert(id) } } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(title.uppercased(with: SearchFold.locale)).font(VoltType.sectionLabel.font).tracking(VoltType.sectionTracking).foregroundStyle(VoltPalette.muted)
                Spacer(minLength: 8)
                Text(open ? L.compatGroupHide : L.compatGroupShow).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(open ? L.compatGroupExpanded(title) : L.compatGroupCollapsed(title))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("compat-group-" + id)
        if open { SettingsGroup { rows() } }
    }

    /// A result row: the title, the value on the right (wrapping under the title at the largest sizes), one spoken line.
    private func row(_ title: String, _ value: String, _ color: Color, divider: Bool) -> some View {
        VStack(spacing: 0) {
            if divider { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(value).font(VoltType.cardCaption.font).foregroundStyle(color).multilineTextAlignment(.trailing)
                        .frame(maxWidth: 170, alignment: .trailing).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                    Text(value).font(VoltType.cardCaption.font).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L.compatRowDescription(title, value))
        }
    }

    // MARK: preview

    @ViewBuilder private func previewSection(_ report: CompatibilityReport) -> some View {
        VoltSectionLabel(text: L.compatReportPreview)
        VoltCard {
            VStack(alignment: .leading, spacing: 8) {
                muted(L.compatReportPrivacy)
                // The report, and anything shared or emailed from it, stays English; a translated page says so.
                if !TextCatalog.language.hasPrefix("en") { muted(L.compatReportInEnglish) }
                Text(showJson ? report.json() : report.summary())
                    // Android's 12 sp: 12 pt at the default size, growing with the iPhone's and Volt's text size.
                    .font(.system(size: monoSize * VoltTextScale.factor(for: .caption), design: .monospaced)).foregroundStyle(VoltPalette.text).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                    .accessibilityIdentifier("compat-report-text")
            }
        }
        Button(showJson ? L.compatShowSummary : L.compatShowJson) { showJson.toggle() }
            .font(VoltType.button.font).foregroundStyle(VoltPalette.accentText)
            .frame(maxWidth: .infinity, minHeight: 48)
            .accessibilityLabel(showJson ? L.compatShowSummaryDescription : L.compatShowJsonDescription)
        Button(L.compatShare) {
            // Never the tries as they were: the report as it is now (BleController.reportOutdated).
            let now = model.connection?.currentReport(report) ?? report
            preview = now; sharing = now
        }.buttonStyle(VoltPrimaryButtonStyle())
        Button(L.compatClosePreview) { preview = nil }.buttonStyle(VoltSecondaryButtonStyle())
    }
}

/// The share sheet with the report's text (CompatibilityPanel.share: subject and text, only from the owner's tap).
struct ShareTextSheet: UIViewControllerRepresentable {
    let text: String
    let subject: String
    /// Runs when the sheet closes: true only when the owner completed a share or save.
    let done: (Bool) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        controller.setValue(subject, forKey: "subject")
        controller.completionWithItemsHandler = { _, completed, _, error in done(completed && error == nil) }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: Help support your model

/// Volt's offer after connecting to a model it has no report for, at most once per Model ID per app session, a few
/// seconds after the connection settles, never over another sheet (MainActivity.maybeInviteReport).
struct CompatRootSheet: View {
    let content: AnyView
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @Environment(\.scenePhase) private var scenePhase
    @State private var readySince: Date?
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        content
            .sheet(item: $router.compatFlow) { CompatFlowSheet(flow: $0) }
            .onReceive(tick) { now in offer(now) }
            #if DEBUG
            .sheet(isPresented: $router.renderDriveModes) { DriveModeStepView { _ in router.renderDriveModes = false } }
            #endif
    }

    private func offer(_ now: Date) {
        #if DEBUG
        if RenderSetup.current != nil { return }
        #endif
        guard model.connection?.phase == .ready else { readySince = nil; return }
        if readySince == nil { readySince = now }
        guard now.timeIntervalSince(readySince!) >= 2.5,
              CompatRootSheet.screenAllows(path: router.path, sheetsOpen: !router.sheets.isEmpty || router.compatFlow != nil,
                                           covered: RidingHost.pageCovered(), active: scenePhase == .active),
              let pid = model.reportInviteModel(nowMs: Int64(now.timeIntervalSince1970 * 1000)) else { return }
        // Marked offered only now that it shows (an offer held back by another screen is asked on a later tick).
        AppModel.reportInvited.insert(pid)
        router.compatFlow = CompatFlow(model: pid, scooter: model.connection?.scooterID, invite: true, finished: nil)
    }

    /// MainActivity.maybeInviteReport's screen rules: never during setup (Android's onboarding; every setup page is a
    /// "setup." route, and Add a scooter with its owner-key page, which Android runs as onboarding again), over another
    /// sheet, dialog or riding mode (anything presented over the page, or the keyboard), or while Volt isn't in front.
    static func screenAllows(path: [Route], sheetsOpen: Bool, covered: Bool, active: Bool) -> Bool {
        active && !sheetsOpen && !covered && !path.contains { onboardingPages.contains($0.page) || $0.page.hasPrefix("setup.") }
    }
    /// Add a scooter's pages (MoreScreen.addScooter restarts OnboardingScreen on Android).
    static let onboardingPages: Set<String> = [Route.add.page, "settings.scooters.add.key"]
}

/// The offer, then "Which scooter is this?" while the check runs, then the email, in one sheet.
struct CompatFlowSheet: View {
    let flow: CompatFlow
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    private enum Stage { case invite, picker, modes(CompatibilityReport, ScooterModels.Choice), email(ReportDraft) }
    @State private var stage: Stage?
    @State private var status = ""
    @State private var choice: ScooterModels.Choice?
    /// This flow's own check is running.
    @State private var checking = false
    @State private var ready: CompatibilityReport?
    /// The owner closed it rather than finishing: the offer is asked again in three days.
    @State private var finished = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            switch stage ?? (flow.invite ? .invite : .picker) {
            case .invite: invite
            case .picker: picker
            case .modes(let report, let choice): DriveModeStepView { modes in email(report, choice, modes) }
            case .email(let draft): ReportSheet(draft: draft)
            }
        }
        // Naming the drive modes ends only by its own Skip or Looks right, either of which goes on to the email (Android's
        // dialog sends the report without names however it is closed).
        .interactiveDismissDisabled(naming)
        .background(VoltPalette.background.ignoresSafeArea())
        .onAppear { if stage == nil { ready = flow.finished; stage = flow.invite ? .invite : .picker } }
        .onChange(of: model.connection?.checking == true) { _, running in if !running && checking { checkEnded() } }
        .onDisappear {
            // A check this sheet started stops with it; closing before the email waits three days to ask again.
            if checking { model.connection?.stopCheck() }
            if flow.invite && !finished { model.answerReportInvite(flow.model, ReportInvite.later(nowMs())) }
        }
    }

    private func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// Android's invite: the title, its words, then Check & share, Not now and Don't ask again (no round close: Not now
    /// is the answer, and a swipe down asks again in three days).
    private var invite: some View {
        VoltSheet(title: L.reportInviteTitle, roundClose: false) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L.reportInviteBody(flow.model)).font(VoltType.body.font).foregroundStyle(VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                Text(L.reportTo(ReportDraft.to)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).textSelection(.enabled)
                Text(L.reportInvitePrivacy).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
                if !status.isEmpty {
                    Text(status).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("report-invite-status")
                }
            }
        } bottom: {
            VStack(spacing: 10) {
                Button(L.reportCheckShare) { checkAndShare() }.buttonStyle(VoltPrimaryButtonStyle()).accessibilityIdentifier("report-invite-check")
                Button(L.reportNotNow) { model.answerReportInvite(flow.model, ReportInvite.later(nowMs())); finished = true; dismiss() }
                    .buttonStyle(VoltSecondaryButtonStyle())
                Button(L.reportDontAsk) { model.answerReportInvite(flow.model, "never"); finished = true; dismiss() }
                    .buttonStyle(VoltSecondaryButtonStyle())
            }
        }
    }

    private func checkAndShare() {
        if let problem = start() { status = problem; return }
        status = ""
        stage = .picker
    }
    /// Starts this flow's check on the same scooter; what stopped it, or nil once it runs.
    private func start() -> String? {
        guard let c = model.connection, c.phase == .ready, c.scooterID == flow.scooter || c.isSimulated else { return L.reportConnectFirst }
        if let problem = model.startCompatibilityCheck() { return problem }
        checking = true
        ready = nil
        return nil
    }
    private func checkEnded() {
        checking = false
        let c = model.connection
        let same = c?.scooterID == flow.scooter || c?.isSimulated == true
        ready = same && c?.check?.interrupted == false ? c?.compatibilityReport() : nil
        if ready == nil { status = L.reportCheckStopped }
    }

    private var picker: some View {
        let primary: (label: String, enabled: Bool) = checking ? (L.reportNext, false) : ready == nil ? (L.commonTryAgain, true) : (L.reportNext, choice != nil)
        let line = checking ? L.reportChecking : ready == nil ? status : choice == nil ? L.reportCheckChoose : L.reportCheckFinished
        // sheetContent's head (Android's showTallSheet): the title bold on the left and the round close.
        let title = VoltSheetHeader(title: L.reportWhich, close: { dismiss() }).padding(.bottom, 6)
        return VStack(alignment: .leading, spacing: 0) {
            // At the accessibility sizes the title and the search scroll away with the list, so it keeps the height.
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
                if !line.isEmpty {
                    HStack(spacing: 10) {
                        if checking { ProgressView().controlSize(.small) }
                        Text(line).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("model-status")
                    }
                    .padding(.horizontal, 4).padding(.top, 12)
                }
                Button(primary.label) { next() }.buttonStyle(VoltPrimaryButtonStyle()).disabled(!primary.enabled)
                    .padding(.top, 10).accessibilityIdentifier("model-next")
            }
            .padding(.horizontal, VoltMetrics.pageSide)
        }
        .padding(.bottom, 20)
    }

    private func next() {
        if checking { return }
        if let report = ready {
            guard let choice else { return }
            // The report goes only for the scooter it was made on.
            if let c = model.connection, !c.isSimulated, c.scooterID != flow.scooter { status = L.reportChanged; return }
            finished = true
            // MainActivity.finishReport: the answer is kept on the scooter the check ran on (never from the simulator),
            // then the optional drive-mode step on a connected scooter that reports a mode, then the email.
            if model.connection?.isSimulated != true, let id = flow.scooter { model.rememberModel(id, choice, cleared: false) }
            let c = model.connection
            if DriveModeWatch.offered(ready: c?.phase == .ready, driveMode: c?.session?.telemetry.number("driving_mode")) {
                stage = .modes(report, choice)
            } else {
                email(report, choice, nil)
            }
            return
        }
        if let problem = start() { status = problem }
    }

    private var naming: Bool { if case .modes = stage { return true }; return false }

    /// The email, still for the same scooter (finishReport's `same`): a scooter changed meanwhile says so and closes.
    private func email(_ report: CompatibilityReport, _ choice: ScooterModels.Choice, _ modes: DriveModeSurvey?) {
        if let c = model.connection, !c.isSimulated, c.scooterID != flow.scooter {
            model.rides.notify(L.reportChanged)
            dismiss()
            return
        }
        stage = .email(model.compatibilityDraft(report, flow: flow, choice: choice, modes: modes))
    }
}

/// "Which scooter is this?": a search box, then Volt's list of NAVEE models (ScooterModels, bundled with Volt) as one
/// card of radio rows per series, with Not sure, and a typed name when it isn't listed (ModelPicker).
struct ModelPickerList: View {
    @Binding var choice: ScooterModels.Choice?
    /// The list scrolls on its own under a fixed search box; false when the sheet scrolls everything.
    var scrolls = true
    /// ModelPicker.listedOnly: listed models and Not sure only, for an answer Volt keeps; a search that matches nothing
    /// says so instead of offering the typed name.
    var listedOnly = false
    /// The search text as it changes (the listed-only sheet's Save keeps only a row the search shows).
    var onQuery: (String) -> Void = { _ in }
    @State private var query = ""

    var body: some View {
        let typed = ScooterModels.typed(query)
        let matches = ScooterModels.search(query)
        VStack(spacing: 0) {
            TextField(L.modelSearchHint, text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                .font(VoltType.body.font)
                .padding(.horizontal, 14).frame(minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.surface))
                .accessibilityLabel(L.modelSearchDescription)
                .accessibilityIdentifier("model-search")
                .onChange(of: query) { _, now in onQuery(now) }
            if scrolls {
                ScrollView { rows(typed, matches) }.scrollDismissesKeyboard(.immediately).accessibilityIdentifier("model-list")
            } else {
                rows(typed, matches).accessibilityIdentifier("model-list")
            }
        }
    }

    private func rows(_ typed: String, _ matches: [String]) -> some View {
        LazyVStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            if typed.isEmpty {
                SettingsGroup { radio(L.modelNotSure, .unsure, "model-unsure") }.padding(.top, 12)
            } else if ScooterModels.exact(typed) == nil && !listedOnly {
                VoltSectionLabel(text: L.modelNotListed)
                SettingsGroup { radio(L.modelUseTyped(typed), .typedName(typed), "model-typed") }
            }
            if listedOnly && !typed.isEmpty && matches.isEmpty {
                Text(TextCatalog.string("ui_model_no_match", typed)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4).padding(.top, 16)
                    .accessibilityIdentifier("model-none")
            }
            ForEach(seriesGroups(matches), id: \.name) { s in
                VoltSectionLabel(text: CompatibilityText.seriesHeading(s.series))
                SettingsGroup {
                    ForEach(Array(s.models.enumerated()), id: \.offset) { i, m in
                        if i > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                        radio(m, .listed(m)!, "model-" + ScooterModels.fold(m))
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }

    private struct SeriesGroup { let name: String; let series: ScooterModels.Series; let models: [String] }
    private func seriesGroups(_ matches: [String]) -> [SeriesGroup] {
        ScooterModels.series.compactMap { s in
            let models = s.models.filter(matches.contains)
            return models.isEmpty ? nil : SeriesGroup(name: s.name, series: s, models: models)
        }
    }

    private func radio(_ label: String, _ value: ScooterModels.Choice, _ id: String) -> some View {
        let selected = choice == value
        return Button { choice = value; UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) } label: {
            HStack(spacing: 14) {
                Text(label).font(VoltType.body.font).foregroundStyle(VoltPalette.text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 22)).foregroundStyle(selected ? VoltPalette.accent : VoltPalette.muted)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal).padding(.vertical, 10)
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(id)
    }
}

extension L {
    static var compatTitle: String { TextCatalog.string("hub_page_service_compatibility") }
    static var compatStop: String { TextCatalog.string("compat_stop") }
    static var compatRunCheck: String { TextCatalog.string("compat_run_check") }
    static var compatRunAgain: String { TextCatalog.string("compat_run_again") }
    static var compatEmail: String { TextCatalog.string("compat_email") }
    static var compatPreviewReport: String { TextCatalog.string("compat_preview_report") }
    static var compatNoFinishedCheck: String { TextCatalog.string("compat_no_finished_check") }
    static var compatConnectToCheck: String { TextCatalog.string("compat_connect_to_check") }
    static var compatConnect: String { TextCatalog.string("compat_connect") }
    static var compatModelNotCaptured: String { TextCatalog.string("compat_model_not_captured") }
    static var compatSimulated: String { TextCatalog.string("compat_simulated") }
    static var compatModelId: String { TextCatalog.string("compat_model_id") }
    static var compatModelIdAdvertised: String { TextCatalog.string("compat_model_id_advertised") }
    static var compatModelIdSerial: String { TextCatalog.string("compat_model_id_serial") }
    static var compatModelIdNotCaptured: String { TextCatalog.string("compat_model_id_not_captured") }
    static var compatCheck: String { TextCatalog.string("compat_check") }
    static var compatModelIdMismatch: String { TextCatalog.string("compat_model_id_mismatch") }
    static var compatRegion: String { TextCatalog.string("compat_region") }
    static func compatRegionFromSerial(_ region: String) -> String { TextCatalog.string("compat_region_from_serial", region) }
    static var compatRegionUnknown: String { TextCatalog.string("compat_region_unknown") }
    static var compatFirmware: String { TextCatalog.string("compat_firmware") }
    static var compatFirmwareNotRead: String { TextCatalog.string("compat_firmware_not_read") }
    static var compatRules: String { TextCatalog.string("compat_rules") }
    static var compatYourAnswer: String { TextCatalog.string("compat_your_answer") }
    static var compatIdentifyNote: String { TextCatalog.string("compat_identify_note") }
    static var compatIdentify: String { TextCatalog.string("compat_identify") }
    static func compatIdentityLine(_ a: String, _ b: String) -> String { TextCatalog.string("compat_identity_line", a, b) }
    static var compatCheckInterrupted: String { TextCatalog.string("compat_check_interrupted") }
    static var compatGroupReads: String { TextCatalog.string("compat_group_reads") }
    static var compatGroupFields: String { TextCatalog.string("compat_group_fields") }
    static var compatGroupControls: String { TextCatalog.string("compat_group_controls") }
    static var compatGroupShow: String { TextCatalog.string("compat_group_show") }
    static var compatGroupHide: String { TextCatalog.string("compat_group_hide") }
    static func compatGroupExpanded(_ g: String) -> String { TextCatalog.string("compat_group_expanded", g) }
    static func compatGroupCollapsed(_ g: String) -> String { TextCatalog.string("compat_group_collapsed", g) }
    static var compatReports: String { TextCatalog.string("compat_reports") }
    static var compatReadStatus: String { TextCatalog.string("compat_read_status") }
    static var compatStatusNotReceived: String { TextCatalog.string("compat_status_not_received") }
    static var compatFieldsValueAbsent: String { TextCatalog.string("compat_fields_value_absent") }
    static var compatFieldsValuePresent: String { TextCatalog.string("compat_fields_value_present") }
    static var compatStatusRead: String { TextCatalog.string("compat_status_read") }
    static var compatControlClock: String { TextCatalog.string("compat_control_clock") }
    static func compatRowDescription(_ t: String, _ v: String) -> String { TextCatalog.string("compat_row_description", t, v) }
    static var compatReportPreview: String { TextCatalog.string("compat_report_preview") }
    static var compatReportPrivacy: String { TextCatalog.string("compat_report_privacy") }
    static var compatReportInEnglish: String { TextCatalog.string("compat_report_in_english") }
    static var compatShowJson: String { TextCatalog.string("compat_show_json") }
    static var compatShowSummary: String { TextCatalog.string("compat_show_summary") }
    static var compatShowJsonDescription: String { TextCatalog.string("compat_show_json_description") }
    static var compatShowSummaryDescription: String { TextCatalog.string("compat_show_summary_description") }
    static var compatShare: String { TextCatalog.string("compat_share") }
    static var compatClosePreview: String { TextCatalog.string("compat_close_preview") }
    static var reportInviteTitle: String { TextCatalog.string("main_report_invite_title") }
    static func reportInviteBody(_ model: String) -> String { TextCatalog.string("main_report_invite_body", model) }
    static var reportInvitePrivacy: String { TextCatalog.string("main_report_invite_privacy") }
    static var reportCheckShare: String { TextCatalog.string("main_report_check_share") }
    static var reportNotNow: String { TextCatalog.string("main_report_not_now") }
    static var reportDontAsk: String { TextCatalog.string("main_report_dont_ask") }
    static var reportConnectFirst: String { TextCatalog.string("main_report_connect_first") }
    static var reportCheckStopped: String { TextCatalog.string("main_report_check_stopped") }
    static var reportWhich: String { TextCatalog.string("main_report_which") }
    static var reportNext: String { TextCatalog.string("main_report_next") }
    static var reportChecking: String { TextCatalog.string("main_report_checking") }
    static var reportCheckChoose: String { TextCatalog.string("main_report_check_choose") }
    static var reportCheckFinished: String { TextCatalog.string("main_report_check_finished") }
    static var reportChanged: String { TextCatalog.string("main_report_changed") }
    static var commonTryAgain: String { TextCatalog.string("common_try_again") }
    static var modelSearchHint: String { TextCatalog.string("ui_model_search_hint") }
    static var modelSearchDescription: String { TextCatalog.string("ui_model_search_description") }
    static var modelNotSure: String { TextCatalog.string("ui_model_not_sure") }
    static var modelNotListed: String { TextCatalog.string("ui_model_not_listed") }
    static func modelUseTyped(_ name: String) -> String { TextCatalog.string("ui_model_use_typed", name) }
}
