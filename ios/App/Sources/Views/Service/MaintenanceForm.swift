// The add and edit sheet (Android's MaintenanceScreen.edit): what to check (a name or one of the tasks), Distance,
// Time or Either, the distance in the rider's units, the time as days, weeks or months, Counting from (new reminders:
// now, or an earlier day and odometer reading), Notify me, and Save. The checks are Android's, in its order.

import SwiftUI
import VoltKit

struct ReminderForm: View {
    let editing: String?
    /// A manual's task (the page's Add on a manual row): its interval fills the form.
    let task: String?
    /// The active scooter's model, whose manual the task's interval comes from.
    let modelName: String
    @ObservedObject var book: MaintenanceBook
    let scope: String
    let units: String
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var model: AppModel

    @State private var loaded = false
    @State private var chosenTask = ""
    @State private var name = ""
    /// 0 Distance, 1 Time, 2 Either.
    @State private var mode = 0
    @State private var distance = ""
    /// The text the distance field was filled with, and the reminder's own distance behind it (Android's filledDistance,
    /// filledKm, #967): left as filled, Save keeps that distance unrounded. Nil once a shortcut sets the field.
    @State private var filledDistance: String?
    @State private var filledKm: Double?
    @State private var time = ""
    @State private var unit = MaintenanceView.week
    @State private var earlier = false
    @State private var day = Date()
    @State private var picked = false
    @State private var odometer = ""
    @State private var notify = true
    @State private var nameError: String?
    @State private var distanceError: String?
    @State private var timeError: String?
    @State private var odometerError: String?

    var body: some View {
        if let s = book.load(scope) {
            let existing: MaintenancePolicy.Reminder? = editing.flatMap { s.find($0) }
            if editing == nil || existing != nil {
                form(s, existing)
                    .onAppear { if !loaded { start(s, existing) } }
            }
        }
    }

    // MARK: The form

    @ViewBuilder private func form(_ s: MaintenanceStore.Settings, _ existing: MaintenancePolicy.Reminder?) -> some View {
        let note: MaintenanceView.DistanceNote = MaintenanceView.distanceNote(s.distance, existing, book.now())
        MaintenanceSheetPage(title: existing == nil ? L.maintenanceAddTitle : L.maintenanceEditTitle) {
            MaintenanceFieldLabel(text: L.maintenanceWhat)
            TextField(L.maintenanceNameHint, text: Binding(get: { name }, set: typed))
                .font(VoltType.body.font)
                .padding(.horizontal, 12).frame(minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(VoltPalette.surface))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(nameError == nil ? VoltPalette.outline : VoltPalette.accent, lineWidth: 1))
                .accessibilityIdentifier("maintenance_name")
            if let nameError { errorText(nameError) }
            MaintenanceChips(items: MaintenanceDefaults.tasks.map { ($0, MaintenanceView.taskName($0)) }, selected: chosenTask) { t in
                chosenTask = t
                name = MaintenanceView.taskName(t)
                nameError = nil
            }
            MaintenanceFieldLabel(text: L.maintenanceRemindAfter)
            MaintenanceChips(items: [("0", L.maintenanceByDistance), ("1", L.maintenanceByTime), ("2", L.maintenanceByEither)],
                             selected: String(mode)) { mode = Int($0) ?? 0 }
            if mode != 1, note != .none {
                caption(note == .stale ? L.maintenanceStale(MaintenanceDates.text(s.distance.lastWall)) : L.maintenanceDistanceNext)
            }
            if mode == 2 { caption(L.maintenanceEitherNote) }
            if mode != 1 { distanceBox(s) }
            if mode != 0 { timeBox }
            if existing == nil { fromBox(s) }
            // Switching Notify me on is the rider's tap that asks for notifications (once ever); the switch is saved as set
            // whatever the answer, and the off state shows beside it.
            SettingsToggleRow(title: L.maintenanceNotify, subtitle: L.maintenanceNotifyDetail,
                              isOn: Binding(get: { notify }, set: { notify = $0; if $0 { model.notices.askFromTap() } }))
                .padding(.horizontal, -VoltMetrics.groupCardPaddingHorizontal)
                .accessibilityIdentifier("maintenance_notify")
            if notify { NotificationsOffLine(notices: model.notices) }
            MaintenanceAction(title: L.maintenanceSave, symbol: nil, primary: true) { save(existing) }
                .padding(.top, 18)
                .accessibilityIdentifier("maintenance_save")
        }
        .voltAnimation(.default, value: mode)
        .voltAnimation(.default, value: earlier)
    }

    @ViewBuilder private func distanceBox(_ s: MaintenanceStore.Settings) -> some View {
        MaintenanceFieldLabel(text: L.maintenanceDistanceField(MaintenanceView.unit(units)))
        MaintenanceNumberField(text: $distance, error: distanceError, identifier: "maintenance_distance",
                               label: L.maintenanceDistanceField(MaintenanceView.unit(units)))
        let chips: [(String, String)] = MaintenanceView.distanceChips.map { v in
            (String(v), TextCatalog.string("fmt_quantity", ReminderForm.grouped(v), MaintenanceView.unit(units)))
        }
        // A shortcut is a change: its exact value is saved, even when its label equals the prefill.
        MaintenanceChips(items: chips, selected: "") { filledDistance = nil; distance = $0; distanceError = nil }
        if s.distance.bits == MaintenanceDistance.bits8 { caption(L.maintenanceWholeKm) }
    }

    @ViewBuilder private var timeBox: some View {
        MaintenanceFieldLabel(text: L.maintenanceTimeField)
        MaintenanceNumberField(text: $time, error: timeError, identifier: "maintenance_time", label: L.maintenanceTimeField)
        let units3: [(String, String)] = [(String(MaintenanceView.day), L.maintenanceUnitDays),
                                          (String(MaintenanceView.week), L.maintenanceUnitWeeks),
                                          (String(MaintenanceView.month), L.maintenanceUnitMonths)]
        MaintenanceChips(items: units3, selected: String(unit)) { unit = Int($0) ?? MaintenanceView.week }
        let shortcuts: [(String, String)] = MaintenanceView.timeChips.map { c in ("\(c.0)x\(c.1)", MaintenanceView.count(c.0, c.1)) }
        MaintenanceChips(items: shortcuts, selected: "") { key in
            let parts: [Int] = key.split(separator: "x").compactMap { Int($0) }
            guard parts.count == 2 else { return }
            time = String(parts[0]); unit = parts[1]; timeError = nil
        }
    }

    @ViewBuilder private func fromBox(_ s: MaintenanceStore.Settings) -> some View {
        MaintenanceFieldLabel(text: L.maintenanceCountingFrom)
        MaintenanceChips(items: [("now", L.maintenanceWhenNow), ("earlier", L.maintenanceWhenEarlier)],
                         selected: earlier ? "earlier" : "now") { choice in
            earlier = choice == "earlier"
            // Now counts from today: the date goes back to today too, so Earlier again shows the date it uses (#967).
            if !earlier { picked = false; day = Date() }
        }
        if earlier {
            MaintenanceFieldLabel(text: L.maintenanceDate)
            // Only the rider's own pick counts as picked: Now's reset to today never does.
            DatePicker(L.maintenanceDate, selection: Binding(get: { day }, set: { day = $0; picked = true }), in: ...Date(),
                       displayedComponents: .date)
                .labelsHidden()
                .environment(\.locale, AppSettingsState.displayLocale)
            if s.distance.hasBaseline {
                MaintenanceFieldLabel(text: L.maintenanceOdometerThen(MaintenanceView.unit(units)))
                MaintenanceNumberField(text: $odometer, error: odometerError, identifier: "maintenance_odometer",
                                       label: L.maintenanceOdometerThen(MaintenanceView.unit(units)))
                caption(L.maintenanceOdometerThenNote)
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func errorText(_ text: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText).fixedSize(horizontal: false, vertical: true)
    }

    /// Android's Fmt.groupedInteger(Locale.US, …) ("1,000"; "1.000" in German), as its chips show.
    static func grouped(_ value: Int) -> String { Fmt.groupedInteger(.us, Int64(value)) }

    /// The owner's own words: no suggested task any more (Android's TextWatcher). Cut at the name's most units.
    private func typed(_ text: String) {
        var cut: String = text
        while cut.utf16.count > MaintenancePolicy.maxName { cut.removeLast() }
        if cut != name { chosenTask = "" }
        name = cut
        nameError = nil
    }

    // MARK: Start and save

    private func start(_ s: MaintenanceStore.Settings, _ existing: MaintenancePolicy.Reminder?) {
        loaded = true
        let suggested: MaintenancePolicy.Reminder? = task.flatMap { t in
            MaintenanceDefaults.forModel(modelName).intervals.first { $0.task == t }.map { MaintenanceView.suggestion($0) }
        }
        let shown: MaintenancePolicy.Reminder? = existing ?? suggested
        chosenTask = existing?.task ?? task ?? ""
        notify = existing?.notify ?? true
        mode = shown == nil ? (s.distance.everRead ? 0 : 1) : !(shown!.byDistance) ? 1 : shown!.byTime ? 2 : 0
        guard let shown else { return }
        name = MaintenanceView.name(shown)
        // Filled in the locale Save parses it in; left as filled, Save keeps the reminder's own distance (no rounding).
        if let km = shown.km {
            distance = MaintenanceBackdate.editNumber(MaintenanceView.fromKm(km, units))
            filledDistance = distance
            filledKm = km
        }
        if shown.byTime {
            unit = shown.months > 0 ? MaintenanceView.month : shown.days % MaintenanceView.week == 0 ? MaintenanceView.week : MaintenanceView.day
            let count: Int = shown.months > 0 ? shown.months : unit == MaintenanceView.week ? shown.days / MaintenanceView.week : shown.days
            time = String(count)
        }
    }

    private func save(_ existing: MaintenancePolicy.Reminder?) {
        let typedName: String = name.trimmingCharacters(in: MaintenancePolicy.javaTrimmed)
        if chosenTask.isEmpty, typedName.isEmpty { nameError = L.maintenanceNameEmpty; return }
        var km: Double? = nil
        var days = 0, months = 0
        if mode != 1 {
            let inKm: Double = MaintenanceView.distanceKm(distance, filled: filledDistance, filledKm: filledKm, units: units,
                                                          parse: { MaintenanceBackdate.parse($0) })
            if inKm.isNaN || inKm <= 0 || inKm > MaintenancePolicy.maxKm { distanceError = L.maintenanceNumberInvalid; return }
            km = inKm
        }
        if mode != 0 {
            let value: Double = MaintenanceBackdate.parse(time)
            let count: Int = value.isNaN || value > 1e6 ? 0 : Int(value.rounded(.toNearestOrAwayFromZero))
            if unit == MaintenanceView.month { months = count } else { days = count * unit }
            if count <= 0 || months > MaintenancePolicy.maxMonths || days > MaintenancePolicy.maxDays { timeError = L.maintenanceNumberInvalid; return }
        }
        var typedKm = Double.nan
        if existing == nil, earlier, !odometer.isEmpty, book.load(scope)?.distance.hasBaseline == true {
            let raw: Double = MaintenanceBackdate.parse(odometer)
            if raw.isNaN { odometerError = L.maintenanceNumberInvalid; return }
            typedKm = MaintenanceView.toKm(raw, units)
        }
        let customName: String = chosenTask.isEmpty ? typedName : ""
        let now: Int64 = book.now()
        let base: Int64 = earlier && picked ? min(MaintenanceBackdate.noon(day), now) : now
        let taskNow: String = chosenTask, notifyOn: Bool = notify, atKm: Double = typedKm
        var refused: MaintenanceDistance.Backdate?
        var full = false
        let saved: Bool = book.change(scope) { x in
            if let existing {
                MaintenanceView.edit(&x, id: existing.id, task: taskNow, name: customName, km: km, days: days, months: months, notify: notifyOn)
            } else {
                // MaintenancePolicy.add refuses past the most reminders; the page refuses first, this catches the rest.
                let before: Int = x.reminders.count
                refused = MaintenanceView.add(&x, task: taskNow, name: customName, km: km, days: days, months: months,
                                              notify: notifyOn, baseWall: base, typedRawKm: atKm, nowWall: now)
                full = refused == nil && x.reminders.count == before
            }
        }
        if let refused { odometerError = MaintenanceBackdate.error(refused); return }
        if full { nameError = L.maintenanceFull(MaintenancePolicy.maxReminders); return }
        if saved { router.maintenanceSheet = nil }
    }
}

/// A wrapping row of chips, one of which may be chosen (Android's Flow of Ui.chip).
struct MaintenanceChips: View {
    let items: [(String, String)]
    let selected: String
    let pick: (String) -> Void

    /// Ui.chip (Ui.java:313-329, D6): 12.5 sp, regular (semibold when chosen), at least 36 × 48 dp, 14 × 6 dp inside.
    static let font = VoltTypeSpec(.regular, 12.5, .footnote)
    static let minHeight: CGFloat = 36, minWidth: CGFloat = 48, paddingH: CGFloat = 14, paddingV: CGFloat = 6
    /// MaintenanceScreen.Flow: 6 dp between chips, 8 dp above the row and 2 dp below.
    static let gap: CGFloat = 6, above: CGFloat = 8, below: CGFloat = 2

    var body: some View {
        MaintenanceFlow(spacing: Self.gap) {
            ForEach(items, id: \.0) { item in
                let on: Bool = item.0 == selected
                Button { pick(item.0) } label: {
                    // Ui.styleChip: chosen, solid accent with white semibold words; else the raised fill and the text
                    // colour; never an outline.
                    Text(item.1)
                        .font(on ? Self.font.weight(.semibold).font : Self.font.font)
                        .foregroundStyle(on ? Color.white : VoltPalette.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Self.paddingH).padding(.vertical, Self.paddingV)
                        .frame(minWidth: Self.minWidth, minHeight: Self.minHeight)
                        .background(Capsule().fill(on ? VoltPalette.accent : VoltPalette.raised))
                }
                // Ui.styleChip's ripple: the accent at 40/255 in the chip's capsule.
                .buttonStyle(VoltPressStyle(tint: VoltPress.discTint, shape: .capsule))
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("maintenance_chip_" + item.0)
            }
        }
        .padding(.top, Self.above)
        .padding(.bottom, Self.below)
    }
}

/// Lays its children out left to right, wrapping to a new line when the next doesn't fit (Android's Flow). A child
/// wider than the line gets the whole line.
struct MaintenanceFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width: CGFloat = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size: CGSize = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { y += line + spacing; x = 0; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX, y: CGFloat = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size: CGSize = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX, x + size.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
