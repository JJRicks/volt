// Service › Experimental controls (Android's MoreScreen.lab): the intro card (its title, and what can be tried on this
// model, or why nothing can), Connect while disconnected, the one notice that holds every row (moving, locked,
// stale…), the controls to try (each with its status, its value and Try or Set back), those this scooter doesn't
// report, the footer, then Command evidence and Clear try results. A row opens its try sheet (ExperimentalTrySheet).
// Drawn from ExperimentalPage (VoltKit), which tests pin. Help verify lists the controls the official app offers on this
// model that Volt hasn't verified here, tried the same way. An unfinished try's Review opens the review (TestReviewViews).
import SwiftUI
import VoltKit

extension Route {
    static let experimental = Route(HubPages.serviceExperimental)
}

extension L {
    static var experimentalTitle: String { TextCatalog.string("hub_page_service_experimental") }
}

extension AppModel {
    /// BleController.clearTries: this scooter's finished tries go (their results, report entries and Set back); the
    /// count cleared, or nil when the records are unavailable. The simulator journals nothing and is no saved scooter:
    /// while it runs nothing is cleared, never the saved scooter's records (#887 r1 F07).
    func clearTries() -> Int? {
        if let c = connection, c.isSimulated, c.phase != .closed { return 0 }
        let live = connection.flatMap { $0.phase == .closed ? nil : $0.session?.profileId }
        guard let profile = live ?? activeScooter?.id.uuidString else { return 0 }
        do { return try testJournal.clearTries(profile) } catch { return nil }
    }
}

/// Opening Experimental controls on one control's try (HubNav.Args.inspect): from a Scooter page's Experimental entry,
/// a Home tile or a search result. The page opens the sheet once it is on screen.
@MainActor
enum ExperimentalRoute {
    static func open(_ key: String, _ router: Router) {
        SearchLanding.shared.askInspect(key)
        router.path = HubPages.path(HubPages.serviceExperimental).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
    }
}

/// The page's Connect (MoreScreen's labConnect → MainActivity.connect), as the last-seen banner's: Bluetooth not allowed
/// opens Volt's Settings; Bluetooth off or missing says so and tries again; else the active scooter's connection (#908
/// r2 F02: connectLast alone ignored a Bluetooth wait as already connecting).
@MainActor
enum ExperimentalConnect {
    /// The words said for a Bluetooth wait (off or missing), or nil.
    @discardableResult
    static func tap(_ model: AppModel, _ router: Router) -> String? {
        var words: String?
        if let phase = model.connection?.phase, case .waitingForBluetooth(let why) = phase, why == .off || why == .unsupported {
            words = ScooterRow.status(phase)
            model.rides.notify(words!)
        }
        LastSeenBannerHost.connect(model, router)
        return words
    }
}

/// The sheet's control, as an Identifiable item.
struct ExperimentalSheetItem: Identifiable, Hashable {
    let key: String
    var id: String { key }
}

struct ExperimentalView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if let c = model.connection { ExperimentalPageView(connection: c) } else { ExperimentalPageView(connection: nil) }
    }
}

struct ExperimentalPageView: View {
    let connection: ScooterConnection?
    var body: some View {
        if let connection { ObservedExperimentalPage(connection: connection) } else { ExperimentalContent(connection: nil) }
    }
}

private struct ObservedExperimentalPage: View {
    @ObservedObject var connection: ScooterConnection
    var body: some View { ExperimentalContent(connection: connection) }
}

/// The page's inputs (ExperimentalPage.Inputs) from the connection, if any. With none, or one that is closed, idle
/// (automatic connection off: nothing is connecting), stopped (it needs the owner) or waiting on unusable Bluetooth, the
/// page is Android's DISCONNECTED one, read from the saved active scooter's model and journal (BleController.descriptor
/// offline; #908 r1 F03, F04, F05).
@MainActor
func experimentalInputs(_ connection: ScooterConnection?, model: AppModel, units: String) -> ExperimentalPage.Inputs {
    let closed: Bool = {
        guard let phase = connection?.phase else { return true }
        switch phase {
        case .closed, .idle, .stopped: return true
        // Bluetooth off, not allowed or missing: nothing is connecting either (Android's connect fails to DISCONNECTED).
        case .waitingForBluetooth(let availability): return availability != .unknown && availability != .ready
        default: return false
        }
    }()
    let offline = ExperimentalPage.Inputs.Offline(descriptor: model.activeScooterDescriptor, journal: model.testJournal,
                                                  profileId: model.activeScooter?.id.uuidString)
    return ExperimentalPage.Inputs(session: closed ? nil : connection?.session, panel: connection?.panel ?? ControlPanel(),
                                   units: units, disconnected: closed, offline: offline)
}

private struct ExperimentalContent: View {
    let connection: ScooterConnection?
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @State private var sheet: ExperimentalSheetItem?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var clearing = false
    @State private var evidence = false
    /// Faster live readings (Lab, on unless switched off; FastSpeedReads.KEY): an app switch, saved only once chosen; absent
    /// reads as FastSpeedReads.DEFAULT_ON, as Session's switch does.
    @AppStorage(PrefsRegistry.App.fasterLiveReadings.name) private var fasterReadings = FastSpeedReads.DEFAULT_ON

    var body: some View {
        let inputs = experimentalInputs(connection, model: model, units: units)
        let page = ExperimentalPage.page(inputs)
        let offersFaster = Session.fasterReadingsOffered(inputs.descriptor, simulated: connection?.isSimulated == true && !inputs.disconnected)
        VoltPage(title: L.experimentalTitle, page: HubPages.serviceExperimental) {
            intro(page)
            if page.connect {
                Button(TextCatalog.string("more_connect")) { ExperimentalConnect.tap(model, router) }
                    .buttonStyle(VoltPrimaryButtonStyle()).accessibilityIdentifier("lab-connect")
                    .voltRevealed()
            }
            if let notice = page.notice { noticeView(notice).voltRevealed() }
            if !page.tryRows.isEmpty {
                VoltSectionLabel(text: TextCatalog.string("more_lab_try_here"))
                SettingsGroup { rows(page.tryRows) }.accessibilityIdentifier("lab-try")
            }
            if !page.verifyRows.isEmpty {
                VoltSectionLabel(text: TextCatalog.string("more_lab_help_verify"))
                SettingsGroup { rows(page.verifyRows) }.accessibilityIdentifier("lab-verify")
                footnote(TextCatalog.string("more_lab_verify_note"))
            }
            if !page.absentRows.isEmpty {
                VoltSectionLabel(text: TextCatalog.string("more_lab_absent"))
                SettingsGroup { rows(page.absentRows) }.accessibilityIdentifier("lab-absent")
                footnote(TextCatalog.string("more_lab_absent_note"))
            }
            footnote(page.footer)
            // Faster live readings (FastSpeedReads): an app switch that only reads, on unless switched off, offered where the
            // ride read (0x71) speed layout is known or this scooter can check it (Session.fasterReadingsOffered); hidden on
            // every other model.
            if offersFaster {
                SettingsGroup {
                    SettingsToggleRow(title: TextCatalog.string("more_lab_faster_readings"), subtitle: TextCatalog.string("more_lab_faster_readings_sub"),
                                      style: .more, icon: "speed", isOn: $fasterReadings)
                }
                .accessibilityIdentifier("lab_faster_readings")
                .voltRevealed()
            }
            SettingsGroup {
                SettingsActionRow(title: TextCatalog.string("more_lab_evidence"), style: .more, icon: "stats", identifier: "lab-evidence") {
                    evidence = true
                }
                Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.leading, VoltMetrics.groupCardPaddingHorizontal)
                Button { clearing = true } label: {
                    Text(TextCatalog.string("more_lab_clear_tries"))
                        .font(VoltType.body.font).foregroundStyle(ControlColors.danger)
                        .frame(maxWidth: .infinity, minHeight: VoltMetrics.moreRowMinHeight, alignment: .leading)
                        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.voltRow)
                .accessibilityIdentifier("lab-clear")
            }
        }
        // MoreScreen.refreshLab (:2330-2338): Connect, Faster live readings and the notice fade while the page glides (D5).
        .voltReveals([page.connect, offersFaster, page.notice != nil])
        .onAppear { openAsked(inputs) }
        .onChange(of: inputs.ready) { _, _ in openAsked(experimentalInputs(connection, model: model, units: units)) }
        .sheet(item: $sheet) { item in
            // Disconnected the sheet still opens, read from the saved scooter (its why says to connect; #908 r1 F01).
            ExperimentalTrySheet(key: item.key, connection: connection, review: { sheet = nil; TestReviewRoute.open(router) })
        }
        .sheet(isPresented: $evidence) {
            ConnectionActivitySheet(results: connection?.panel.commandResults ?? [], events: connection?.events.lines ?? [])
        }
        #if DEBUG
        .renderAsk("lab-clear", after: 3) { clearing = true }
        #endif
        .alert(TextCatalog.string("more_lab_clear_title"), isPresented: $clearing) {
            Button(L.cancel, role: .cancel) {}
            Button(TextCatalog.string("more_clear"), role: .destructive) { clear() }
        } message: {
            Text(TextCatalog.string("more_lab_clear_body"))
        }
    }

    /// A Scooter page's Experimental entry, a Home tile or a search result names a control: its try opens once the page
    /// is on screen, only where it is an Experimental try now (inspectQuickFeature).
    private func openAsked(_ inputs: ExperimentalPage.Inputs) {
        guard let key = SearchLanding.shared.inspect else { return }
        if ExperimentalPage.sheetOpens(inputs, key) {
            _ = SearchLanding.shared.takeInspect()
            DispatchQueue.main.async { sheet = ExperimentalSheetItem(key: key) }
        } else if inputs.disconnected || inputs.ready {
            // Not an Experimental try here now: nothing opens.
            _ = SearchLanding.shared.takeInspect()
        } // Still connecting: it opens once the connection is ready.
    }

    private func clear() {
        guard let cleared = model.clearTries() else {
            model.rides.notify(TextCatalog.string("ble_test_records_unavailable")); return
        }
        connection?.objectWillChange.send()
        model.rides.notify(cleared == 0 ? TextCatalog.string("more_lab_cleared_none") : TextCatalog.plural("more_lab_cleared", cleared, cleared))
    }

    private func intro(_ page: ExperimentalPage.Page) -> some View {
        VoltCard {
            // At the accessibility sizes the icon sits above the words, so they get the card's whole width.
            let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            stack {
                Image(systemName: "flask").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(RideColors.orange)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: VoltMetrics.rowIconRadius, style: .continuous).fill(RideColors.orange.opacity(0.14)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(page.title).font(VoltTypeSpec(.bold, 16, .headline).font).foregroundStyle(VoltPalette.text)
                        .accessibilityAddTraits(.isHeader).fixedSize(horizontal: false, vertical: true)
                    Text(page.intro).font(VoltTypeSpec(.regular, 13.5, .subheadline).font).foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier("lab-intro")
    }

    private func noticeView(_ text: String) -> some View {
        Text(text)
            .font(VoltTypeSpec(.regular, 14, .body).font)
            .foregroundStyle(VoltPalette.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.accent.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(VoltPalette.accent.opacity(0.3), lineWidth: 1))
            .accessibilityIdentifier("lab-notice")
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }

    @ViewBuilder private func rows(_ rows: [ExperimentalPage.Row]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.key) { index, row in
            if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.leading, VoltMetrics.groupCardPaddingHorizontal) }
            ExperimentalRowView(row: row, open: { sheet = ExperimentalSheetItem(key: row.key) }, act: { act(row) })
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        }
    }

    /// labAction: Review opens the review (MoreScreen.reviewTry), Set back goes in one tap, else the try sheet.
    private func act(_ row: ExperimentalPage.Row) {
        if row.action == .review { TestReviewRoute.open(router); return }
        guard let connection else { return }
        switch row.action {
        case .setBack?:
            if !connection.setBack(row.key), let words = connection.securityMessage { model.rides.notify(words) }
        case .tryIt?: sheet = ExperimentalSheetItem(key: row.key)
        case .review?, nil: break
        }
    }
}

/// One row (labRow): the control's icon and name, its status and value, and its Try or Set back pill. A row this
/// scooter doesn't report is muted, with no status or action.
struct ExperimentalRowView: View {
    let row: ExperimentalPage.Row
    let open: () -> Void
    let act: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    words
                    if row.action != nil { actionPill }
                }
            } else {
                HStack(spacing: 12) {
                    VoltIconSquare(symbol: ControlIcons.symbol(row.key), tint: row.reported ? VoltPalette.accentText : VoltPalette.muted)
                    words
                    Spacer(minLength: 0)
                    if row.action != nil { actionPill.padding(.leading, 10) }
                }
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: row.reported ? 64 : 52)
        .contentShape(Rectangle())
        .onTapGesture { if row.reported { open() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lab-row-" + row.key)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.label)
                .font(VoltTypeSpec(.regular, 15, .body).font)
                .foregroundStyle(row.reported ? VoltPalette.text : VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            if row.reported {
                ExperimentalFlow(spacing: 8) {
                    if let status = row.status { ExperimentalStatusPill(status: status) }
                    if let now = row.now {
                        Text(now).font(VoltTypeSpec(.regular, 12.5, .caption).font).foregroundStyle(VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
        .accessibilityAddTraits(row.reported ? .isButton : [])
        .accessibilityAction { if row.reported { open() } }
    }

    private var actionPill: some View {
        Button(action: act) {
            Text(row.action?.title ?? "")
                .font(VoltTypeSpec(.semibold, 13, .subheadline).font)
                .lineLimit(1)
                .foregroundStyle(row.actionEnabled ? Color.white : VoltPalette.muted)
                .padding(.horizontal, 16)
                .frame(minWidth: 64, minHeight: 34)
                .background(Capsule().fill(row.actionEnabled ? VoltPalette.accent : VoltPalette.raised))
                .frame(minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltPill(onAccent: row.actionEnabled))
        .disabled(!row.actionEnabled)
        .accessibilityLabel(row.actionSpoken)
        .accessibilityIdentifier("lab-action-" + row.key)
    }
}

/// LadderPill: the first of its words that fits (full, then shorter; an empty last rung takes no room), as a filled
/// pill in its colour, a raised grey pill, or quiet words. VoiceOver reads the full words with the row.
struct ExperimentalStatusPill: View {
    let status: ExperimentalPage.Status
    /// One rung only (the try sheet tries each on the name's line in turn); nil: the longest rung that fits.
    var only: String? = nil
    /// Never nothing (the try sheet's line of its own): the longest non-empty rung that fits, else the shortest
    /// wrapping between words.
    var whole = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let only {
                pill(only)
            } else if whole {
                let said = status.rungs.filter { !$0.isEmpty }
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(said.enumerated()), id: \.offset) { _, words in pill(words) }
                    if let last = said.last { pill(last, wraps: true) }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(status.rungs.enumerated()), id: \.offset) { _, words in
                        if words.isEmpty { Color.clear.frame(width: 0, height: 0) } else { pill(words) }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func pill(_ words: String, wraps: Bool = false) -> some View {
        if wraps {
            styled(WholeWordText(text: words))
        } else {
            styled(Text(words).lineLimit(1).fixedSize())
        }
    }

    private func styled<V: View>(_ words: V) -> some View {
        let color = ExperimentalStatusPill.color(status.tone)
        return words
            .font(VoltTypeSpec(.semibold, 11.5, .caption2).font)
            .foregroundStyle(status.quiet || status.filled ? color : VoltPalette.muted)
            .padding(.horizontal, status.quiet ? 0 : 9).padding(.vertical, 4)
            .background(Capsule().fill(status.quiet ? Color.clear
                : status.filled ? color.opacity(scheme == .dark ? 46.0 / 255 : 34.0 / 255) : VoltPalette.raised))
    }

    static func color(_ tone: ExperimentalPage.Tone) -> Color {
        switch tone {
        case .muted: return VoltPalette.muted
        case .ok: return VoltPalette.ok
        case .danger: return ControlColors.danger
        case .orange: return RideColors.orange
        }
    }
}

/// A row of small items that wraps onto more lines when they don't fit (Android's Flow).
struct ExperimentalFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if size.width == 0 && size.height == 0 { continue }
            if x > 0 && x + size.width > width { x = 0; y += line + 4; line = 0 }
            x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if size.width == 0 && size.height == 0 { v.place(at: bounds.origin, proposal: .zero); continue }
            if x > 0 && x + size.width > bounds.width { x = 0; y += line + 4; line = 0 }
            v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: nil))
            x += size.width + spacing; line = max(line, size.height)
        }
    }
}
