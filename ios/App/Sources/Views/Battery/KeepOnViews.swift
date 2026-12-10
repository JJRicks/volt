// Keep the scooter on while charging on screen (KeepOnHub): the Battery & charging page's row with its switch
// (MainActivity.KeepOnRow, under the battery alerts in CHARGING), Home's quiet line while this charge's lock duration is
// raised (KeepOnLine) and its one-time suggestion with the sheet it opens (ChargeEstimateTip.Tip.KEEP_ON,
// KeepOnTipSheet); with it, the other estimate tips in the same slot (RecordTipSheet, ChargerTipSheet; EstimateTips).

import SwiftUI
import UIKit
import VoltKit

/// The row, for the selected scooter's model when it has the control (keepOnOffered); nothing otherwise.
struct KeepOnRow: View {
    @EnvironmentObject private var model: AppModel

    var body: some View { KeepOnRowContent(hub: model.keepOn) }
}

struct KeepOnRowContent: View {
    @ObservedObject var hub: KeepOnHub

    var body: some View {
        if hub.offered {
            Group {
                Button { hub.setEnabled(!hub.enabled) } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        ScheduleRowLayout(symbol: "lock", title: L.keepOnRow, muted: false) {
                            Toggle(L.keepOnRow, isOn: Binding(get: { hub.enabled }, set: { hub.setEnabled($0) }))
                                .labelsHidden()
                                .tint(VoltPalette.accent)
                        }
                        Text(L.keepOnRowDetail)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 2)
                            .padding(.bottom, 8)
                    }
                }
                .buttonStyle(.voltRow)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L.labelValueDetail(L.keepOnRow, hub.enabled ? L.on : L.off, L.keepOnRowDetail))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("keep-on-row")
                .sensoryFeedback(.selection, trigger: hub.enabled)
            }
            // Its own card, or a row of Battery & charging's CHARGING card (glued under Low battery alert).
            .modifier(BatteryCardPiece())
            // A search result for the row lands here (Android's keep_on_charging_row tag).
            .searchAnchor(HubSearchTables.rowKeepOn)
        }
    }
}

/// Home's charging view, under its tiles: the line while Volt has raised this charge's lock duration, and the estimate
/// tip (ChargeEstimateTip: Keep the scooter on's one-time suggestion, Record this charger, or Improve this estimate),
/// which opens its sheet. Either comes and goes with motion.
struct KeepOnHomeLines: View {
    @ObservedObject var hub: KeepOnHub
    /// The charging view's time left (ScooterConnection.minutesLeft).
    let minutesLeft: Double?
    /// The charging view is shown (Home's visible copy; false for its hidden measuring copy): the suggestion counts as
    /// shown once it is also inside the page's scrolled viewport.
    let shown: Bool
    @EnvironmentObject private var model: AppModel

    var body: some View {
        EstimateTipLines(hub: hub, tips: model.estimateTips, charges: model.charges, minutesLeft: minutesLeft, shown: shown)
    }

    /// A view `size` big is on screen when at least half its height lies inside the scroll view's visible bounds
    /// (`viewport`, in the view's own space; nil outside a scroll view, where it is on screen as laid out).
    static func onScreen(_ size: CGSize, viewport: CGRect?) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        guard let viewport else { return true }
        let seen = CGRect(origin: .zero, size: size).intersection(viewport)
        return !seen.isNull && seen.width > 0 && seen.height * 2 >= size.height
    }
}

/// The sheet a tip opens (DashboardScreen.openTip), with what the charger tip offered fixed at the tap (#577 F03).
enum EstimateTipSheet: Identifiable {
    case keepOn, record
    case charger(ChargeSessionStore.Charger, files: Bool, offered: Int64?)
    var id: String {
        switch self {
        case .keepOn: return "keep-on"
        case .record: return "record"
        case let .charger(family, files, _): return "charger-" + family.rawValue + (files ? "-files" : "")
        }
    }
}

/// What follows a tip's sheet once it has gone: Record this charge's charger question, Charge history & recordings, or
/// the tip hidden.
enum EstimateTipAfter: Equatable {
    case record, history, hide(ChargeEstimateTip.Tip)

    /// What follows once the tip's sheet has gone. Record this charge's question is the one over the whole app
    /// (ChargeRecordRootSheet), which a notice's route closes and which says a refused or failed start on the app's
    /// message line, Android's toast (#853 r1).
    func follow(router: Router, hide: (ChargeEstimateTip.Tip) -> Void) {
        switch self {
        case .record: router.chargeRecordAsking = true
        case .history: router.path.append(Route.batteryHistory)
        case let .hide(tip): hide(tip)
        }
    }
}

private struct EstimateTipLines: View {
    @ObservedObject var hub: KeepOnHub
    @ObservedObject var tips: EstimateTips
    @ObservedObject var charges: ChargeRecordingController
    let minutesLeft: Double?
    let shown: Bool
    /// The suggestion is inside the scroll view's visible bounds (at least half of it).
    @State private var inView = false
    @State private var showing: ChargeEstimateTip.Tip?
    #if DEBUG
    @State private var renderOpened = false
    #endif

    var body: some View {
        let back = hub.backToHours
        VStack(spacing: 0) {
            if let back { KeepOnLine(set: KeepOnCharging.hours(KeepOnCharging.raisedValue), back: back).transition(.opacity) }
            if let tip = showing {
                EstimateTipPlaced(tip: tip) { tips.open(tip) }
                // Shown once it's really on screen, not when Home builds it below the fold (#753 r1 F07).
                .onGeometryChange(for: Bool.self) { proxy in
                    KeepOnHomeLines.onScreen(proxy.size, viewport: proxy.bounds(of: .scrollView))
                } action: { inView = $0 }
                .onChange(of: shown && inView && tip == .keepOn, initial: true) { _, now in if now { hub.tipOnScreen() } }
                .transition(.opacity)
            }
        }
        .voltAnimation(.easeInOut(duration: 0.25), value: back)
        .voltAnimation(.easeInOut(duration: 0.25), value: showing)
        // Android's showTip runs with every refresh: the far-off run and the store's answer move without a publish, so
        // the slot looks again every two seconds as well as whenever what it reads changes.
        .background {
            TimelineView(.periodic(from: .now, by: 2)) { context in
                Color.clear.onChange(of: context.date, initial: true) { refresh() }
            }
        }
        .onChange(of: hub.suggested(minutesLeft: minutesLeft)) { refresh() }
        .onChange(of: charges.active) { refresh() }
        .onChange(of: charges.snapshotRevision) { refresh() }
        .onChange(of: charges.loading) { refresh() }
        .onReceive(tips.objectWillChange) { DispatchQueue.main.async { refresh() } }
        #if DEBUG
        // The tip's sheet opens once the tip is shown (on appear it isn't yet: `shown` and the tip come a moment later).
        .onChange(of: shown && showing != nil, initial: true) { _, ready in
            guard ready, !renderOpened, KeepOnRenders.showsTip || KeepOnRenders.opensEstimateTip else { return }
            renderOpened = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if KeepOnRenders.showsTip { tips.sheet = .keepOn } else if let showing { tips.open(showing) }
            }
        }
        #endif
    }

    /// DashboardScreen.ChargingHero.showTip: Keep the scooter on's suggestion, else the charger tip, else the record tip.
    private func refresh() {
        var next = tips.tip(keepOn: hub.suggested(minutesLeft: minutesLeft))
        #if DEBUG
        if KeepOnRenders.showsTip { next = .keepOn }
        #endif
        if next != showing { showing = next }
    }
}

/// EstimateTipSlot's place under the charging hero's tiles: the pill's start lines up with the time tile's (the whole
/// width under a stacked pair), and it has the tile's width to step down its ladder in.
struct EstimateTipPlaced: View {
    let tip: ChargeEstimateTip.Tip
    let open: () -> Void
    @Environment(\.timeTileColumn) private var column

    var body: some View {
        EstimateTipPill(tip: tip, open: open)
            .frame(maxWidth: column?.width ?? .infinity, alignment: .leading)
            .padding(.leading, column?.leading ?? 0)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// EstimateTipSlot's pill: 12 pt medium words in the accent's text colour beside the tip's icon, in an outlined pill
/// (the accent's text colour at 110/255 on a light page, 120 on a dark one) drawn 8 pt in from the top and bottom of a
/// 48 pt target. The narrow-label ladder (TileRung): the full words on one line where they fit, else the short ones,
/// else the icon alone, which a long press names with Android's tooltip. VoiceOver hears the full words.
struct EstimateTipPill: View {
    let tip: ChargeEstimateTip.Tip
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var tooltip: CGPoint?
    @State private var tooltipRun = 0
    /// A finger is on the pill: EstimateTipSlot's ripple, the accent at 36/255 inside the outline.
    @State private var pressed = false

    /// The outline's alpha (of 255) on a dark or light page.
    static func outlineAlpha(dark: Bool) -> Double { dark ? 120 : 110 }
    /// The sides: 10 before the icon with words beside it, 12 around the icon alone, 12 after.
    static func leading(words: Bool) -> CGFloat { words ? 10 : 12 }
    static let trailing: CGFloat = 12, gap: CGFloat = 6, target: CGFloat = 48, inset: CGFloat = 8
    /// Above and below: the outline's 8 pt inset plus 6 inside it, so larger text grows the pill, never past its outline.
    static let around: CGFloat = 14
    /// EstimateTipSlot's RippleDrawable colour: the accent at 36/255, masked to the inset pill.
    static var pressTint: Color { VoltPalette.accent.opacity(36.0 / 255) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // The press look is tracked as VoltPressArea does (onPressingChanged, gone once the finger moves or lifts).
            pill(EstimateTipText.words(tip)).contentShape(Rectangle()).onTapGesture(perform: open)
                .onLongPressGesture(minimumDuration: VoltPressArea.hold, maximumDistance: VoltPressArea.slop, perform: {},
                                    onPressingChanged: { pressed = $0 })
            pill(EstimateTipText.short(tip)).contentShape(Rectangle()).onTapGesture(perform: open)
                .onLongPressGesture(minimumDuration: VoltPressArea.hold, maximumDistance: VoltPressArea.slop, perform: {},
                                    onPressingChanged: { pressed = $0 })
            // The icon alone: a tap acts, a long press names it (Android's tooltip; the words' rungs have none).
            pill(nil).contentShape(Rectangle()).onTapGesture(perform: open)
                .onLongPressGesture(perform: press, onPressingChanged: { pressed = $0 })
                .androidTooltip(EstimateTipText.words(tip), at: tooltip)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EstimateTipText.words(tip))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .accessibilityIdentifier(EstimateTipText.identifier(tip))
    }

    private func pill(_ words: String?) -> some View {
        let outline = VoltPalette.accentText.opacity(Self.outlineAlpha(dark: scheme == .dark) / 255)
        return HStack(spacing: words == nil ? 0 : Self.gap) {
            Image(systemName: EstimateTipText.symbol(tip)).voltSymbol(14, relativeTo: .footnote)
            if let words { Text(words).lineLimit(1) }
        }
        .font(VoltType.caption.weight(.medium).font)
        .foregroundStyle(VoltPalette.accentText)
        .padding(.leading, Self.leading(words: words != nil)).padding(.trailing, Self.trailing)
        .padding(.vertical, Self.around)
        .frame(minHeight: Self.target)
        .background(Capsule().strokeBorder(outline, lineWidth: 1)
            .voltPress(pressed, tint: Self.pressTint, shape: .capsule, scales: false)
            .padding(.vertical, Self.inset))
        .fixedSize()
    }

    /// The icon alone's tooltip, gone 1.5 s after it shows (a long press's lift isn't seen here).
    private func press() {
        tooltipRun += 1
        let run = tooltipRun
        tooltip = CGPoint(x: Self.target / 2, y: Self.target / 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + AndroidTooltip.hideAfter) { if run == tooltipRun { tooltip = nil } }
    }
}

/// Home's host for the tips' sheets (Android keeps them as Home's dialog): on Home itself, so a sheet stays open when its
/// tip goes (a recording starting, the charging view's rows changing) or the charging view is rebuilt.
struct EstimateTipSheetHost: ViewModifier {
    @EnvironmentObject private var model: AppModel

    func body(content: Content) -> some View {
        content.modifier(EstimateTipSheets(tips: model.estimateTips, hub: model.keepOn, charges: model.charges, model: model))
    }
}

private struct EstimateTipSheets: ViewModifier {
    @ObservedObject var tips: EstimateTips
    @ObservedObject var hub: KeepOnHub
    @ObservedObject var charges: ChargeRecordingController
    let model: AppModel
    @EnvironmentObject private var router: Router

    func body(content: Content) -> some View {
        content
            .sheet(item: $tips.sheet, onDismiss: finish) { which in
                switch which {
                case .keepOn:
                    KeepOnTipSheet(hours: hub.lockHours, turnOn: { hub.tipAnswered(turnOn: true) }, notNow: { hub.tipAnswered(turnOn: false) })
                case .record:
                    RecordTipSheet(charges: charges, close: { tips.after = $0; tips.sheet = nil })
                case let .charger(family, files, offered):
                    ChargerTipSheet(family: family, files: files, action: { chargerAction(family, files, offered) },
                                    close: { tips.after = $0; tips.sheet = nil })
                }
            }
    }

    /// DashboardScreen.chargerTipAction: the main button, as the sheet offered it when it opened. Nil closes the sheet
    /// (what went wrong said on Home, as Android's toast); words stay on it (why it can't record now).
    private func chargerAction(_ family: ChargeSessionStore.Charger, _ files: Bool, _ offered: Int64?) -> String? {
        let profile = model.activeScooter?.id.uuidString
        if files || tips.chargerFiles() {
            // Save this recording: the one offered, even if the run has lapsed since; never starts one.
            if !charges.fileAs(family, profile: profile, offered: files ? offered : nil) { model.rides.notify(L.chargerTipNotSaved) }
            return nil
        }
        if charges.recording { return nil }
        if let unavailable = charges.unavailable() { return unavailable }
        if !charges.start(charger: family) { model.rides.notify(charges.statusText) }
        return nil
    }

    /// After the sheet has gone: the charger question, the page, or the tip hidden for good (then gone with motion).
    private func finish() {
        guard let next = tips.after else { return }
        tips.after = nil
        next.follow(router: router, hide: tips.hide)
    }
}

/// The tip's words, short rung, symbol and identifier (HubText.estimateTip / estimateTipShort, ChargeEstimateTip.icon).
enum EstimateTipText {
    static func words(_ tip: ChargeEstimateTip.Tip) -> String {
        switch tip {
        case .keepOn: return L.keepOnTip
        case .noRecordings: return TextCatalog.string("hub_estimate_tip_record")
        case .otherCharger: return TextCatalog.string("hub_estimate_tip_charger")
        }
    }
    static func short(_ tip: ChargeEstimateTip.Tip) -> String {
        switch tip {
        case .keepOn: return L.keepOnTipShort
        case .noRecordings: return TextCatalog.string("hub_estimate_tip_record_short")
        case .otherCharger: return TextCatalog.string("hub_estimate_tip_charger_short")
        }
    }
    static func symbol(_ tip: ChargeEstimateTip.Tip) -> String {
        switch ChargeEstimateTip.icon(tip) {
        case "chart": return "chart.xyaxis.line"
        case "bolt": return "bolt"
        default: return "lock"
        }
    }
    static func identifier(_ tip: ChargeEstimateTip.Tip) -> String {
        switch tip {
        case .keepOn: return "keep-on-tip"
        case .noRecordings: return "estimate-tip-record"
        case .otherCharger: return "estimate-tip-charger"
        }
    }
}

/// The sheet's quiet Hide this tip (RecordTipSheet's and ChargerTipSheet's): muted words, no fill or outline, full width
/// and 48 pt to touch.
private struct HideTipButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(L.estimateTipHide)
                .font(VoltType.caption.font.weight(.medium))
                .foregroundStyle(VoltPalette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityIdentifier("estimate-tip-hide")
        .padding(.top, 6)
    }
}

/// A refusal said on the sheet itself (the iPhone has no toast): muted, announced to VoiceOver.
private struct TipSheetReason: View {
    let words: String?
    var body: some View {
        if let words {
            Text(words)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .accessibilityIdentifier("estimate-tip-reason")
        }
    }
}

/// RecordTipSheet: "Record your charges", the invite's intro and its points less the first (the buttons are its controls),
/// then Record this charge, Record charges automatically, Charge history & recordings, Not now and the quiet Hide this tip.
struct RecordTipSheet: View {
    @ObservedObject var charges: ChargeRecordingController
    /// Closes the sheet with what follows it (nil: nothing).
    let close: (EstimateTipAfter?) -> Void
    @State private var reason: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(L.recordTipTitle)
                    .font(VoltType.pageTitle.font)
                    .foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L.chargeInviteIntro)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                ForEach(Array(L.recordTipSteps.enumerated()), id: \.offset) { _, step in ChargeInvitePoint(text: step) }
                Button(L.recordThisCharge) { record() }
                    .buttonStyle(VoltPrimaryButtonStyle())
                    .accessibilityIdentifier("estimate-tip-record-action")
                    .padding(.top, 14)
                TipSheetReason(words: reason)
                AutoRecordRow(charges: charges, identifier: "estimate-tip-auto")
                    .padding(.top, 8)
                Button(L.chargeHistoryPageTitle) { close(.history) }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityIdentifier("estimate-tip-open")
                    .padding(.top, 8)
                Button(L.notNow) { close(nil) }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityIdentifier("estimate-tip-not-now")
                    .padding(.top, 8)
                HideTipButton { close(.hide(.noRecordings)) }
            }
            .padding(22)
            .padding(.top, 8)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .presentationDetents([.large])
        .accessibilityIdentifier("estimate-tip-record-sheet")
    }

    /// DashboardScreen.recordFromTip: closes for the charger question when a recording can start (or one already runs);
    /// otherwise says why and stays.
    private func record() {
        if charges.recording { close(nil); return }
        if let unavailable = charges.unavailable() {
            reason = unavailable
            UIAccessibility.post(notification: .announcement, argument: unavailable)
            return
        }
        close(.record)
    }
}

/// ChargerTipSheet: "Different charger?", why, then Record this charge as (or Save this recording as) the charger, Not now
/// and the quiet Hide this tip.
struct ChargerTipSheet: View {
    let family: ChargeSessionStore.Charger
    /// The button saves the running automatic recording rather than recording this charge.
    let files: Bool
    /// The button's work: nil closes the sheet, words say why nothing happened and keep it open.
    let action: () -> String?
    let close: (EstimateTipAfter?) -> Void
    @State private var reason: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(L.chargerTipTitle)
                    .font(VoltType.pageTitle.font)
                    .foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L.chargerTipText)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                Button(L.chargerTipAction(files: files, highSpeed: family == .highSpeed)) {
                    if let words = action() {
                        reason = words
                        UIAccessibility.post(notification: .announcement, argument: words)
                    } else {
                        close(nil)
                    }
                }
                .buttonStyle(VoltPrimaryButtonStyle())
                .accessibilityIdentifier("estimate-tip-charger-action")
                .padding(.top, 14)
                TipSheetReason(words: reason)
                Button(L.notNow) { close(nil) }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityIdentifier("estimate-tip-not-now")
                    .padding(.top, 8)
                HideTipButton { close(.hide(.otherCharger)) }
            }
            .padding(22)
            .padding(.top, 8)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("estimate-tip-charger-sheet")
    }
}

extension L {
    static var estimateTipHide: String { TextCatalog.string("hub_estimate_tip_hide") }
    static var recordTipTitle: String { TextCatalog.string("hub_estimate_tip_record_title") }
    /// HubText.recordTipSteps: the invite's points less its first, whose controls the sheet's buttons are.
    static var recordTipSteps: [String] { Array(chargeInviteSteps.dropFirst()) }
    static var chargerTipTitle: String { TextCatalog.string("hub_charger_tip_title") }
    static var chargerTipText: String { TextCatalog.string("hub_charger_tip_text") }
    static var chargerTipNotSaved: String { TextCatalog.string("hub_charger_tip_not_saved") }
    /// HubText.chargerTipAction: record this charge as the charger, or (files) save the running automatic recording as it.
    static func chargerTipAction(files: Bool, highSpeed: Bool) -> String {
        let charger = highSpeed ? chargerHighSpeed : chargerStock
        return TextCatalog.string(files ? "hub_charger_tip_file_as" : "hub_charger_tip_record_as", charger)
    }
}

/// KeepOnLine: "Lock duration 24 h while charging · back to 6 h after", or the short rung where the full one doesn't fit on
/// one line, wrapping between words where even that doesn't; never a broken word or smaller text.
struct KeepOnLine: View {
    let set: Int
    let back: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(L.keepOnLine(set, back)).fixedSize()
            line(L.keepOnLineShort(set, back)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.keepOnLine(set, back))
        .accessibilityIdentifier("home-keep-on-line")
    }

    private func line(_ words: String) -> some View {
        Text(words)
            .font(VoltType.caption.font.weight(.medium))
            .foregroundStyle(VoltPalette.muted)
            .multilineTextAlignment(.center)
            .lineLimit(3)
    }
}

/// KeepOnTipSheet: why, then Turn on (switches it on for this charge and every later one) and Not now. Either answer is
/// the suggestion's last; closing the sheet any other way leaves it unanswered for this charge.
struct KeepOnTipSheet: View {
    /// The scooter's lock duration now (6 or 12), 0 while unknown.
    let hours: Int
    let turnOn: () -> Void
    let notNow: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let lock = L.hoursShort(hours > 0 ? hours : KeepOnCharging.hours(1))
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L.keepOnTipTitle)
                    .font(VoltType.rowTitle.font.weight(.semibold))
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L.keepOnTipText(lock))
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L.keepOnTipTurnOn) { dismiss(); turnOn() }
                    .buttonStyle(VoltPrimaryButtonStyle())
                    .accessibilityIdentifier("keep-on-tip-turn-on")
                    .padding(.top, 6)
                Button(L.keepOnTipNotNow) { dismiss(); notNow() }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityIdentifier("keep-on-tip-not-now")
            }
            .padding(VoltMetrics.pageSide)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("keep-on-tip-sheet")
    }
}
