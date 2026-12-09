// Maintenance's sheets (Android's MaintenanceScreen.detail, markDone, snooze, confirmDelete and edit), presented from
// the root as the Router's maintenanceSheet. Every change reads the document as it is when it is written (readings
// that arrived while a sheet was open count), as Android's change(x -> ...) does.

import SwiftUI
import VoltKit

struct MaintenanceSheetView: View {
    let which: MaintenanceSheet
    @EnvironmentObject private var model: AppModel
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    var body: some View {
        NavigationStack {
            MaintenanceSheetBody(which: which, book: model.maintenance, scope: model.maintenanceScope, units: units,
                                 modelName: model.activeScooter?.modelName ?? "")
                .background(VoltPalette.background.ignoresSafeArea())
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L.close) { closeSheet() }
                    }
                }
        }
        .presentationDetents([.large])
    }

    @EnvironmentObject private var router: Router
    private func closeSheet() { router.maintenanceSheet = nil }
}

private struct MaintenanceSheetBody: View {
    let which: MaintenanceSheet
    @ObservedObject var book: MaintenanceBook
    let scope: String
    let units: String
    let modelName: String

    var body: some View {
        switch which {
        case .detail(let id): MaintenanceDetail(id: id, book: book, scope: scope, units: units)
        case .markDone(let id): MarkDoneSheet(id: id, book: book, scope: scope, units: units)
        case .snooze(let id): SnoozeSheet(id: id, book: book, scope: scope)
        case .delete(let id): DeleteSheet(id: id, book: book, scope: scope)
        case .edit(let id): ReminderForm(editing: id, task: nil, modelName: modelName, book: book, scope: scope, units: units)
        case .add(let task): ReminderForm(editing: nil, task: task, modelName: modelName, book: book, scope: scope, units: units)
        }
    }
}

/// A sheet's scrolling body: its title, an optional line under it, and its content.
struct MaintenanceSheetPage<Content: View>: View {
    let title: String
    var explanation: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(VoltType.pageTitle.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let explanation {
                    Text(explanation)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

/// The field labels in the sheets (Android's fieldLabel: a small muted heading).
struct MaintenanceFieldLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(VoltType.cardCaption.font.weight(.semibold))
            .foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }
}

/// Why a typed earlier odometer reading can't be used (Android's backdateError).
enum MaintenanceBackdate {
    static func error(_ kind: MaintenanceDistance.Backdate) -> String {
        switch kind {
        case .ahead: return L.maintenanceOdometerAhead
        case .beforeReset: return L.maintenanceOdometerBeforeReset
        case .noBaseline: return L.maintenanceNeverRead
        default: return L.maintenanceNumberInvalid
        }
    }

    /// Android's parse: a number in the app's language (its decimal mark and grouping); NaN when it isn't one, or is
    /// negative.
    static func parse(_ text: String, locale: Locale = AppSettingsState.displayLocale) -> Double {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let n = formatter(locale).number(from: t) else { return .nan }
        let v: Double = n.doubleValue
        return v.isFinite && v >= 0 ? v : .nan
    }

    /// A number for a field, in the locale `parse` reads it in (Android's editNumber in fieldLocale, #967): "310,7"
    /// where a comma is the decimal mark, so a prefilled distance reads back as itself, never as 3107.
    static func editNumber(_ value: Double, locale: Locale = AppSettingsState.displayLocale) -> String {
        MaintenanceView.editNumber(value, decimalSeparator: formatter(locale).decimalSeparator ?? ".")
    }

    private static func formatter(_ locale: Locale) -> NumberFormatter {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        return f
    }

    /// A date picked for an earlier day, at its noon in the phone's zone (Android's noon(y, m, d)).
    static func noon(_ date: Date) -> Int64 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        var noon = DateComponents()
        noon.year = parts.year; noon.month = parts.month; noon.day = parts.day; noon.hour = 12
        let at: Date = calendar.date(from: noon) ?? date
        return Int64((at.timeIntervalSince1970 * 1000).rounded(.down))
    }
}

// MARK: Detail

private struct MaintenanceDetail: View {
    let id: String
    @ObservedObject var book: MaintenanceBook
    let scope: String
    let units: String
    @EnvironmentObject private var router: Router

    var body: some View {
        if let s = book.load(scope), let r = s.find(id) {
            let now: Int64 = book.now()
            let status: MaintenancePolicy.Status = MaintenanceView.status(s, r, now, book.zone())
            MaintenanceSheetPage(title: MaintenanceView.name(r)) {
                HStack(spacing: 16) {
                    MaintenanceRing(status: status).frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(MaintenanceView.left(r, status, units, now, date: MaintenanceDates.text))
                            .font(VoltType.cardHeading.font.weight(.bold))
                            .foregroundStyle(VoltPalette.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(MaintenanceView.interval(r, units))
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.bottom, 6)
                SettingsGroup {
                    fact(L.maintenanceDetailInterval, MaintenanceView.interval(r, units))
                    Divider()
                    fact(L.maintenanceDetailFrom, MaintenanceDates.text(r.baseWall))
                    let due: String = dueText(s, r, status)
                    if !due.isEmpty { Divider(); fact(L.maintenanceDetailDue, due) }
                }
                if r.byDistance, s.distance.stale(now) {
                    MaintenanceNote(text: L.maintenanceStale(MaintenanceDates.text(s.distance.lastWall)))
                }
                actions(r, status)
                MaintenanceFieldLabel(text: L.maintenanceHistory)
                SettingsGroup {
                    let lines: [MaintenanceView.Line] = MaintenanceView.history(r).filter { !MaintenanceView.eventName($0.type).isEmpty }
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        if index > 0 { Divider() }
                        let value: String = line.kmSincePreviousDone.isNaN ? ""
                            : L.maintenanceEventAfter(MaintenanceView.distance(line.kmSincePreviousDone, units))
                        fact(L.maintenancePair(MaintenanceView.eventName(line.type), MaintenanceDates.text(line.wall)), value)
                    }
                }
                Button(role: .destructive) { router.maintenanceSheet = .delete(id) } label: {
                    Text(L.maintenanceDelete)
                        .font(VoltType.button.font)
                        .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
                }
                .buttonStyle(.bordered)
                .tint(VoltPalette.accent)
                .padding(.top, 12)
                .accessibilityIdentifier("maintenance_delete")
            }
        }
    }

    @ViewBuilder private func actions(_ r: MaintenancePolicy.Reminder, _ status: MaintenancePolicy.Status) -> some View {
        let snoozable: Bool = status.state == .due || status.state == .soon
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons(r, snoozable) }
            VStack(spacing: 8) { buttons(r, snoozable) }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func buttons(_ r: MaintenancePolicy.Reminder, _ snoozable: Bool) -> some View {
        MaintenanceAction(title: L.maintenanceMarkDone, symbol: "checkmark", primary: true, shortTitle: L.maintenanceMarkDoneShort, pill: true) {
            router.maintenanceSheet = .markDone(r.id)
        }
            .accessibilityIdentifier("maintenance_done")
        if snoozable {
            MaintenanceAction(title: L.maintenanceSnooze, symbol: "clock", primary: false, pill: true) { router.maintenanceSheet = .snooze(r.id) }
                .accessibilityIdentifier("maintenance_snooze")
        }
        MaintenanceAction(title: L.maintenanceEdit, symbol: "pencil", primary: false, pill: true) { router.maintenanceSheet = .edit(r.id) }
            .accessibilityIdentifier("maintenance_edit")
    }

    /// Android's dueText: the date, the odometer reading, or both.
    private func dueText(_ s: MaintenanceStore.Settings, _ r: MaintenancePolicy.Reminder, _ status: MaintenancePolicy.Status) -> String {
        let day: String = r.byTime ? MaintenanceDates.text(MaintenanceView.dueDate(r, book.zone())) : ""
        let at: Double = r.byDistance ? MaintenanceView.dueOdometer(s, status) : .nan
        let odometer: String = at.isNaN ? "" : L.maintenanceAtOdometer(MaintenanceView.odometer(at, units))
        if !day.isEmpty, !odometer.isEmpty { return L.maintenancePair(day, odometer) }
        return day.isEmpty ? odometer : day
    }

    /// Ui.settingRow: the label, and its value at the end (under it at the largest sizes).
    private func fact(_ label: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                Spacer(minLength: 8)
                Text(value).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted).multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(VoltType.body.font).foregroundStyle(VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                if !value.isEmpty {
                    Text(value).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// Android's Ring: the fraction used, around a circle.
struct MaintenanceRing: View {
    let status: MaintenancePolicy.Status
    var body: some View {
        let fraction: Double = status.fraction.isFinite ? max(0, min(1, status.fraction)) : 0
        ZStack {
            Circle().stroke(VoltPalette.track, lineWidth: 7)
            Circle().trim(from: 0, to: fraction)
                .stroke(MaintenanceProgress.color(status.state), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(4)
        .accessibilityHidden(true)
    }
}

// MARK: Mark done

/// Mark done's confirmation (Android's markDone sheet): "Done today at …" with Change for an earlier day and odometer.
private struct MarkDoneSheet: View {
    let id: String
    @ObservedObject var book: MaintenanceBook
    let scope: String
    let units: String
    @EnvironmentObject private var router: Router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var earlier = false
    @State private var day = Date()
    /// Android keeps "now" until a day is picked.
    @State private var picked = false
    @State private var odometer = ""
    @State private var error: String?

    var body: some View {
        if let s = book.load(scope), let r = s.find(id) {
            let offerOdometer: Bool = r.byDistance && s.distance.hasBaseline
            MaintenanceSheetPage(title: L.maintenanceMarkDone, explanation: MaintenanceView.name(r)) {
                if !earlier {
                    Text(s.distance.hasBaseline ? L.maintenanceDoneTodayAt(MaintenanceView.odometer(s.distance.lastRawKm, units))
                         : L.maintenanceDoneToday)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    MaintenancePill(title: L.maintenanceChange) { VoltMotion.animate(reduce: reduceMotion) { earlier = true } }
                        .accessibilityIdentifier("maintenance_change")
                } else {
                    MaintenanceFieldLabel(text: L.maintenanceDate)
                    DatePicker(L.maintenanceDate, selection: $day, in: ...Date(), displayedComponents: .date)
                        .labelsHidden()
                        .environment(\.locale, AppSettingsState.displayLocale)
                        .onChange(of: day) { picked = true }
                        .accessibilityIdentifier("maintenance_date")
                    if offerOdometer {
                        MaintenanceFieldLabel(text: L.maintenanceOdometerThen(MaintenanceView.unit(units)))
                        MaintenanceNumberField(text: $odometer, error: error, identifier: "maintenance_odometer",
                                               label: L.maintenanceOdometerThen(MaintenanceView.unit(units)))
                        Text(L.maintenanceOdometerThenNote)
                            .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                MaintenanceAction(title: L.maintenanceMarkDone, symbol: nil, primary: true) { confirm(offerOdometer) }
                    .padding(.top, 16)
                    .accessibilityIdentifier("maintenance_confirm")
            }
        }
    }

    private func confirm(_ offerOdometer: Bool) {
        var typedKm = Double.nan
        if earlier, offerOdometer, !odometer.isEmpty {
            let typed: Double = MaintenanceBackdate.parse(odometer)
            if typed.isNaN { error = L.maintenanceNumberInvalid; return }
            typedKm = MaintenanceView.toKm(typed, units)
        }
        let now: Int64 = book.now()
        let doneWall: Int64 = earlier && picked ? min(MaintenanceBackdate.noon(day), now) : now
        let atKm: Double = typedKm
        var refused: MaintenanceDistance.Backdate?
        let saved: Bool = book.change(scope) { x in
            guard let i = x.index(id) else { return }
            let at: MaintenanceDistance.AtRaw = MaintenanceView.baseline(x.distance, atKm)
            if at.kind != .ok { refused = at.kind; return }
            MaintenancePolicy.markDone(&x.reminders[i], doneWall: doneWall, accKmThen: at.accKm, nowWall: now)
        }
        if let refused { error = MaintenanceBackdate.error(refused); return }
        if saved { router.maintenanceSheet = nil }
    }
}

/// A number field with its error under it (Android's EditText with setError).
struct MaintenanceNumberField: View {
    @Binding var text: String
    let error: String?
    let identifier: String
    /// What VoiceOver says for the field: its visible label, which is a separate view above it.
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("", text: $text)
                .keyboardType(.decimalPad)
                .font(VoltType.body.font)
                .padding(.horizontal, 12).frame(minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(VoltPalette.surface))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(error == nil ? VoltPalette.outline : VoltPalette.accent, lineWidth: 1))
                .accessibilityIdentifier(identifier)
                .accessibilityLabel(label)
                .accessibilityValue(error.map { text.isEmpty ? $0 : text + ", " + $0 } ?? text)
            if let error {
                Text(error).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: Snooze and Delete

private struct SnoozeSheet: View {
    let id: String
    @ObservedObject var book: MaintenanceBook
    let scope: String
    @EnvironmentObject private var router: Router

    var body: some View {
        MaintenanceSheetPage(title: L.maintenanceSnooze, explanation: L.maintenanceSnoozeExplain) {
            ForEach(MaintenancePolicy.snoozeDays, id: \.self) { days in
                let label: String = days == MaintenanceView.week ? MaintenanceView.count(1, MaintenanceView.week)
                    : MaintenanceView.count(days, MaintenanceView.day)
                MaintenanceAction(title: label, symbol: nil, primary: false) { snooze(days) }
                    .accessibilityIdentifier("maintenance_snooze\(days)")
            }
        }
    }

    private func snooze(_ days: Int) {
        let now: Int64 = book.now()
        let zone: TimeZone = book.zone()
        let saved: Bool = book.change(scope) { x in
            guard let i = x.index(id) else { return }
            let acc: Double = x.distance.everRead ? x.distance.accumulatedKm : .nan
            _ = MaintenancePolicy.snooze(&x.reminders[i], days: days, nowWall: now, accKmNow: acc, zone: zone)
        }
        if saved { router.maintenanceSheet = nil }
    }
}

private struct DeleteSheet: View {
    let id: String
    @ObservedObject var book: MaintenanceBook
    let scope: String
    @EnvironmentObject private var router: Router

    var body: some View {
        if let r = book.load(scope)?.find(id) {
            MaintenanceSheetPage(title: L.maintenanceDeleteTitle(MaintenanceView.name(r)), explanation: L.maintenanceDeleteBody) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { buttons }
                    VStack(spacing: 10) { buttons }
                }
                .padding(.top, 8)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        MaintenanceAction(title: L.commonCancel, symbol: nil, primary: false) { router.maintenanceSheet = nil }
        MaintenanceAction(title: L.maintenanceDeleteAction, symbol: nil, primary: true) {
            let saved: Bool = book.change(scope) { x in x.reminders.removeAll { $0.id == id } }
            if saved { router.maintenanceSheet = nil }
        }
        .accessibilityIdentifier("maintenance_confirm")
    }
}
