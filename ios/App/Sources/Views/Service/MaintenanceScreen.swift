// Service › Maintenance reminders (Android's MaintenanceScreen): the switch, the odometer notes, Due now as cards with
// Mark done and Snooze, Coming up as rows with their progress, Add reminder, the manual's intervals with the page they
// come from, the history count and the disclaimer. A reminder's sheet, Mark done's confirmation, Snooze's choices,
// Delete's confirmation and the add and edit form are MaintenanceSheets.swift. The texts are VoltKit's MaintenanceView,
// as Android's are; the open sheet is the Router's (so a rebuilt page stack keeps it).

import SwiftUI
import VoltKit

/// Which maintenance sheet is open, and for which reminder.
enum MaintenanceSheet: Identifiable, Hashable {
    case detail(String), markDone(String), snooze(String), delete(String), edit(String)
    /// A new reminder, from a manual's task (its interval filled in) or empty.
    case add(String?)

    var id: String {
        switch self {
        case .detail(let r): return "detail-" + r
        case .markDone(let r): return "done-" + r
        case .snooze(let r): return "snooze-" + r
        case .delete(let r): return "delete-" + r
        case .edit(let r): return "edit-" + r
        case .add(let task): return "add-" + (task ?? "")
        }
    }
}

/// The date Android's pages show (DateFormat MEDIUM in the app's language).
enum MaintenanceDates {
    static func text(_ wall: Int64) -> String {
        let f = DateFormatter()
        f.locale = AppSettingsState.displayLocale
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: Date(timeIntervalSince1970: Double(wall) / 1000))
    }
}

struct MaintenanceScreenView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    var body: some View {
        MaintenancePage(book: model.maintenance, scope: model.maintenanceScope,
                        modelName: model.activeScooter?.modelName ?? "", units: units)
    }
}

struct MaintenancePage: View {
    @ObservedObject var book: MaintenanceBook
    let scope: String
    let modelName: String
    let units: String
    @EnvironmentObject private var router: Router
    /// Android's toast when a scooter already has the most reminders (MaintenanceScreen.edit, line 541).
    @State private var full = false
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VoltPage(title: L.maintenanceTitle, page: HubPages.serviceMaintenance) {
            if let s = book.load(scope) {
                content(s)
            } else {
                Text(TextCatalog.string("common_no_scooter"))
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        .alert(L.maintenanceFull(MaintenancePolicy.maxReminders), isPresented: $full) {
            Button(L.commonOk, role: .cancel) {}
        }
    }

    /// Add, from the button or a manual row: refused before the sheet opens at the most reminders, as Android does.
    private func openAdd(_ task: String?) {
        if (book.load(scope)?.reminders.count ?? 0) >= MaintenancePolicy.maxReminders { full = true; return }
        router.maintenanceSheet = .add(task)
    }

    @ViewBuilder private func content(_ s: MaintenanceStore.Settings) -> some View {
        let now: Int64 = book.now()
        let zone: TimeZone = book.zone()
        switchCard(s)
        if !s.on {
            caption(L.maintenanceOffExplain)
            caption(L.maintenanceDisclaimer)
        } else {
            let anyDistance: Bool = s.reminders.contains { $0.byDistance }
            if s.distance.resetWall > 0, anyDistance, !resetSeen(s) {
                let reset: Int64 = s.distance.resetWall
                MaintenanceNote(text: L.maintenanceReset) {
                    book.change(scope) { $0.extra.put(MaintenancePage.resetSeenKey, .long(reset)) }
                }
            }
            if anyDistance, s.distance.stale(now) {
                MaintenanceNote(text: L.maintenanceStale(MaintenanceDates.text(s.distance.lastWall)))
            }
            // A Notify me switch on (set here or restored) with notifications not on: Android's off state, whose Allow asks.
            if s.reminders.contains(where: { $0.notify }) { NotificationsOffLine(notices: model.notices) }
            let due: [MaintenancePolicy.Reminder] = MaintenanceView.dueNow(s, now, zone)
            let coming: [MaintenancePolicy.Reminder] = MaintenanceView.comingUp(s, now, zone)
            if !due.isEmpty {
                SettingsLabel(text: L.maintenanceDueNow)
                ForEach(due, id: \.id) { r in
                    DueCard(reminder: r, status: MaintenanceView.status(s, r, now, zone), units: units, now: now)
                }
            }
            SettingsLabel(text: L.maintenanceComingUp)
            SettingsGroup {
                if coming.isEmpty {
                    caption(L.maintenanceNone).padding(.vertical, 16).padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                }
                ForEach(Array(coming.enumerated()), id: \.element.id) { index, r in
                    if index > 0 { Divider().padding(.leading, VoltMetrics.groupCardPaddingHorizontal) }
                    ReminderRow(reminder: r, status: MaintenanceView.status(s, r, now, zone), units: units, now: now)
                }
            }
            addButton
            manual(s)
            SettingsLabel(text: L.maintenanceHistory)
            let done: Int = MaintenanceView.doneCount(s)
            caption(done == 0 ? L.maintenanceHistoryNone : L.maintenanceHistoryDone(done))
            caption(L.maintenanceDisclaimer)
        }
    }

    /// Android's extra key for the reset note's OK (the reset it last confirmed).
    static let resetSeenKey = "reset_seen"

    private func resetSeen(_ s: MaintenanceStore.Settings) -> Bool {
        guard let seen = s.extra[MaintenancePage.resetSeenKey] else { return false }
        switch seen {
        case .long(let v): return v == s.distance.resetWall
        case .double(let v): return Int64(exactly: v.rounded(.towardZero)) == s.distance.resetWall
        default: return false
        }
    }

    private func switchCard(_ s: MaintenanceStore.Settings) -> some View {
        SettingsGroup {
            SettingsToggleRow(title: L.maintenanceSwitch, subtitle: L.maintenanceSwitchDetail, isOn: Binding(
                get: { s.on },
                set: { on in book.change(scope) { $0.on = on } }))
                .accessibilityIdentifier("maintenance_switch")
        }
    }

    private var addButton: some View {
        Button { openAdd(nil) } label: {
            Text(L.maintenanceAdd)
                .font(VoltType.button.font)
                .foregroundStyle(VoltPalette.text)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 52)
                .padding(.horizontal, 16)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(VoltPalette.outline, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .padding(.top, 4)
        .accessibilityIdentifier("maintenance_add")
    }

    @ViewBuilder private func manual(_ s: MaintenanceStore.Settings) -> some View {
        let result: MaintenanceDefaults.Result = MaintenanceDefaults.forModel(modelName)
        SettingsLabel(text: modelName.isEmpty ? L.maintenanceManualTitleUnknown : L.maintenanceManualTitle(modelName))
        if result.kind != .listed {
            caption(result.kind == .unknownModel ? L.maintenanceManualUnknown : L.maintenanceManualNone)
        } else {
            caption(L.maintenanceManualListed)
            SettingsGroup {
                ForEach(Array(result.intervals.enumerated()), id: \.offset) { index, interval in
                    if index > 0 { Divider().padding(.leading, VoltMetrics.groupCardPaddingHorizontal) }
                    ManualRow(interval: interval, added: MaintenanceView.hasTask(s, interval.task), units: units, add: openAdd)
                }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(VoltType.caption.font)
            .foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

/// Android's orange note (the odometer went backwards, the odometer is old), with OK when it can be dismissed.
struct MaintenanceNote: View {
    let text: String
    var dismiss: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(text)
                .font(VoltType.cardCaption.font)
                .foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let dismiss {
                MaintenancePill(title: L.commonOk, run: dismiss)
                    .accessibilityIdentifier("maintenance_note_ok")
            }
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ServicePalette.orange.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ServicePalette.orange.opacity(0.35), lineWidth: 1))
    }
}

extension VoltType {
    /// MaintenanceScreen.badge: 10.5 sp semibold, 0.06 em apart.
    static let maintenanceBadge = VoltTypeSpec(.semibold, 10.5, .caption)
    /// MaintenanceScreen.pill and action: 12.5 sp bold.
    static let maintenancePill = VoltTypeSpec(.bold, 12.5, .subheadline)
}

/// A small capital badge (DUE, SOON, SNOOZED): MaintenanceScreen.badge, a full pill, 8 x 3 dp, the colour at 34/255.
struct MaintenanceBadge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(VoltType.maintenanceBadge.font)
            .tracking(0.06 * VoltType.maintenanceBadge.size)
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(34.0 / 255)))
            .fixedSize()
    }
}

/// MaintenanceScreen.pill: a small ghost pill (OK, Add): 40 dp tall at least, 56 wide, 14 dp sides, 12.5 sp bold, an
/// outline and no fill.
struct MaintenancePill: View {
    let title: String
    let run: () -> Void
    var body: some View {
        Button(action: run) {
            Text(title)
                .font(VoltType.maintenancePill.font)
                .foregroundStyle(VoltPalette.text)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minWidth: 56, minHeight: 40)
                .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.voltPill)
        .fixedSize()
    }
}

/// A due reminder: its name and DUE, what is left, how often, and Mark done and Snooze (MaintenanceScreen.dueCard).
private struct DueCard: View {
    let reminder: MaintenancePolicy.Reminder
    let status: MaintenancePolicy.Status
    let units: String
    let now: Int64
    @EnvironmentObject private var router: Router
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let head: AnyLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            head {
                Text(MaintenanceView.name(reminder))
                    .font(VoltType.cardHeading.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                MaintenanceBadge(text: L.maintenanceBadgeDue, color: VoltPalette.accent)
            }
            Text(MaintenanceView.left(reminder, status, units, now, date: MaintenanceDates.text))
                .font(VoltType.cardCaption.font)
                .foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            Text(MaintenanceView.interval(reminder, units))
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3).padding(.bottom, 8)
            let layout: AnyLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                MaintenanceAction(title: L.maintenanceMarkDone, symbol: "checkmark", primary: true, shortTitle: L.maintenanceMarkDoneShort,
                                  pill: true) {
                    router.maintenanceSheet = .markDone(reminder.id)
                }
                .accessibilityIdentifier("maintenance_done")
                MaintenanceAction(title: L.maintenanceSnooze, symbol: "clock", primary: false, pill: true) {
                    router.maintenanceSheet = .snooze(reminder.id)
                }
                .accessibilityIdentifier("maintenance_snooze")
            }
        }
        .padding(VoltMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.accent.opacity(0.11)))
        .overlay(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).strokeBorder(VoltPalette.accent.opacity(0.4), lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { router.maintenanceSheet = .detail(reminder.id) }
        .accessibilityIdentifier("maintenance_due_" + reminder.id)
    }
}

/// One full-width action: the primary is red, the other outlined. The label wraps; it never shrinks.
struct MaintenanceAction: View {
    let title: String
    let symbol: String?
    let primary: Bool
    /// Android's short label (Mark done's "Done"), used when the whole one doesn't fit on one line.
    var shortTitle: String? = nil
    /// MaintenanceScreen.action's form (Mark done, Snooze, Edit on the cards and a reminder's page): a full pill 44 dp
    /// tall at least, 12 dp sides, a 16 dp icon 6 dp before 12.5 sp bold words; the ghost one outlined with no fill.
    var pill = false
    let run: () -> Void

    var body: some View {
        Button(action: run) {
            ViewThatFits(in: .horizontal) {
                label(title).fixedSize()
                if let shortTitle { label(shortTitle).fixedSize() }
                label(shortTitle ?? title)
            }
            .accessibilityLabel(title)
            .font(pill ? VoltType.maintenancePill.font : VoltType.button.font)
            .foregroundStyle(primary ? Color.white : VoltPalette.text)
            .frame(maxWidth: .infinity, minHeight: pill ? 44 : VoltMetrics.buttonMinHeight)
            .padding(.horizontal, 12)
            .background(shape.fill(primary ? VoltPalette.accent : pill ? Color.clear : VoltPalette.surface))
            .overlay(shape.strokeBorder(primary ? Color.clear : VoltPalette.outline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: pill ? 999 : VoltMetrics.buttonRadius, style: pill ? .circular : .continuous)
    }
}

extension MaintenanceAction {
    fileprivate func label(_ text: String) -> some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).voltSymbol(pill ? 16 : 14, weight: .semibold).accessibilityHidden(true) }
            Text(text).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A coming-up reminder: its name with SOON or SNOOZED, the progress bar, how often and what is left
/// (MaintenanceScreen.reminderRow).
private struct ReminderRow: View {
    let reminder: MaintenancePolicy.Reminder
    let status: MaintenancePolicy.Status
    let units: String
    let now: Int64
    @EnvironmentObject private var router: Router
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button { router.maintenanceSheet = .detail(reminder.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                if typeSize.isAccessibilitySize {
                    // The largest sizes: the name gets the whole line, the badge and chevron the next.
                    name
                    HStack(spacing: 8) { badge; Spacer(minLength: 0); chevron }.padding(.top, 4)
                } else {
                    HStack(spacing: 8) { name; badge; chevron }
                }
                MaintenanceProgress(status: status).frame(height: 6).padding(.top, 8).padding(.bottom, 6)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) { interval; Spacer(minLength: 8); left }
                    VStack(alignment: .leading, spacing: 2) { interval; left }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if MaintenancePolicy.pending(reminder) {
                    Text(L.maintenanceDistanceNext)
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityIdentifier(reminder.id)
    }

    private var name: some View {
        Text(MaintenanceView.name(reminder))
            .font(VoltType.body.font)
            .foregroundStyle(VoltPalette.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var badge: some View {
        if status.state == .soon { MaintenanceBadge(text: L.maintenanceBadgeSoon, color: ServicePalette.orange) }
        if status.state == .snoozed { MaintenanceBadge(text: L.maintenanceBadgeSnoozed, color: VoltPalette.muted) }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .voltSymbol(13, weight: .semibold)
            .foregroundStyle(VoltPalette.muted)
            .accessibilityHidden(true)
    }

    private var interval: some View {
        Text(MaintenanceView.interval(reminder, units))
            .font(VoltType.caption.font)
            .foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var left: some View {
        Text(MaintenanceView.left(reminder, status, units, now, date: MaintenanceDates.text))
            .font(VoltType.caption.font)
            .foregroundStyle(status.state == .soon ? ServicePalette.orange : VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Android's Progress: a rounded track filled to the reminder's fraction (orange from Soon, red when due).
struct MaintenanceProgress: View {
    let status: MaintenancePolicy.Status
    var body: some View {
        GeometryReader { g in
            let fraction: Double = status.fraction.isFinite ? max(0, min(1, status.fraction)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(VoltPalette.track)
                Capsule().fill(MaintenanceProgress.color(status.state)).frame(width: g.size.width * fraction)
            }
        }
        .accessibilityHidden(true)
    }

    static func color(_ state: MaintenancePolicy.State) -> Color {
        switch state {
        case .due: return VoltPalette.accent
        case .soon: return ServicePalette.orange
        default: return VoltPalette.muted
        }
    }
}

/// One of the manual's intervals: the task, how often, what the manual prints and the page it comes from, with Add
/// (Added once a reminder has the task).
private struct ManualRow: View {
    let interval: MaintenanceDefaults.Interval
    let added: Bool
    let units: String
    let add: (String?) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            words.frame(maxWidth: .infinity, alignment: .leading)
            // MaintenanceScreen.pill; once added, 55% and not tappable.
            MaintenancePill(title: added ? L.maintenanceManualAdded : L.maintenanceManualAdd) { add(interval.task) }
            .disabled(added)
            .opacity(added ? 0.55 : 1)
            .accessibilityIdentifier("maintenance_manual_" + interval.task)
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 10)
    }

    private var words: some View {
        let suggested: MaintenancePolicy.Reminder = MaintenanceView.suggestion(interval)
        let spec: MaintenanceDefaults.Spec? = MaintenanceDefaults.spec(interval)
        let value: String = MaintenanceView.specValue(spec)
        return VStack(alignment: .leading, spacing: 2) {
            Text(MaintenanceView.taskName(interval.task)).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
            Text(MaintenanceView.interval(suggested, units)).font(VoltType.cardCaption.font).foregroundStyle(VoltPalette.text)
            if !value.isEmpty {
                Text(value).font(VoltType.cardCaption.font.weight(.semibold)).foregroundStyle(VoltPalette.text).padding(.top, 2)
            }
            if let spec {
                Text(MaintenanceView.instruction(spec.instruction)).font(VoltType.cardCaption.font).foregroundStyle(VoltPalette.muted)
            }
            Text(MaintenanceView.source(interval.source)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
