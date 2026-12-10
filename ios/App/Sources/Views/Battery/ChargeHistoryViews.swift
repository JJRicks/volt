// Charge history on the iPhone: Battery & charging's HISTORY card (ChargeHistoryCard: the recent charges as bars and the
// last charge's line, opening Charge history & recordings), that page (MoreScreen.charging: what Volt has learned, the
// saved curves, Record this charge or Stop with Record charges automatically, Charge recordings, Export, Clear), the
// question before a recording (MoreScreen.recordChargeQuestion), the charge list (ChargeHistoryDialog's list) and a
// charge's details (its Panel: the chart from ChargeChartData, the series to show, the readings at the cursor with each
// estimate's provenance from ChargeTraceDetail). Every number and word comes from VoltKit's ports and the catalog; the
// views only lay them out.

import SwiftUI
import UIKit
import VoltKit

/// Android's ui.blue (Ui.java:88): the HISTORY bars.
let historyBlue = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(chargeRGB: 0x8FC2FF) : UIColor(chargeRGB: 0x2F6DB5) })

extension UIColor {
    convenience init(chargeRGB rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

// MARK: words shared by the card, the list and the details (ChargeHistoryDialog's statics)

enum ChargeHistoryText {
    /// "42% → 90%" (Fmt.decimal(Locale.getDefault(), …): the phone's digits in English).
    static func span(_ first: Double, _ last: Double) -> String {
        TextCatalog.string("stats_charge_battery_span", Fmt.decimal(.phone, first, 0), Fmt.decimal(.phone, last, 0))
    }
    /// "2 h 10 min" or "45 min" (Math.round of the minutes).
    static func duration(_ ms: Int64) -> String {
        let minutes = Int64((Double(ms) / 60000).rounded(.toNearestOrAwayFromZero))
        if minutes >= 60 { return TextCatalog.string("stats_charge_duration_hours", minutes / 60, minutes % 60) }
        return TextCatalog.string("stats_charge_duration_minutes", minutes)
    }
    static var failed: String { L.chargeHistoryFailed }
    static var noSamples: String { TextCatalog.string("stats_charge_no_battery_samples") }
    static var empty: String { L.chargeHistoryEmpty }

    /// ChargeHistoryDialog.historyCardLine.
    static func cardLine(_ kind: ChargeHistoryBars.Line, _ last: ChargeHistoryBars.Charge?) -> String {
        switch kind {
        case .failed: return failed
        case .noSamples: return noSamples
        case .last: return last.map { span($0.from, $0.to) + " · " + duration($0.ms) } ?? empty
        default: return empty
        }
    }
    static func charger(_ c: ChargeSessionStore.Charger) -> String {
        c == .highSpeed ? TextCatalog.string("stats_charge_high_speed_charger") : TextCatalog.string("stats_charge_stock_charger")
    }
    static func batterySpan(_ s: ChargeSessionStore.HistorySession) -> String {
        s.firstPercent.isNaN ? noSamples : span(s.firstPercent, s.lastPercent)
    }
    /// The charger and span, "· charger guessed" for a guess.
    static func details(_ s: ChargeSessionStore.HistorySession) -> String {
        let line = charger(s.charger) + " · " + batterySpan(s)
        return s.labelSource == .guess ? L.chargeChargerGuessed(line) : line
    }
    /// Finish observed or not, and the pauses.
    static func state(_ s: ChargeSessionStore.HistorySession) -> String {
        var text = s.observedCompleteMono == nil ? TextCatalog.string("stats_charge_finish_not_observed") : TextCatalog.string("stats_charge_full_observed")
        if s.pauses > 0 { text += TextCatalog.string("stats_charge_paused_schedule", duration(s.pausedMs)) }
        if s.chargerPauses > 0 { text += TextCatalog.plural("stats_charge_charger_stopped", s.chargerPauses, s.chargerPauses, duration(s.chargerPausedMs)) }
        return text
    }
    static func dateTime(_ wall: Int64) -> String {
        DisplayTime.dateTime(wallMs: wall, use24Hour: AppSettingsState.use24Hour, locale: AppSettingsState.displayLocale)
    }
}

// MARK: renders (DEBUG: a page opens by itself when the render asks)

enum ChargeRenderFlags {
    static var page: Bool {
        #if DEBUG
        return ChargeRenders.opensPage
        #else
        return false
        #endif
    }
    static var list: Bool {
        #if DEBUG
        return ChargeRenders.opensList
        #else
        return false
        #endif
    }
    static var detail: Int? {
        #if DEBUG
        return ChargeRenders.detailIndex
        #else
        return nil
        #endif
    }
    static var recordSheet: Bool {
        #if DEBUG
        return ChargeRenders.opensRecordSheet
        #else
        return false
        #endif
    }
}

extension View {
    @ViewBuilder func renderOpens<Destination: View>(_ when: Bool, @ViewBuilder _ destination: @escaping () -> Destination) -> some View {
        #if DEBUG
        self.modifier(RenderPush(when: when, destination: destination))
        #else
        self
        #endif
    }
}

// MARK: Battery & charging's HISTORY card

/// The card's charges, loaded off the main thread when the page shows, and again when the scooter changes or a
/// recording is saved or cleared (historyRevision).
struct ChargeHistoryCardView: View {
    /// Where the card leads: Charge history, a page of the stack (so SubPageAway's minute counts it).
    static let opens = Route.batteryHistory
    @ObservedObject var charges: ChargeRecordingController
    let profile: String?
    @State private var loaded: [ChargeHistoryBars.Charge?] = []
    @State private var failed = false
    @State private var key = ""

    var body: some View {
        let line = ChargeHistoryText.cardLine(ChargeHistoryBars.line(failed: failed, loaded), ChargeHistoryBars.last(loaded))
        NavigationLink(value: ChargeHistoryCardView.opens) {
            VStack(alignment: .leading, spacing: 10) {
                ChargeHistoryBarsView(charges: loaded)
                    .frame(height: CGFloat(ChargeHistoryBars.TRACK_DP))
                    .accessibilityHidden(true)
                Text(line)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: 16, leading: 16, bottom: 14, trailing: 16))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltTile())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.labelValue(L.chargeHistoryPageTitle, line))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("battery-history-card")
        .renderOpens(ChargeRenderFlags.page) { ChargeHistoryPage() }
        .onAppear(perform: load)
        .onChange(of: charges.historyRevision) { _, _ in load() }
        .onChange(of: profile) { _, _ in load() }
    }

    private func load() {
        guard let profile else { loaded = []; failed = false; return }
        let next = profile + "|\(charges.historyRevision)"
        if next == key { return }
        key = next
        charges.loadHistory(profile: profile, full: 0) { sessions in
            guard key == next else { return }
            failed = sessions == nil
            loaded = (sessions ?? []).map { ChargeHistoryBars.of($0) }
            if sessions == nil { key = "" }
        }
    }
}

/// ChargeHistoryCard.Bars: a raised track each, filled from the bottom in the plan's blue by the points gained.
struct ChargeHistoryBarsView: View {
    let charges: [ChargeHistoryBars.Charge?]
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Canvas { context, size in
            let width = Float(size.width)
            let slots = ChargeHistoryBars.slots(width, charges.count)
            let bar = CGFloat(ChargeHistoryBars.barWidth(width, slots)), gap = CGFloat(ChargeHistoryBars.GAP_DP)
            let fills = ChargeHistoryBars.fills(charges, slots)
            for i in 0..<slots {
                let at = direction == .rightToLeft ? slots - 1 - i : i
                let left = CGFloat(at) * (bar + gap)
                let track = CGRect(x: left, y: 0, width: bar, height: size.height)
                context.fill(Path(roundedRect: track, cornerRadius: 5), with: .color(VoltPalette.raised))
                if fills[i] < 0 { continue }
                let top = size.height * CGFloat(1 - fills[i])
                context.fill(Path(roundedRect: CGRect(x: left, y: top, width: bar, height: size.height - top), cornerRadius: 5), with: .color(historyBlue))
            }
        }
    }
}

// MARK: Charge history & recordings (MoreScreen.charging)

struct ChargeHistoryPage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    /// Opened by the charge invite's Record this charge (ChargeInvite.RECORD_ANCHOR): the page brings its Record this
    /// charge row on screen and asks its question when a recording can start now, else flashes the row and says why.
    var recordOnOpen = false
    static let recordAnchor = "charge-invite-record-this"

    var body: some View {
        // The reader wraps the page's scroll view, so the invite's Record this charge can bring its row on screen.
        ScrollViewReader { scroll in
            VoltPage(title: L.chargeHistoryPageTitle) {
                // Asked once per opening, held by the router: a rebuilt page stack (Text size, Language) never asks again.
                ChargeHistoryContent(charges: model.charges, model: model, scroll: scroll,
                                     takeRecordAsk: { [router, recordOnOpen] in recordOnOpen && router.once(.batteryHistoryRecord) },
                                     asking: $router.chargeRecordAsking)
            }
        }
        .navigationTitle("")
    }

    /// MoreScreen.openHeld for the invite's anchor: the refusal said now (never an older outcome the status line may
    /// still hold), and the row's own step (the charger question) only when a recording can start; none while one records.
    static func recordOnOpen(recording: Bool, unavailable: String?, scooterChosen: Bool) -> (message: String?, ask: Bool) {
        if recording { return (nil, false) }
        if let unavailable { return (unavailable, false) }
        if !scooterChosen { return (L.chooseScooterFirst, false) }
        return (nil, true)
    }
}

private struct ChargeHistoryContent: View {
    @ObservedObject var charges: ChargeRecordingController
    let model: AppModel
    var scroll: ScrollViewProxy?
    /// Whether the invite's Record this charge is still to run for this opening (it then counts as run).
    var takeRecordAsk: () -> Bool = { false }
    /// Record this charge's question, open over the whole app (the router's), so a rebuilt page keeps it open.
    @Binding var asking: Bool
    @State private var flashing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clearing = false
    @State private var message: String?
    /// The invite's Record this charge couldn't start: why, under the row it brought on screen (#780 r2), until the
    /// reason changes or the row is tapped.
    @State private var recordReason: String?
    @State private var shared: SharedFile?

    struct SharedFile: Identifiable { let url: URL; var id: String { url.path } }

    var body: some View {
        let profile = model.activeScooter?.id.uuidString
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            VoltSectionLabel(text: L.learnedLabel)
            LearnedBatterySection(summaries: charges.learnedSummaries(profile))
            VoltSectionLabel(text: L.chargeRecordingLabel)
            // The charger estimates use, and its one home (Charger for estimates), as MoreScreen's charger link row.
            if let connection = model.connection, ChargerRow.offered(connection) {
                chargeGroupCard { ChargerRow(connection: connection) }
            }
            LearningStatusCard(charges: charges, model: model)
            captureGroup
            Text(statusLine)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("charge-capture-status")
            dataGroup(profile)
            // Recordings tune the charging time estimates for this model (owner, #383): say so, and send them in one tap.
            ChargeSendCard(charges: charges, model: model) { message = $0 }
            if let message { MessageCard(text: message) }
        }
        .onAppear { if takeRecordAsk() { DispatchQueue.main.async { openRecord() } } }
        .renderOpens(ChargeRenderFlags.list) { ChargeRecordingsView(charges: charges, profile: model.activeScooter?.id.uuidString ?? "") }
        .onAppear { if ChargeRenderFlags.recordSheet { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { asking = true } } }
        .sheet(item: $shared, onDismiss: { ChargeRecordingController.removeExport(shared?.url) }) { file in
            ChargeShareSheet(items: [file.url]) { ChargeRecordingController.removeExport(file.url) }
        }
        #if DEBUG
        .renderAsk("charging-page-clear", after: 2) { clearing = true }
        #endif
        .alert(L.clearChargesTitle, isPresented: $clearing) {
            Button(L.cancel, role: .cancel) {}
            Button(L.clearRecordings, role: .destructive) { charges.clear(profile: profile) }
        } message: { Text(L.clearChargesBody) }
        .onChange(of: charges.unavailable()) { _, _ in recordReason = nil }
        .onChange(of: message) { _, shown in
            guard let shown else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if message == shown { message = nil } }
        }
    }

    /// MoreScreen.refreshCharging's status line: the recording's, else why one can't start, else the last outcome.
    private var statusLine: String {
        let unavailable = charges.unavailable()
        if charges.recording || unavailable == nil { return charges.statusLine() }
        return charges.outcomeOverReason(unavailable) ? charges.statusLine() : unavailable!
    }

    /// The invite's Record this charge: the row on screen, then its question or a flash with the reason.
    private func openRecord() {
        if reduceMotion { scroll?.scrollTo(ChargeHistoryPage.recordAnchor, anchor: .center) }
        else { withAnimation(.easeInOut(duration: 0.28)) { scroll?.scrollTo(ChargeHistoryPage.recordAnchor, anchor: .center) } }
        let next = ChargeHistoryPage.recordOnOpen(recording: charges.recording, unavailable: charges.unavailable(),
                                                  scooterChosen: model.activeScooter != nil)
        if let shown = next.message {
            recordReason = shown
            UIAccessibility.post(notification: .announcement, argument: shown)
        }
        if next.ask { asking = true; return }
        // HubSearchScreen.flash: the accent glow up and back down over 0.9 s; none with Reduce Motion.
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.45)) { flashing = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { withAnimation(.easeInOut(duration: 0.45)) { flashing = false } }
    }

    private var captureGroup: some View {
        let capturing = charges.recording
        let unavailable = charges.unavailable()
        return chargeGroupCard {
            ScheduleRow(symbol: "battery.100percent.bolt", title: capturing ? L.stopChargeRecording : L.recordThisCharge, value: "",
                        blocked: capturing || unavailable == nil ? nil : unavailable, busy: false) {
                recordReason = nil
                if charges.recording { charges.stop(); return }
                if let why = charges.unavailable() { message = why; return }
                if model.activeScooter == nil { message = L.chooseScooterFirst; return }
                asking = true
            }
            .accessibilityIdentifier("charge-capture-action")
            if let recordReason {
                Text(recordReason)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 10)
                    .accessibilityIdentifier("charge-capture-reason")
            }
            Rectangle().fill(VoltPalette.outline).frame(height: 1)
            AutoRecordRow(charges: charges)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(VoltPalette.accent.opacity(70.0 / 255))
                .opacity(flashing ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .id(ChargeHistoryPage.recordAnchor)
    }

    private func dataGroup(_ profile: String?) -> some View {
        let capturing = charges.recording
        return chargeGroupCard {
            NavigationLink(value: Route.chargeRecordings(profile ?? "")) {
                ChargeSubtitledRow(symbol: "chart.xyaxis.line", title: L.chargeRecordings, sub: L.chargeRecordingsSub, muted: profile == nil)
            }
            .buttonStyle(.voltRow)
            .disabled(profile == nil)
            .accessibilityIdentifier("charge-history-action")
            Rectangle().fill(VoltPalette.outline).frame(height: 1)
            Button {
                if !charges.export(profile: profile, completion: { file in if let file { shared = SharedFile(url: file) } else { message = charges.statusText } }) {
                    message = profile == nil ? L.chooseScooterFirst : L.exportBusy
                }
            } label: {
                ChargeSubtitledRow(symbol: "square.and.arrow.down", title: L.exportCharges, sub: L.exportChargesSub, muted: capturing || charges.exporting)
            }
            .buttonStyle(.voltRow)
            .accessibilityIdentifier("charge-export-action")
            Rectangle().fill(VoltPalette.outline).frame(height: 1)
            Button {
                guard !charges.recording else { return }
                clearing = true
            } label: {
                ChargeSubtitledRow(symbol: "trash", title: L.clearCharges, sub: nil, muted: capturing || charges.exporting)
            }
            .buttonStyle(.voltRow)
            .disabled(capturing || charges.exporting)
            .accessibilityIdentifier("charge-clear-action")
        }
    }
}

/// Record charges automatically (charge_auto_record), off by default, with its sub-line; also in the charge invite's
/// sheet (ChargeInviteSheet.autoToggle: the same switch and preference).
struct AutoRecordRow: View {
    @ObservedObject var charges: ChargeRecordingController
    var identifier = ChargeAutoRecordPolicy.KEY
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let on = Binding(get: { charges.autoEnabled }, set: { charges.autoEnabled = $0 })
        Group {
            if typeSize.isAccessibilitySize {
                // The largest text: the words get the row's whole width (never a word broken mid-way), the switch under
                // them, as SettingsToggleRow.
                VStack(alignment: .leading, spacing: 8) {
                    words
                    Toggle(L.autoRecord, isOn: on).labelsHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            } else {
                Toggle(isOn: on) {
                    HStack(spacing: VoltMetrics.rowIconGap) {
                        VoltIconSquare(symbol: "record.circle")
                        words
                    }
                }
            }
        }
        .tint(VoltPalette.accent)
        .padding(.vertical, VoltMetrics.rowPaddingVertical)
        .accessibilityIdentifier(identifier)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            WholeWordText(text: L.autoRecord).font(VoltType.rowTitle.font).foregroundStyle(VoltPalette.text)
            WholeWordText(text: L.autoRecordSub).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
        }
    }
}

/// A row with an icon, a title, its sub-line right under it and a chevron (Ui.settingRow with its sub).
struct ChargeSubtitledRow: View {
    let symbol: String
    let title: String
    let sub: String?
    let muted: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        HStack(spacing: VoltMetrics.rowIconGap) {
            if !typeSize.isAccessibilitySize { VoltIconSquare(symbol: symbol) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(VoltType.rowTitle.font).foregroundStyle(muted ? VoltPalette.muted : VoltPalette.text)
                if let sub { Text(sub).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, VoltMetrics.rowPaddingVertical)
        .frame(minHeight: VoltMetrics.rowMinHeight)
        .opacity(muted ? 0.5 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Saved charge curves (MoreScreen.refreshChargeCurve): the count the estimates use, beside the title, and its scope
/// line; "—" while the charger is undecided, "…" while the saved charges are read.
private struct LearningStatusCard: View {
    @ObservedObject var charges: ChargeRecordingController
    let model: AppModel
    var body: some View {
        let profile = model.activeScooter?.id.uuidString ?? ""
        let c = model.connection
        // effectiveChargeCharger: a running recording's label first, then the setting, then detection.
        let effective: ChargeSessionStore.Charger? = c?.chargeEstimator?.charger(c?.nowMs ?? 0) ?? c?.chosenCharger
        let qualified = charges.loading ? -1 : effective.flatMap { charges.snapshot?.curve(profile, $0)?.qualifiedSessions } ?? 0
        let scope = qualified < 0 ? "" : effective == nil ? TextCatalog.string("more_dev_not_applied")
            : effective == .stock ? TextCatalog.string("more_dev_stock_charges") : TextCatalog.string("more_dev_fast_charges")
        let value = qualified < 0 ? "…" : effective == nil ? "—" : String(qualified)
        let spoken = qualified < 0 ? TextCatalog.string("more_dev_curves_loading") : effective == nil ? TextCatalog.string("more_dev_curves_not_applied")
            : effective == .stock ? TextCatalog.plural("more_dev_curves_stock_count", qualified, qualified)
            : TextCatalog.plural("more_dev_curves_fast_count", qualified, qualified)
        VoltCard {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L.chargeCurvesTitle).font(VoltType.rowTitle.font).foregroundStyle(VoltPalette.text)
                        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    Text(value).font(VoltType.rowTitle.font.weight(.bold)).foregroundStyle(qualified > 0 ? VoltPalette.accent : VoltPalette.muted)
                }
                if !scope.isEmpty {
                    Text(scope).font(VoltType.cardCaption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint(TextCatalog.string("more_dev_curves_tooltip"))
        .accessibilityIdentifier("charge-learning-status")
    }
}

/// Ui.groupCard: 12 dp sides, 2 dp above and below, a full-width rule between rows.
@ViewBuilder func chargeGroupCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VoltCard(padding: 0) {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
    }
}

/// UIActivityViewController for the export; `done` runs when it closes, whatever the rider chose.
struct ChargeShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let done: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in done() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: the question before a recording (MoreScreen.recordChargeQuestion)

struct RecordChargeSheet: View {
    let model: AppModel
    @ObservedObject var charges: ChargeRecordingController
    /// Where a refused or failed start is said when the page's status line isn't on screen (Home's question).
    var refused: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    /// Only an explicit preference is pre-selected: an Automatic guess never becomes a label in one tap.
    @State private var selected: ChargeSessionStore.Charger?
    @State private var profileAtOpen: String?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Android's question: the title, its words, the charger choice and the two buttons (Cancel among them: no round
        // close). The buttons stack at accessibility sizes, so neither label is ever cut.
        VoltSheet(title: title, roundClose: false) {
            Text(L.recordBody).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
            chargerChoice
        } bottom: {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 12) { startButton; cancelButton }
            } else {
                HStack(spacing: 12) { cancelButton; startButton }
            }
        }
        .onAppear {
            selected = model.connection?.chosenCharger
            profileAtOpen = model.activeScooter?.id.uuidString
        }
    }

    /// Stock or High-speed: the segmented control, or from the accessibility sizes on (where its text stays small) a row
    /// per charger whose words grow, as Android's chips do.
    @ViewBuilder private var chargerChoice: some View {
        if typeSize.isAccessibilitySize {
            VoltCard(padding: 0) {
                VStack(spacing: 0) {
                    chargerRow(.stock, L.stockCharger)
                    Rectangle().fill(VoltPalette.outline).frame(height: 1)
                    chargerRow(.highSpeed, L.highSpeedCharger)
                }
            }
            .accessibilityIdentifier("charge-confirmation-selector")
        } else {
            Picker(L.attachedCharger, selection: $selected.ticking()) {
                Text(L.stockCharger).tag(Optional(ChargeSessionStore.Charger.stock))
                Text(L.highSpeedCharger).tag(Optional(ChargeSessionStore.Charger.highSpeed))
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("charge-confirmation-selector")
        }
    }

    private func chargerRow(_ charger: ChargeSessionStore.Charger, _ words: String) -> some View {
        ChargerChoiceRow(words: words, selected: selected == charger) {
            if selected != charger { VoltHaptics.tick() }
            selected = charger
        }
    }

    /// Ui.secondaryButton: the page's raised colour, ink text.
    private var cancelButton: some View {
        Button { dismiss() } label: {
            Text(L.cancel).font(VoltType.button.font).foregroundStyle(VoltPalette.text)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 14).fill(VoltPalette.raised))
        }
        .buttonStyle(.voltTile(radius: 14))
    }

    private var startButton: some View {
        Button { start() } label: {
            Text(L.startRecording).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
        }
        .buttonStyle(VoltPrimaryButtonStyle())
        .disabled(selected == nil)
        .opacity(selected == nil ? 0.5 : 1)
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        guard let selected else { return L.whichCharger }
        return selected == .stock ? L.recordStock : L.recordFast
    }

    private func start() {
        guard let selected else { return }
        dismiss()
        // An open question never starts another scooter's recording; it says so (MoreScreen's moreDevScooterChanged toast).
        if Self.scooterChanged(opened: profileAtOpen, active: model.activeScooter?.id.uuidString) { refused?(L.scooterChangedReopen); return }
        // A recording already running refuses with the status line's words, as Android's question does (#853 r1).
        if !charges.start(charger: selected) { refused?(charges.statusText) }
    }

    /// MoreScreen's check at Start: no scooter, or another one than when the question opened.
    static func scooterChanged(opened: String?, active: String?) -> Bool { opened == nil || opened != active }
}

// MARK: the charge list (ChargeHistoryDialog's list)

struct ChargeRecordingsView: View {
    @ObservedObject var charges: ChargeRecordingController
    let profile: String
    /// ChargeHistoryDialog.FULL: the newest few with their points; older ones are summaries read when opened.
    static let full = 10
    /// Rows join the list a page at a time (ChargeHistoryDialog.PAGE).
    static let page = 30
    enum State { case loading, failed, loaded([ChargeSessionStore.HistorySession]) }
    @SwiftUI.State private var state: State = .loading
    @SwiftUI.State private var shown = ChargeRecordingsView.page
    @SwiftUI.State private var generation = 0

    var body: some View {
        VoltPage(title: L.chargeHistoryTitle) {
            VStack(alignment: .leading, spacing: 10) {
                switch state {
                case .loading:
                    Text(L.chargeHistoryLoading).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                case .failed:
                    Text(L.chargeHistoryFailed).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    Button(L.chargeHistoryRetry, action: load).buttonStyle(.bordered)
                case .loaded(let list):
                    if list.isEmpty { Text(L.chargeHistoryEmpty).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
                    LazyVStack(spacing: 10) {
                        ForEach(Array(list.prefix(shown).enumerated()), id: \.element.id) { index, session in
                            NavigationLink(value: Route.chargeRecording(session)) {
                                ChargeRow(session: session)
                            }
                            .buttonStyle(.voltRow)
                            .onAppear { if index >= shown - 5 && shown < list.count { shown = min(list.count, shown + Self.page) } }
                        }
                    }
                    .accessibilityIdentifier("charge-history-list")
                    if charges.recording {
                        Text(L.chargeHistoryCurrent).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).padding(.top, 8)
                    }
                }
            }
        }
        .navigationTitle("")
        .renderOpens(ChargeRenderFlags.detail != nil && rendered != nil) {
            if let session = rendered { ChargeRecordingDetail(charges: charges, profile: profile, session: session) }
        }
        .onAppear(perform: load)
        .onChange(of: charges.historyRevision) { _, _ in load() }
    }

    /// Renders: the charge whose details open by themselves.
    private var rendered: ChargeSessionStore.HistorySession? {
        guard let index = ChargeRenderFlags.detail, case .loaded(let list) = state, index < list.count else { return nil }
        return list[index]
    }

    private func load() {
        generation += 1
        let mine = generation
        state = .loading
        charges.loadHistory(profile: profile, full: Self.full) { list in
            guard mine == generation else { return }
            state = list.map { .loaded($0) } ?? .failed
        }
    }
}


private struct ChargeRow: View {
    let session: ChargeSessionStore.HistorySession
    var body: some View {
        let when = ChargeHistoryText.dateTime(session.startedWall)
        let details = ChargeHistoryText.details(session), state = ChargeHistoryText.state(session)
        VStack(alignment: .leading, spacing: 4) {
            Text(when).font(VoltType.rowTitle.font.weight(.bold)).foregroundStyle(VoltPalette.text)
            Text(details).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).padding(.top, 1)
            Text(state).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.chargeRowDescription(when, details, state))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("charge-history-session:" + session.id)
    }
}

// MARK: a charge's details (ChargeHistoryDialog.showDetail and its Panel)

struct ChargeRecordingDetail: View {
    @ObservedObject var charges: ChargeRecordingController
    let profile: String
    let session: ChargeSessionStore.HistorySession
    @State private var full: ChargeSessionStore.HistorySession?
    @State private var failed = false

    var body: some View {
        VoltPage(title: L.chargeRecordingTitle) {
            VStack(alignment: .leading, spacing: 6) {
                Text(ChargeHistoryText.dateTime(session.startedWall)).font(VoltType.pageTitle.font).foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ChargeHistoryText.details(session)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .padding(.bottom, 6)
                if let full { ChargePanel(session: full) }
                else if failed { Text(L.chargeHistoryFailed).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
                else { Text(L.chargeHistoryLoading).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
            }
            .accessibilityIdentifier("charge-history-detail")
        }
        .navigationTitle("")
        .onAppear {
            // An older recording is a summary in the list: its samples are read when it is opened.
            if !session.light { full = session; return }
            charges.loadRecording(profile: profile, id: session.id) { one in
                if let one { full = one } else { failed = true }
            }
        }
    }
}

/// The Panel: Charge readings with Expand, the series to show (kept under charge_chart_series), the chart, the readings
/// at the cursor with each estimate's provenance, and the zoom row (−, Fit, +), as ChargeHistoryDialog.Panel. Expand
/// opens the same panel full screen at this one's span and cursor, and hands them back when it closes.
struct ChargePanel: View {
    let session: ChargeSessionStore.HistorySession
    /// The full-screen panel (Panel's `full`): no heading of its own (the cover has it), the chart fills the height.
    var full = false
    @AppStorage("charge_chart_series") private var chosenRaw = ChargeChartData.defaults().joined(separator: ",")
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    @State private var cursor: Int64?
    /// The visible span (ms from the start): RideChartView's limits (never under a second, never past the charge).
    @State private var viewport: RideChartViewport?
    @State private var expanded = false
    /// The full panel's span and cursor, handed back on close (the expanded dialog's dismiss).
    var handBack: ((RideChartViewport?, Int64?) -> Void)? = nil
    var opening: (RideChartViewport?, Int64?)? = nil
    /// The full panel's height (Panel.onMeasure's): its controls and readings take shares of it.
    var fullHeight: CGFloat = 0
    /// The tallest cell the readings can show for the chosen lines (Panel.tallestCell), measured once per lines and width.
    @State private var tallestCell: CGFloat = 0

    var body: some View {
        let data = ChargeChartData.build(session, fahrenheit: temperature == "f")
        let history = ChargeEstimateHistory.build(session, toLimit: false)
        let chosen = Set(chosenRaw.split(separator: ",").map(String.init))
        let shown = data.filter { chosen.contains($0.key) && $0.chart.available }
        let duration = Double(max(1, data.compactMap { $0.chart.values.last?.time }.max() ?? 1))
        let span = viewport ?? RideChartViewport(duration: duration)
        VStack(alignment: .leading, spacing: 10) {
            if !full {
                HStack(spacing: 8) {
                    // Panel's heading: 18 sp bold, the Expand icon button beside it.
                    Text(L.chargeReadings).font(VoltTypeSpec(.bold, 18, .title3).font).foregroundStyle(VoltPalette.text)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { expanded = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right").voltSymbol(18).foregroundStyle(VoltPalette.text)
                            .frame(width: 48, height: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.voltRow)
                    .accessibilityLabel(TextCatalog.string("stats_charge_expand"))
                    .accessibilityIdentifier("charge-history-expand")
                }
            }
            // Full screen (Panel's full): the series and the note scroll in 112 dp, the chart takes the height left, the
            // readings 104 dp.
            Group {
                if full {
                    ScrollView { controls(data, chosen) }.frame(height: ChargePanel.controlsHeight(fullHeight))
                } else {
                    controls(data, chosen)
                }
            }
            ChargeChart(series: shown, cursor: $cursor, from: span.from, to: span.to,
                        pan: { fraction in viewport = ChargePanel.panned(viewport, duration: duration, fraction: fraction) },
                        pinch: { amount, focus in viewport = ChargePanel.zoomed(viewport, duration: duration, amount: amount, focus: focus) },
                        fit: fit)
                .frame(height: full ? nil : 280)
                .frame(maxHeight: full ? .infinity : nil)
                .accessibilityLabel(L.chargeChart)
                .accessibilityValue(spokenSummary)
                .accessibilityAction(named: TextCatalog.string("stats_charge_zoom_in")) { zoom(2, span) }
                .accessibilityAction(named: TextCatalog.string("stats_charge_zoom_out")) { zoom(0.5, span) }
                // RideChartView's actions: Fit, and the previous or next recorded sample while there is one.
                .accessibilityAction(named: TextCatalog.string("stats_charge_fit_whole")) { fit() }
                .accessibilityActions {
                    let charts = shown.map(\.chart)
                    let at = inspected(shown)
                    if ChargePanel.stepped(span, at: at, forward: false, charts) != nil {
                        Button(L.chartPreviousSample) { step(false, span, charts, at) }
                    }
                    if ChargePanel.stepped(span, at: at, forward: true, charts) != nil {
                        Button(L.chartNextSample) { step(true, span, charts, at) }
                    }
                }
            // Full screen: at least Panel's 104 dp, growing with the text so it never runs under the zoom row.
            // Full screen (Panel.onMeasure): the readings scroll in what the tallest cell the chosen lines can show needs,
            // at least 120 dp and at most a quarter, so the plot keeps its height as the cursor moves.
            if full {
                ScrollView {
                    ReadingsAtCursor(series: shown, history: history, time: ChargePanel.cursorTime(cursor, shown.map(\.chart)) ?? 0,
                                     tallest: { tallestCell = $0 })
                }
                .frame(height: ChargePanel.readingsHeight(tallest: tallestCell, fullHeight: fullHeight))
            } else {
                ReadingsAtCursor(series: shown, history: history, time: ChargePanel.cursorTime(cursor, shown.map(\.chart)) ?? 0)
            }
            // The zoom row: 48 dp buttons sharing the width, 3 dp either side of each (Panel: −, Fit, +).
            HStack(spacing: 6) {
                Button("−") { zoom(0.5, span) }.buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityLabel(TextCatalog.string("stats_charge_zoom_out")).accessibilityIdentifier("charge-history-zoom-out")
                Button(TextCatalog.string("stats_charge_fit")) { var v = span; v.reset(); viewport = v }.buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityLabel(TextCatalog.string("stats_charge_fit_whole")).accessibilityIdentifier("charge-history-fit")
                Button("+") { zoom(2, span) }.buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityLabel(TextCatalog.string("stats_charge_zoom_in")).accessibilityIdentifier("charge-history-zoom-in")
            }
            .padding(.top, 6)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: full ? 0 : 20, style: .continuous).fill(VoltPalette.surface))
        .onAppear {
            if let opening { viewport = opening.0; cursor = opening.1 }
            #if DEBUG
            if !full && ChargeRenders.opensExpanded { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { expanded = true } }
            #endif
        }
        .onDisappear { handBack?(viewport, cursor) }
        .fullScreenCover(isPresented: $expanded) {
            ExpandedChargePanel(session: session, opening: (viewport, cursor)) { v, c in viewport = v; cursor = c }
        }
    }

    @ViewBuilder private func controls(_ data: [ChargeChartData.Series], _ chosen: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SeriesChips(data: data, chosen: chosen) { key, on in
                var next = chosen
                if on { next.insert(key) } else { next.remove(key) }
                chosenRaw = data.map(\.key).filter(next.contains).joined(separator: ",")
            }
            Text(comparisonNote).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// RideChartView.reset: the whole charge.
    private func fit() {
        guard var v = viewport else { return } // no zoom yet: already the whole charge
        v.reset()
        viewport = v
    }

    /// The time the readings show: the cursor, else the last sample.
    private func inspected(_ shown: [ChargeChartData.Series]) -> Int64? { ChargePanel.cursorTime(cursor, shown.map(\.chart)) }

    /// Where the cursor is: the rider's, else (RideChartView.set) the latest time every shown line has a reading, so the
    /// chart draws its cursor and the readings read there before the first touch (C02); nil with no reading at all.
    static func cursorTime(_ cursor: Int64?, _ charts: [RideChartData.Series]) -> Int64? {
        if let cursor { return cursor }
        let last = RideChartData.lastSampleTime(charts)
        return last.isFinite ? ChargeChartMs.whole(last) : nil
    }

    /// RideChartView.stepSample: the cursor to the previous or next recorded sample; one outside the span re-centres it.
    private func step(_ forward: Bool, _ span: RideChartViewport, _ charts: [RideChartData.Series], _ at: Int64?) {
        guard let next = ChargePanel.stepped(span, at: at, forward: forward, charts) else { return }
        viewport = next
        cursor = Int64(next.inspectedTime)
        // As Android's description and TYPE_VIEW_SELECTED: the sample's time and the chosen lines' values.
        let chosenNow = Set(chosenRaw.split(separator: ",").map(String.init))
        let shown = ChargeChartData.build(session, fahrenheit: temperature == "f").filter { chosenNow.contains($0.key) && $0.chart.available }
        UIAccessibility.post(notification: .announcement, argument: ReadingsAtCursor.spoken(shown, time: Int64(next.inspectedTime)))
    }

    /// The span after a step from `at` (nil: none to step to), its inspectedTime the sample's.
    static func stepped(_ span: RideChartViewport, at: Int64?, forward: Bool, _ charts: [RideChartData.Series]) -> RideChartViewport? {
        var v = span
        v.inspectedTime = at.map(Double.init) ?? .nan
        return v.step(forward: forward, charts) ? v : nil
    }

    /// Panel.onMeasure's room: the height less the padding and the zoom row's 54 dp.
    static func fullRoom(_ fullHeight: CGFloat) -> CGFloat { max(0, fullHeight - 24 - 54) }
    /// The controls' scroll: at most 150 dp, at most a quarter of the room.
    static func controlsHeight(_ fullHeight: CGFloat) -> CGFloat { min(150, (fullRoom(fullHeight) * 0.25).rounded()) }
    /// The readings' scroll: the tallest cell, at least 120 dp, at most a quarter of the room (half stays for the plot).
    static func readingsHeight(tallest: CGFloat, fullHeight: CGFloat) -> CGFloat {
        min(max(120, tallest), (fullRoom(fullHeight) * 0.25).rounded())
    }

    /// The full-screen panel's height: the room there is, never under Panel's 520 dp minimum.
    static func fullHeight(available: CGFloat) -> CGFloat { max(520, available) }

    /// RideChartView.pan: a drag along the time axis, or two fingers, moves the span by `fraction` of the plot's width
    /// (positive: the finger moved right, earlier time comes in); clamped to the charge.
    static func panned(_ v: RideChartViewport?, duration: Double, fraction: Double) -> RideChartViewport {
        var next = v ?? RideChartViewport(duration: duration)
        next.pan(fraction)
        return next
    }

    /// RideChartView's pinch (onScale): zooms by `amount` about `focus`, a fraction of the plot's width.
    static func zoomed(_ v: RideChartViewport?, duration: Double, amount: Double, focus: Double) -> RideChartViewport {
        var next = v ?? RideChartViewport(duration: duration)
        next.zoom(amount, focus: min(1, max(0, focus)))
        return next
    }

    /// RideChartView.zoomBy: about the cursor where there is one in view, else the middle.
    private func zoom(_ amount: Double, _ span: RideChartViewport) {
        var v = span
        if let cursor, Double(cursor) >= v.from, Double(cursor) <= v.to, v.to > v.from {
            v.zoom(amount, focus: (Double(cursor) - v.from) / (v.to - v.from))
        } else { v.zoomBy(amount) }
        viewport = v
    }

    /// Panel.comparisonNote.
    private var comparisonNote: String {
        let saved = session.points.contains { $0.estimate != nil }
        let comparison = session.observedCompleteMono == nil ? TextCatalog.string("stats_charge_no_comparison")
            : TextCatalog.string("stats_charge_observed_full", ChargeHistoryText.dateTime(session.observedCompleteWall ?? 0))
        return saved ? comparison : TextCatalog.string("stats_charge_estimates_not_saved", comparison)
    }

    /// The chart's spoken summary: start, end, how long, the battery span.
    private var spokenSummary: String {
        let span = ChargeHistoryText.batterySpan(session)
        let ran = ChargeHistoryText.duration(session.lastSampleMono - session.startedMono)
        return [ChargeHistoryText.dateTime(session.startedWall), span, ran].joined(separator: ", ")
    }
}

/// The series to show, each a chip with Android's pattern mark and its own colour.
private struct SeriesChips: View {
    let data: [ChargeChartData.Series]
    let chosen: Set<String>
    let toggle: (String, Bool) -> Void
    var body: some View {
        ChargeChipFlow(spacing: 6) {
            ForEach(data, id: \.key) { series in
                let on = chosen.contains(series.key)
                let label = series.chart.available ? series.legend : TextCatalog.string("stats_charge_series_no_data", series.legend)
                Button { toggle(series.key, !on) } label: {
                    Text(chargeSeriesMark(series.chart.index) + label)
                        .font(VoltType.tag.font)
                        .foregroundStyle(on ? VoltPalette.text : VoltPalette.muted)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(minHeight: ChartChip.minHeight)
                        .background(RoundedRectangle(cornerRadius: 12).fill(on ? Color(uiColor: UIColor(chargeRGB: series.chart.color)).opacity(50 / 255) : VoltPalette.raised))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Color(uiColor: UIColor(chargeRGB: series.chart.color)) : VoltPalette.outline))
                }
                .buttonStyle(.voltChip(radius: 12))
                .accessibilityLabel(series.chart.available ? series.legend : TextCatalog.string("stats_charge_series_no_samples", series.legend))
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("charge-series:" + series.key)
            }
        }
    }
}

func chargeSeriesMark(_ index: Int) -> String { index % 3 == 0 ? "━ " : index % 3 == 1 ? "┄ " : "⋯ " }

/// Wrapping chips (ChargeHistoryDialog.Flow), right to left in RTL.
struct ChargeChipFlow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width { y += row + spacing; x = 0; row = 0 }
            x += size.width + spacing; row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > 0 && x + size.width > bounds.width { y += row + spacing; x = 0; row = 0 }
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(size))
            x += size.width + spacing; row = max(row, size.height)
        }
    }
}

/// The chart: each chosen series on its own scale (ChartScale's range, as RideChartView draws each against its own
/// axis), elapsed time across, a segment break wherever the recording has a gap (never a line across it), and the
/// cursor where the rider touches. Each series' axis ends (its scale's bottom and top, with its unit) stand at the
/// left in its colour.
/// The expanded chart (ChargeHistoryDialog.expand): Charge readings at 20 sp with Close, then the panel full screen.
private struct ExpandedChargePanel: View {
    let session: ChargeSessionStore.HistorySession
    let opening: (RideChartViewport?, Int64?)
    let handBack: (RideChartViewport?, Int64?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L.chargeReadings).font(VoltTypeSpec(.bold, 20, .title2).font).foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { dismiss() } label: {
                    VoltLineIcon(key: "close", size: 18).foregroundStyle(VoltPalette.text).frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.voltRow)
                .accessibilityLabel(TextCatalog.string("stats_charge_close_expanded"))
                .accessibilityIdentifier("charge-history-fullscreen-close")
            }
            .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 4)
            // Panel's full: at least 520 dp tall (setMinimumHeight), else the height there is, the chart taking what the
            // fixed parts leave; shorter screens (a phone on its side) scroll.
            GeometryReader { geo in
                ScrollView {
                    let height = ChargePanel.fullHeight(available: geo.size.height)
                    ChargePanel(session: session, full: true, handBack: handBack, opening: opening, fullHeight: height)
                        .frame(height: height)
                }
            }
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .accessibilityIdentifier("charge-history-fullscreen")
    }
}

/// The charge chart (ChargeHistoryDialog's RideChartView): each line's own column of five marks under its unit in its
/// colour (an estimate and its observed twin sharing one, muted), five horizontal gridlines and no vertical ones, the
/// lines on their own scales, the cursor with a dot on each line, and the elapsed-time marks under the plot (C02, C05).
private struct ChargeChart: View {
    let series: [ChargeChartData.Series]
    @Binding var cursor: Int64?
    /// The visible span, ms from the charge's start.
    var from: Double = 0
    var to: Double = .infinity
    /// A drag along the time axis or with two fingers: a fraction of the plot's width.
    var pan: (Double) -> Void = { _ in }
    /// A pinch: the zoom amount and its focus as a fraction of the plot's width.
    var pinch: (Double, Double) -> Void = { _, _ in }
    /// A double tap: the whole charge.
    var fit: () -> Void = {}

    var body: some View {
        let charts = series.map(\.chart)
        let axes = ChargeChartData.axes(charts)
        let span = Self.domain(series, from: from, to: to)
        let shownCursor = ChargePanel.cursorTime(cursor, charts).map(Double.init) ?? .nan
        GeometryReader { geo in
            let timeline = max(ChartTimeline.height, RideChartAxes.below)
            let plotHeight = max(1, geo.size.height - RideChartAxes.above - timeline)
            let columns = ChargeAxisText.columns(axes)
            let strip = RideChartAxes.strip(columns, chartWidth: geo.size.width)
            let gap: CGFloat = axes.isEmpty ? 0 : 8
            let plotWidth = max(1, geo.size.width - strip - gap)
            HStack(alignment: .top, spacing: gap) {
                RideChartAxes(selected: axes, columns: columns, strip: strip, height: plotHeight, background: VoltPalette.surface,
                              labelsFor: ChargeAxisText.labels, shared: ChargeChartData.sharedAxes(axes, among: charts))
                VStack(alignment: .leading, spacing: 0) {
                    Canvas { context, size in
                        RideChartPlot.grid(&context, size: size)
                        for s in charts {
                            RideChartPlot.line(s, in: &context, size: size, start: span.lowerBound, end: span.upperBound,
                                               colour: Self.colour(s), dashes: ([6, 4], [2, 3]))
                        }
                        RideChartPlot.cursor(charts, at: shownCursor, in: &context, size: size, start: span.lowerBound, end: span.upperBound,
                                             surface: VoltPalette.surface, colour: Self.colour)
                    }
                    .frame(width: plotWidth, height: plotHeight)
                    // RideChartView's time marks (ChartTimeline): as many as 60-point steps fit, a label left out where
                    // it would repeat or crowd the one before, in the charge's elapsed time (G05).
                    ChartTimeline(from: span.lowerBound, to: span.upperBound, width: plotWidth) { ms, _ in ChargeHistoryText.duration(Int64(ms)) }
                }
                // RideChartView.onTouchEvent: a touch on the plot inspects; a drag that starts under it, on the time axis,
                // pans; two fingers pan and pinch to zoom; a mostly vertical drag scrolls the page.
                .overlay {
                    ChartTouchSurface(plot: CGRect(x: 0, y: 0, width: plotWidth, height: plotHeight), inspect: { x in
                        let fraction = Double(min(1, max(0, x / plotWidth)))
                        cursor = ChargeChartMs.whole(span.lowerBound + fraction * (span.upperBound - span.lowerBound))
                    }, pan: pan, pinch: pinch, fit: fit)
                    .accessibilityHidden(true)
                }
                .padding(.top, RideChartAxes.above)
            }
        }
    }

    /// The span in ms: the whole charge until zoomed, never past its last sample.
    static func domain(_ series: [ChargeChartData.Series], from: Double, to: Double) -> ClosedRange<Double> {
        let last = series.compactMap { $0.chart.values.last?.time }.max().map { Double($0) } ?? 1
        let lo = max(0, from), hi = min(to, max(last, 1))
        return hi > lo ? lo...hi : lo...(lo + 1000)
    }

    static func colour(_ s: RideChartData.Series) -> Color { Color(uiColor: UIColor(chargeRGB: s.color)) }
}

/// The charge chart's axis words (ChargeHistoryDialog.Panel's ValueFormatter.axis and setAxisWidthDp): a clock time for
/// the finish lines (with the date when the scale crosses midnight, with seconds under four minutes), else the number
/// at the places a quarter of the scale needs; the unit above in its catalog symbol. Columns are 48 pt, a clock's 84,
/// a dated or seconds clock's 96. A time is whole ms as ChargeChartMs.whole takes it (Java's Math.round, saturating), on
/// every path the axis takes, so an absurd restored estimate opens its chart without a trap (#730 r1 F12, #1043 r1 F03).
enum ChargeAxisText {
    static func labels(_ s: RideChartData.Series) -> [String] {
        [ChargeStatsUnit.symbol(s.unit)] + (0..<5).map { tick in s.available ? label(s, s.scale.at(1 - Double(tick) / 4)) : "—" }
    }

    static func label(_ s: RideChartData.Series, _ value: Double, zone: TimeZone = .current) -> String {
        if s.unit == ChargeChartData.UNIT_TIME {
            return clock(ChargeChartMs.whole(value), date: crossesDay(s, zone: zone), seconds: s.max - s.min < 240_000, zone: zone)
        }
        let step = s.max / 4 - s.min / 4
        let places = step > 0 ? max(0, min(6, Int(ceil(-log10(step))))) : 0
        let number = abs(value) < pow(10, Double(-places)) / 2 ? 0 : value
        return abs(number) >= 1_000_000 ? String(format: "%.1e", number) : Fmt.decimal(.phone, number, places)
    }

    static func columns(_ axes: [RideChartData.Series], zone: TimeZone = .current) -> [CGFloat] {
        axes.map { s in
            guard s.unit == ChargeChartData.UNIT_TIME else { return 48 }
            return crossesDay(s, zone: zone) || s.max - s.min < 240_000 ? 96 : 84
        }
    }

    /// The scale's ends fall on different days (Java's "yyyy-DDD" in the phone's zone).
    static func crossesDay(_ s: RideChartData.Series, zone: TimeZone = .current) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let a = Date(timeIntervalSince1970: Double(ChargeChartMs.whole(s.min)) / 1000)
        let b = Date(timeIntervalSince1970: Double(ChargeChartMs.whole(s.max)) / 1000)
        return !calendar.isDate(a, inSameDayAs: b)
    }

    static func clock(_ wall: Int64, date: Bool, seconds: Bool, zone: TimeZone = .current) -> String {
        let time = seconds
            ? RidingShownFormat.clockSeconds(wallMs: wall, use24Hour: AppSettingsState.use24Hour, zone: zone, locale: AppSettingsState.displayLocale)
            : L.clock(wall, zone: zone)
        guard date else { return time }
        return ChargeChartData.axisDay(wall, zone: zone, locale: AppSettingsState.displayLocale) + " " + time
    }
}

/// The readings at the cursor (Panel.inspect): each chosen series' value and time, and under an estimate its provenance.
struct ReadingsAtCursor: View {
    let series: [ChargeChartData.Series]
    let history: [ChargeEstimateHistory.Point]
    let time: Int64
    /// Told the tallest cell the chosen lines can show (Panel.tallestCell); nil where nothing asks.
    var tallest: ((CGFloat) -> Void)? = nil

    var body: some View {
        // Android's readings row: a sideways scroll whose edges fade over 16 dp where there's more (G06).
        FadingEdgeScroll {
            HStack(alignment: .top, spacing: 0) {
                ForEach(series, id: \.key) { s in
                    let value = s.chart.sampleAt(Double(time))
                    let detail: String? = value.flatMap { v in
                        guard s.key.hasPrefix("estimated_") || s.key.hasPrefix("limit_"), let e = estimate(at: v.time) else { return nil }
                        return provenance(e, limit: s.key.hasPrefix("limit_"))
                    }
                    let reading = Self.reading(s, value)
                    let stamp = value?.value == nil ? "—" : TextCatalog.string("stats_charge_sample_at", RideFormat.clock(value!.time))
                    cell(mark: chargeSeriesMark(s.chart.index) + s.legend, reading: reading, stamp: stamp, detail: detail)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Self.cellSpoken(s.legend, reading: reading, stamp: stamp))
                        .accessibilityValue(detail ?? "")
                }
            }
        }
        // The tallest cell, measured from the chosen lines' every possible detail (never the cells under the cursor), so
        // the row's height changes only with the lines or the text size.
        .background(alignment: .topLeading) {
            if let tallest {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(probeDetails.enumerated()), id: \.offset) { _, detail in
                        cell(mark: series.first?.legend ?? "—", reading: "—", stamp: "—", detail: detail)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .hidden()
                .accessibilityHidden(true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tallest($0) }
            }
        }
    }

    private func cell(mark: String, reading: String, stamp: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(mark).font(VoltType.caption.font).foregroundStyle(VoltPalette.text).lineLimit(1)
            Text(reading).font(VoltType.readingValue.font).foregroundStyle(VoltPalette.text).lineLimit(1)
            Text(stamp).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(1)
            if let detail {
                Text(detail).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .frame(maxWidth: 260, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minWidth: 124, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 6)
    }

    /// Every detail the chosen estimate lines can show (each distinct saved estimate once), and none (the plain cell).
    private var probeDetails: [String?] {
        var out: [String?] = [nil], seen = Set<String>()
        for s in series where s.key.hasPrefix("estimated_") || s.key.hasPrefix("limit_") {
            for point in history {
                guard let e = point.estimate else { continue }
                let text = provenance(e, limit: s.key.hasPrefix("limit_"))
                if seen.insert(text).inserted { out.append(text) }
            }
        }
        return out
    }

    /// One cell as said (ChargeHistoryDialog's statsChargeCellDescription): the line's name without its pattern mark, its
    /// value and when it was taken, "Voltage: 41.2 V, At 12:03"; an estimate's detail line follows as the value.
    static func cellSpoken(_ legend: String, reading: String, stamp: String) -> String {
        TextCatalog.string("stats_charge_cell_description", legend, reading, stamp)
    }

    /// What VoiceOver says after stepping to a sample: its time, then each chosen line's value there.
    static func spoken(_ series: [ChargeChartData.Series], time: Int64) -> String {
        let values = series.map { s in L.labelValue(s.legend, reading(s, s.chart.sampleAt(Double(time)))) }
        return ([TextCatalog.string("stats_charge_sample_at", RideFormat.clock(time))] + values).joined(separator: ", ")
    }

    private static func reading(_ s: ChargeChartData.Series, _ value: RideChartData.Value?) -> String {
        guard let value, let v = value.value, v.isFinite else { return "—" }
        if s.chart.unit == ChargeChartData.UNIT_TIME { return ChargeHistoryText.dateTime(ChargeChartMs.whole(v)) }
        return Fmt.decimal(.us, v, abs(v) >= 100 ? 0 : 1) + " " + ChargeStatsUnit.symbol(s.chart.unit)
    }

    /// Panel.estimateAt: the saved estimate at exactly this sample.
    private func estimate(at time: Int64) -> ChargeSessionStore.Estimate? {
        var low = 0, high = history.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let stamp = Int64((history[mid].elapsedMinutes * 60_000).rounded(.toNearestOrAwayFromZero))
            if stamp < time { low = mid + 1 } else if stamp > time { high = mid - 1 } else { return history[mid].estimate }
        }
        return nil
    }

    /// Panel.detail: where it came from, the estimator (its version joined so it never breaks), what it learned, its target.
    private func provenance(_ e: ChargeSessionStore.Estimate, limit: Bool) -> String {
        let from = source(limit ? e.limitSource : e.fullSource)
        var more = ""
        if e.learnedSessions > 0 { more += TextCatalog.plural("stats_charge_learned", e.learnedSessions, e.learnedSessions) }
        if limit, let target = e.targetPercent { more += TextCatalog.string("stats_charge_target", Fmt.decimal(.phone, target, 0)) }
        return TextCatalog.string("stats_charge_estimator", from, ChargeTraceDetail.joined(e.version)) + more
    }

    private func source(_ s: ChargeSessionStore.Source?) -> String {
        switch s {
        case .personal?: return TextCatalog.string("stats_charge_source_personal")
        case .stockReference?: return TextCatalog.string("stats_charge_source_stock")
        case .fastReference?: return TextCatalog.string("stats_charge_source_fast")
        case .currentRate?: return TextCatalog.string("stats_charge_source_current_rate")
        default: return TextCatalog.string("stats_charge_source_unavailable")
        }
    }
}

/// StatsLabels.unitSymbol: a unit code's symbol in the shown language (UnitCode), else the code itself.
enum ChargeStatsUnit {
    static let keys: [String: String] = [
        "km/h": "units_kmh", "mph": "units_mph", "km": "units_km", "mi": "units_mi", "V": "units_volt", "A": "units_amp",
        "W": "units_watt", "Wh": "units_watt_hour", "Ah": "units_amp_hour", "°C": "units_celsius", "°F": "units_fahrenheit",
        ChargeChartData.UNIT_TIME: "readings_unit_time", "min": "units_minute",
    ]
    static func symbol(_ code: String) -> String {
        guard let key = keys[code], TextCatalog.has(key) else { return code }
        return TextCatalog.string(key)
    }
}

/// A chart value as whole milliseconds, as Java's Math.round takes it: NaN is 0 and a value past the range saturates, so
/// an absurd restored reading never traps (#730 r1 F12).
enum ChargeChartMs {
    static func whole(_ x: Double) -> Int64 {
        if x.isNaN { return 0 }
        if x >= 9.223372036854775807e18 { return Int64.max }
        if x <= -9.223372036854775808e18 { return Int64.min }
        let floor = x.rounded(.down)
        return Int64(x - floor >= 0.5 ? floor + 1 : floor)
    }
}

/// One charger in Which charger is attached? at the accessibility sizes: its name and a radio mark. Whole words (the
/// narrow-label ladder, #934 r1 F01): German's one-word Originalladegerät and Schnellladegerät step down a size at AX5
/// on a narrow phone rather than break mid-word.
struct ChargerChoiceRow: View {
    let words: String
    let selected: Bool
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                WholeWordText(text: words).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? VoltPalette.accent : VoltPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
