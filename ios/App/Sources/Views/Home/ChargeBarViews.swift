// Clean's charge track with a mark the owner can drag (Android's ChargeBar as Clean's track, asTrack; the owner's request
// of 19 Nov 2026): the scooter's charge limit, or the charge alert's level (ChargeBarDrag decides which, and every rule
// it follows). Grabbing the mark and moving sideways thickens the track under the finger (about 150 ms, eased; at once
// with Reduce Motion), shows the steps a drag can land on and the value being chosen above the mark, and ticks once per
// step (a changed release confirms; a spring back or cancel is silent). The value is committed on the lift: a limit
// through the Charge limit control's own gates, caution and write (ScooterConnection.change), an alert level in the
// alert settings (ChargeAlertHub.set; in simulation it is held by the mark only). While a limit write is in flight the
// mark is dimmed and takes no drag; a refusal or a value the scooter doesn't keep puts it back, with the row's words.
//
// Every word comes from the control the bar stands for (Quick access's and the rows' refusals, the rows' failure chips,
// names and spoken notes). For VoiceOver it is one adjustable element ("Charge limit", "85%"), whose increment and
// decrement move one step and commit as a lift does.

import SwiftUI
import VoltKit

/// What the mark stands for now, read the way ChargeBar.update reads it (pure of the view, for tests).
struct ChargeBarFacts: Equatable {
    static let key = "charge_limit"
    var kind = ChargeBarDrag.NONE
    var allowed: [Int] = []
    /// The value the store or the scooter reports (the mark's resting place), or nil.
    var value: Int?
    var state = ChargeBarDrag.LimitState()
    var gate: ChargeBarDrag.Gate = .ok
    /// Why the limit can't move now, in its control's words (nil: it can, or the mark is the alert's).
    var blocked: String?
    /// The scooter has a charge limit write in flight (this bar's or another's).
    var otherPending = false
    /// An owner saw this model keep its old limit (ModelRegistry.unconfirmed): the mark is drawn hollow.
    var unconfirmed = false
    /// The Charge limit row's note for this scooter (its refusal or "Unconfirmed here"), or nil.
    var note: String?
    /// The row's latest failure words ("Rejected" / "Not confirmed"), for a write that didn't hold.
    var chip: String?
    /// The waiting write has gone a second unconfirmed (PendingControl): the label shows its spinner.
    var waiting = false
    /// The scooter stopped reporting the limit: the row (and the bar's spoken value) says "last known".
    var lastKnown = false
    var name = ""

    static func read(_ c: ScooterConnection?, alerts: ChargeAlertPolicy.Settings, alertsOffered: Bool, estimateLimit: Double?,
                     simulatedAlert: Int?) -> ChargeBarFacts {
        var f = ChargeBarFacts()
        guard let c, let s = c.session else { return f }
        let d = s.decision(key)
        let control = d.support == .knownEncoding && !d.experimental
        let row = c.controls.sections.lazy.flatMap(\.rows).first { $0.key == key }
        // The control's own reading wins (it is what a write changes); the charging estimate's target otherwise.
        let reported: Double? = row?.current.map(Double.init) ?? estimateLimit
        f.kind = ChargeBarDrag.kind(limitControl: control, limit: reported, alertsOffered: alertsOffered, alertOn: alerts.charge)
        if f.kind == ChargeBarDrag.LIMIT, let reported {
            var st = ChargeBarDrag.LimitState()
            st.service = true
            st.knownEncoding = d.support == .knownEncoding
            st.lab = d.experimental
            st.rule = [.regionRule, .firmwareUnknown, .firmwareOld, .fullPidNeeded].contains(d.reason)
            st.ready = c.phase == .ready
            st.busy = c.controls.busy
            st.fresh = row != nil && row?.lastKnown == false && row?.current != nil
            st.actual = row?.current
            st.available = d.available
            st.parkedOnly = d.parkedOnly
            st.choices = d.values
            f.state = st
            f.allowed = ChargeBarDrag.limitValues(st.choices)
            f.value = Int((reported + 0.5).rounded(.down))
            f.gate = ChargeBarDrag.limitGate(st, nil)
            f.blocked = message(f.gate, d)
            f.otherPending = row?.pending ?? false
            f.unconfirmed = ModelRegistry.unconfirmed(s.descriptor, key)
            f.note = row?.note
            f.chip = row?.chip
            f.waiting = row?.waiting ?? false
            f.lastKnown = row?.lastKnown == true
            f.name = row?.label ?? ""
        } else if f.kind == ChargeBarDrag.ALERT {
            f.allowed = ChargeBarDrag.steps(ChargeAlertPolicy.CHARGE_MIN, ChargeAlertPolicy.CHARGE_MAX, ChargeAlertPolicy.STEP)
            f.value = c.isSimulated ? simulatedAlert ?? alerts.chargeAt : alerts.chargeAt
            f.name = L.alertCharge
        }
        return f
    }

    /// ChargeBar.limitMessage: a gate in the words its control uses (Quick access's, the resolver's reason, the row's).
    static func message(_ gate: ChargeBarDrag.Gate, _ d: CapabilityResolver.Decision?) -> String? {
        switch gate {
        case .ok, .notOffered, .same: return nil
        case .unmapped, .lab, .rule, .gated:
            let reason = d?.reasonText ?? ""
            return reason.isEmpty ? nil : reason
        case .noService: return TextCatalog.string("main_quick_connect_first")
        case .notConnected: return TextCatalog.string("main_quick_connect_change")
        case .busy: return TextCatalog.string("main_quick_wait_change")
        case .notFresh: return TextCatalog.string("main_quick_no_fresh")
        case .parked: return ControlsText.stopToChange
        case .noChoices: return TextCatalog.string("main_edit_not_on_firmware")
        }
    }

    /// "85%" for a limit (through the catalog's percent: Turkish writes "%85"); the alert sheet's own words for an alert
    /// level ("80%", or "Full" at 100).
    func valueText(_ value: Int) -> String {
        kind == ChargeBarDrag.ALERT ? ChargeAlertPolicy.levelText(value) : ChargingText.percent(String(value))
    }
}

/// The bar's touch, mark and commit (ChargeBar's state), kept apart from drawing so tests drive it with numbers.
@MainActor
final class ChargeBarController: ObservableObject {
    /// The band around the track a touch must start in, and the grab target's half width round the mark (ChargeBar).
    static let bandAbove: Float = 30, bandBelow: Float = 18, grabHalf: Float = 28, slop: Float = 8

    @Published private(set) var facts = ChargeBarFacts()
    /// Where the mark is drawn, in percent (nil: no mark).
    @Published private(set) var drawn: Double?
    /// The finger holds the mark: the track thickens and the steps and the label show.
    @Published private(set) var held = false
    /// Haptics: a step under the finger, a changed release, a refused drag.
    @Published private(set) var ticks = 0
    @Published private(set) var confirms = 0
    @Published private(set) var rejects = 0
    /// The official app's caution before the limit's write, asked over Home (nil: none).
    @Published var asking: ControlAsk?
    private(set) var gesture = ChargeBarDrag.Gesture()
    private(set) var commit = ChargeBarDrag.Commit()
    /// In simulation an alert level dragged here is held by the mark only (the real alert settings are never written).
    private(set) var simulatedAlert: Int?
    private var said = false
    /// The touch being followed: its start point (each touch has its own), nil between touches.
    private var touchStart: SIMD2<Float>?
    weak var model: AppModel?
    /// Tests: the toast's words (Home's own message otherwise).
    var notify: ((String) -> Void)?

    var hasMark: Bool { facts.kind != ChargeBarDrag.NONE && drawn != nil && !facts.allowed.isEmpty }
    var pending: Bool { commit.pending || facts.otherPending }
    /// May the mark move now: a mark, nothing in flight, and (for the limit) every gate open.
    var live: Bool {
        guard hasMark, !pending else { return false }
        return facts.kind == ChargeBarDrag.ALERT || facts.gate == .ok
    }
    /// The value the mark stands for now: the dragged step while held, else the resting value.
    var current: Int {
        if gesture.phase == ChargeBarDrag.Gesture.DRAGGING { return gesture.value }
        return commit.shown ?? Int((drawn ?? 0).rounded())
    }

    /// What VoiceOver says for the bar: the value ("last known" when the scooter stopped reporting the limit, as the
    /// Controls row says it), then "confirming" while a write waits and the row's note, as the row speaks it (Android's
    /// ChargeBar → words.stateNote → MainActivity.rowStateNote: lower-cased in English, #1037 r1 F01).
    var spokenValue: String {
        let f = facts
        let limit = f.kind == ChargeBarDrag.LIMIT
        var value = f.valueText(current)
        // Last known first, as the Controls row says it, whatever write is pending elsewhere; only this bar's own write in
        // flight shows the value it asked for (#796 r2 F01).
        if limit && f.lastKnown && !commit.pending && !gesture.dragging { value = ControlsText.lastKnownValue(value) }
        let note = limit ? f.note.map(ControlsText.rowStateNote) : nil
        return value + ChargeBarDrag.spokenState(pending: pending, confirming: ControlsText.confirmingPart, note: note)
    }

    private func say(_ words: String?) {
        guard let words else { return }
        if let notify { notify(words) } else { model?.rides.notify(words) }
    }

    /// Each charging refresh (ChargeBar.update).
    func update(_ next: ChargeBarFacts) {
        if next.kind != facts.kind { reset() }
        if !(model?.connection?.isSimulated ?? false) { simulatedAlert = nil }
        facts = next
        // A bar rebuilt while its write is in flight (Home left and back): the value that write asked for is the one
        // confirming, not the old one (#844 r1 F04). The connection says the write's outcome; this only places the mark.
        if next.kind == ChargeBarDrag.LIMIT, !commit.pending, next.otherPending,
           let target = model?.connection?.announcedTarget(ChargeBarFacts.key) {
            commit.ask(target); commit.accepted()
        }
        // A drag on a limit that can't move any more (the scooter disconnected, a test began) ends; the mark returns, and
        // the rest of that touch is ignored, so it can't start again under the same finger (#796 r1).
        if gesture.phase == ChargeBarDrag.Gesture.DRAGGING && next.kind == ChargeBarDrag.LIMIT && next.gate != .ok { cancel() }
        if next.kind == ChargeBarDrag.LIMIT && commit.phase == ChargeBarDrag.Commit.IN_FLIGHT { resolve() }
        commit.report(next.value)
        if gesture.phase != ChargeBarDrag.Gesture.DRAGGING { settle() }
    }

    /// The write ended: the mark back to what the scooter says. Its failure is said by the connection when the change
    /// ends, wherever Volt is then (ScooterConnection.change's announce; #796 r2 F02/F03), not by this bar, which may be
    /// gone by then.
    private func resolve() {
        _ = commit.resolve(inFlight: facts.otherPending, actual: facts.state.actual)
    }

    private func settle() {
        drawn = (commit.shown ?? facts.value).map(Double.init)
    }

    /// Charging ended or the bar went away: any drag ends. A limit write in flight goes on; the connection says its
    /// failure when it ends (change's announce), and a bar built while it runs shows its value (announcedTarget).
    func reset() {
        _ = gesture.cancel(fingerDown: false)
        touchStart = nil
        held = false
        commit.refused()
        asking = nil
        drawn = nil
    }

    // MARK: touch (in the bar's points: the track runs from start to end at y = barY)

    /// The drag gesture's report: a touch that began at `startX, startY` is now at `x, y`. A new touch (another start)
    /// begins afresh whatever the last one left (a touch the system cancelled reports no end); a touch's grab is decided
    /// once, at its start.
    func touch(startX: Float, startY: Float, x: Float, y: Float, start: Float, end: Float, barY: Float, rtl: Bool) {
        let begun = SIMD2(startX, startY)
        if touchStart != begun {
            if gesture.active { cancel(fingerDown: false) }
            touchStart = begun
            guard down(startX, startY, start: start, end: end, barY: barY, rtl: rtl) else { return }
        }
        move(x, y, start: start, end: end, rtl: rtl)
    }

    /// The drag gesture ended with the finger's lift.
    func lifted() {
        touchStart = nil
        up()
    }

    /// The drag gesture went away without a lift (the system cancelled it: Notification Center, a call, an app switch):
    /// nothing commits, and the next touch starts fresh (Android's ACTION_CANCEL).
    func touchCancelled() {
        guard touchStart != nil || gesture.active else { return }
        touchStart = nil
        cancel(fingerDown: false)
    }

    /// The bar's width changed (the iPhone Duo folded or unfolded, the window turned): a drag in progress ends with
    /// nothing committed, as Android's gestures end on a fold, since the finger's place no longer means the value it
    /// meant. The rest of that touch is ignored until its lift; a new touch drags as ever.
    func widthChanged() {
        cancel(fingerDown: true)
    }

    /// A finger down: taken only in the band around the track and near the mark (no tap-to-jump).
    @discardableResult
    func down(_ x: Float, _ y: Float, start: Float, end: Float, barY: Float, rtl: Bool) -> Bool {
        said = false
        guard hasMark, let drawn else { return false }
        let markX = ChargeBarDrag.x(drawn, start, end, rtl: rtl)
        return gesture.down(x, y, markX: markX, barY: barY, above: Self.bandAbove, below: Self.bandBelow, halfWidth: Self.grabHalf,
                            live: live, value: Int(drawn.rounded()))
    }

    /// A move: sideways past the slop starts the drag (or refuses it once, in the control's words); up or down first
    /// lets the page keep the touch.
    func move(_ x: Float, _ y: Float, start: Float, end: Float, rtl: Bool) {
        let was = gesture.value
        let result = gesture.move(x, y, slop: Self.slop, start: start, end: end, rtl: rtl, allowed: facts.allowed)
        switch result {
        case ChargeBarDrag.Gesture.STARTED:
            held = true
            drawn = Double(gesture.value)
            if gesture.value != was { ticks += 1 }
        case ChargeBarDrag.Gesture.STEPPED:
            drawn = Double(gesture.value)
            ticks += 1
        case ChargeBarDrag.Gesture.REFUSED:
            refused()
        default: break
        }
    }

    /// The lift: a changed value is committed once; otherwise the mark goes back.
    func up() {
        let dragged = gesture.phase == ChargeBarDrag.Gesture.DRAGGING
        let value = gesture.up()
        held = false
        if let value { commitValue(value) } else if dragged { settle() }
    }

    /// A cancel: nothing commits, the mark goes back. With the finger still down (the limit stopped being writable,
    /// Volt left the foreground) the rest of that touch is ignored, as Android's cancelDrag does; its lift ends it.
    func cancel(fingerDown: Bool = true) {
        let was = gesture.cancel(fingerDown: fingerDown)
        held = false
        if was { settle() }
    }

    private func refused() {
        if said { return }
        said = true
        say(pending ? ChargeBarFacts.message(.busy, nil) : facts.blocked)
        rejects += 1
    }

    /// VoiceOver's increment and decrement: one step, committed as a lift is; a mark that can't move says why.
    func step(_ direction: Int) {
        guard hasMark else { return }
        if !live { said = false; refused(); return }
        let now = current, next = ChargeBarDrag.step(now, direction, facts.allowed)
        if next != now { commitValue(next) }
    }

    // MARK: commit

    /// A released value, once: the limit through its control, the alert level into its store.
    func commitValue(_ value: Int) {
        guard ChargeBarDrag.offered(value, facts.allowed) else { settle(); return }
        if facts.kind == ChargeBarDrag.ALERT {
            guard let model else { settle(); return }
            let hub = model.chargeAlerts
            // The alert sheet's own check: still offered here and the alert still on.
            let open = hub.settings.charge && hub.offered
            var saved = false
            if open && model.connection?.isSimulated == true { simulatedAlert = value; saved = true }
            else if open { saved = hub.set(hub.settings.charge(true, value)) }
            if saved { commit.report(value); confirms += 1 }
            settle()
            return
        }
        guard facts.kind == ChargeBarDrag.LIMIT, let c = model?.connection else { settle(); return }
        // The Charge limit control's gates for this value (an offered one, not the current), said in its words.
        let gate = ChargeBarDrag.limitGate(facts.state, value)
        if gate != .ok {
            say(ChargeBarFacts.message(gate, c.session?.decision(ChargeBarFacts.key)))
            settle()
            return
        }
        confirms += 1
        commit.ask(value)
        settle()
        if let caution = c.caution(ChargeBarFacts.key, value) {
            asking = ControlAsk(key: ChargeBarFacts.key, label: facts.name, value: value, caution: caution)
            return
        }
        sent(c.change(ChargeBarFacts.key, to: value, announce: true))
    }

    #if DEBUG
    /// Renders (-voltBarHold <percent>): the mark held at an allowed value, as a finger holds it mid-drag.
    func renderHold(_ value: Int) {
        guard hasMark, let v = ChargeBarDrag.snap(Double(value), facts.allowed) else { return }
        held = true
        drawn = Double(v)
    }
    #endif

    /// The caution answered: Continue sends, Cancel puts the mark back.
    func answered(_ go: Bool) {
        let ask = asking
        asking = nil
        guard commit.phase == ChargeBarDrag.Commit.ASKING else { return }
        guard go, let ask, let c = model?.connection else { commit.refused(); settle(); return }
        sent(c.change(ask.key, to: ask.value, announce: true))
    }

    private func sent(_ request: ChangeRequest) {
        switch request {
        case .sent:
            // In flight: the next refresh reads the row's wait and its readback (resolve); a failure is said app-wide when
            // the change ends, by the connection that sent it (change's announce; Android reports it from the controller).
            commit.accepted()
        default:
            say(ControlPanel.tapWords(request))
            commit.refused()
        }
        settle()
    }
}

/// Clean's charge track with the draggable mark, BAND points tall: the track's centre line sits bandAbove from its top,
/// so the press band reaches 30 pt above and 18 below it (ChargeBar), past the stage's foot.
struct ChargeBarTrack: View {
    static let band = CGFloat(ChargeBarController.bandAbove + ChargeBarController.bandBelow)
    static let floor = CGFloat(ChargeBarController.bandAbove)
    let level: Double?
    /// The hero's limit (the tick's place while no limit mark stands there) and the estimate's target.
    let limit: Double?
    let dark: Bool
    @EnvironmentObject private var model: AppModel
    @StateObject private var bar = ChargeBarController()
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// True while a drag gesture lives: its reset without onEnded is a cancel by the system.
    @GestureState private var touching = false
    @State private var width: CGFloat = 0
    @State private var labelSize: CGSize = .zero

    private var facts: ChargeBarFacts {
        let alerts = model.chargeAlerts
        return ChargeBarFacts.read(model.connection, alerts: alerts.settings, alertsOffered: alerts.offered, estimateLimit: limit,
                                   simulatedAlert: bar.simulatedAlert)
    }
    private var rtl: Bool { direction == .rightToLeft }
    private var start: CGFloat { min(CGFloat(ChargingFit.TRACK_END_DP), width / 2) }
    private var end: CGFloat { max(width - CGFloat(ChargingFit.TRACK_END_DP), width / 2) }

    var body: some View {
        let f = bar.facts
        let limitMark = f.kind == ChargeBarDrag.LIMIT && bar.hasMark
        ChargeTrackDrawing(level: level, tick: limitMark ? nil : limit, lift: bar.held ? 1 : 0, mark: bar.hasMark ? bar.drawn ?? 0 : -1,
                           steps: bar.held ? f.allowed : [], markColor: markColor, hollow: f.unconfirmed && !bar.pending, rtl: rtl, dark: dark)
            // Motion.STANDARD: the thickening over 150 ms, a spring back or new report over Motion.CHANGE_MS (220).
            .animation(reduceMotion ? nil : .timingCurve(0.2, 0, 0, 1, duration: 0.15), value: bar.held)
            .animation(reduceMotion || bar.held ? nil : .timingCurve(0.2, 0, 0, 1, duration: 0.22), value: bar.drawn)
            .overlay(alignment: .topLeading) { label }
            .contentShape(GrabArea(x: markX, half: CGFloat(ChargeBarController.grabHalf)))
            .gesture(drag)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onChange(of: width) { old, _ in if old > 0 { bar.widthChanged() } }
            .accessibilityElement()
            .accessibilityHidden(!bar.hasMark)
            .accessibilityLabel(f.name)
            .accessibilityValue(spokenValue)
            .accessibilityAdjustableAction { dir in bar.step(dir == .increment ? 1 : -1) }
            .voltSensoryFeedback(.selection, trigger: bar.ticks)
            .voltSensoryFeedback(.success, trigger: bar.confirms)
            .voltSensoryFeedback(.warning, trigger: bar.rejects)
            .alert(bar.asking?.label ?? "", isPresented: Binding(get: { bar.asking != nil }, set: { if !$0 { bar.answered(false) } }),
                   presenting: bar.asking, actions: { _ in
                       Button(L.cancel, role: .cancel) { bar.answered(false) }
                       Button(ControlsText.confirmContinue) { bar.answered(true) }
                   }, message: { a in Text(a.caution) })
            .onAppear {
                bar.model = model
                #if DEBUG
                let hold = UserDefaults.standard.integer(forKey: "voltBarHold")
                if hold > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { bar.renderHold(hold) } }
                #endif
            }
            .onChange(of: facts, initial: true) { _, now in bar.update(now) }
            // A gesture gone without its end (onEnded runs first on a lift, so this finds the touch already over).
            .onChange(of: touching) { _, now in if !now { DispatchQueue.main.async { bar.touchCancelled() } } }
            // Volt leaving the foreground ends a drag (Android's focus loss).
            .onChange(of: scenePhase) { _, phase in if phase != .active { bar.cancel(fingerDown: true) } }
            .onDisappear { bar.reset() }
    }

    private var markColor: Color {
        bar.pending ? VoltPalette.text.opacity(120.0 / 255) : bar.facts.blocked != nil ? VoltPalette.muted : VoltPalette.text
    }

    private var markX: CGFloat? {
        guard bar.hasMark, let drawn = bar.drawn, width > 0 else { return nil }
        return CGFloat(ChargeBarDrag.x(drawn, Float(start), Float(end), rtl: rtl))
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: CGFloat(ChargeBarController.slop), coordinateSpace: .local)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { g in
                bar.touch(startX: Float(g.startLocation.x), startY: Float(g.startLocation.y), x: Float(g.location.x),
                          y: Float(g.location.y), start: Float(start), end: Float(end), barY: Float(Self.floor), rtl: rtl)
            }
            .onEnded { _ in bar.lifted() }
    }

    /// The value being chosen, in a small pill above the mark: while held, and while a write waits (with its spinner).
    @ViewBuilder private var label: some View {
        let shown = ChargeBarDrag.labelShown(bar.held ? 1 : 0, pending: bar.pending, focused: false)
        if shown > 0, let x = markX {
            let f = bar.facts
            // Where the mark stands (the step under the finger while held).
            let value = f.valueText(bar.held ? Int((bar.drawn ?? 0).rounded()) : bar.current)
            let text = f.kind == ChargeBarDrag.LIMIT ? ControlsText.joinNote(value, note: f.note) ?? value : value
            HStack(spacing: 6) {
                if bar.pending && f.waiting { ProgressView().controlSize(.mini).tint(VoltPalette.accent) }
                Text(text).font(VoltType.barLabel.font).foregroundStyle(VoltPalette.text).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(VoltPalette.surface.opacity(235.0 / 255)))
            .overlay(Capsule().stroke(VoltPalette.outline, lineWidth: 1))
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { labelSize = $0 }
            // Above the mark (6 pt over its top), kept inside the bar's width.
            .position(x: min(max(x, labelSize.width / 2), max(labelSize.width / 2, width - labelSize.width / 2)),
                      y: Self.floor - (bar.held ? 13 : 7) - 6 - labelSize.height / 2)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
    }

    /// The row's spoken value: the value, then "confirming" while a write waits and the row's note.
    private var spokenValue: String { bar.spokenValue }
}

extension VoltType {
    /// The bar's value pill (ChargeBar: 13 sp semibold).
    static let barLabel = VoltTypeSpec(.semibold, 13, .footnote)
}

/// Where a touch is taken: the band's height round the mark's grab target (none without a mark).
private struct GrabArea: Shape {
    let x: CGFloat?
    let half: CGFloat
    func path(in rect: CGRect) -> Path {
        guard let x else { return Path() }
        return Path(CGRect(x: x - half, y: rect.minY, width: 2 * half, height: rect.height))
    }
}

/// The track as ChargeTrack.draw draws it, thickening as the mark is held, with the steps and the mark.
private struct ChargeTrackDrawing: View, Animatable {
    let level: Double?
    let tick: Double?
    var lift: CGFloat
    /// The mark's percent, or -1 for none.
    var mark: Double
    let steps: [Int]
    let markColor: Color
    let hollow: Bool
    let rtl: Bool
    let dark: Bool

    var animatableData: AnimatablePair<CGFloat, Double> {
        get { AnimatablePair(lift, mark) }
        set { lift = newValue.first; mark = newValue.second }
    }

    var body: some View {
        Canvas { ctx, size in
            let inset = min(CGFloat(ChargingFit.TRACK_END_DP), size.width / 2)
            let w = size.width - 2 * inset, rest = CGFloat(ChargingFit.TRACK_DP)
            let thick = rest + (max(rest, 10) - rest) * lift, reach = CGFloat(ChargingFit.TICK_DP)
            let floor = ChargeBarTrack.floor, top = floor - thick / 2, r = thick / 2
            var track = ctx
            if rtl { track.translateBy(x: size.width, y: 0); track.scaleBy(x: -1, y: 1) }
            track.translateBy(x: inset, y: 0)
            track.fill(Path(roundedRect: CGRect(x: 0, y: top, width: w, height: thick), cornerRadius: r), with: .color(VoltPalette.raised))
            let fill = ChargeTrackShape.fillEnd(Float(w), Float(thick), level ?? .nan)
            if !fill.isNaN {
                track.fill(Path(roundedRect: CGRect(x: 0, y: top, width: CGFloat(fill), height: thick), cornerRadius: r), with: .color(VoltPalette.accent))
            }
            let tx = ChargeTrackShape.tickAt(Float(w), tick ?? .nan)
            if !tx.isNaN {
                let span = ChargeTrackShape.tickSpan(Float(top), Float(thick), Float(reach), Float(reach))
                track.fill(Path(CGRect(x: CGFloat(tx) - 1, y: CGFloat(span[0]), width: 2, height: CGFloat(span[1] - span[0]))),
                           with: .color(Color.white.opacity(dark ? 220.0 / 255 : 1)))
            }
            guard mark >= 0 else { return }
            func x(_ p: Double) -> CGFloat { CGFloat(ChargeBarDrag.x(p, Float(inset), Float(size.width - inset), rtl: rtl)) }
            if lift > 0 {
                // The steps a drag can land on.
                let dot = max(1, thick * 0.16)
                for v in steps {
                    ctx.fill(Path(ellipseIn: CGRect(x: x(Double(v)) - dot, y: floor - dot, width: 2 * dot, height: 2 * dot)),
                             with: .color(VoltPalette.text.opacity(Double(120 * lift) / 255)))
                }
            }
            let mw = 4 + 2 * lift, mh = 14 + 12 * lift, mx = x(mark)
            var box = CGRect(x: mx - mw / 2, y: floor - mh / 2, width: mw, height: mh)
            if hollow {
                // "Unconfirmed here": the mark is drawn hollow.
                box = box.insetBy(dx: 0.75, dy: 0.75)
                ctx.stroke(Path(roundedRect: box, cornerRadius: mw / 2), with: .color(markColor), lineWidth: 1.5)
            } else {
                ctx.fill(Path(roundedRect: box, cornerRadius: mw / 2), with: .color(markColor))
            }
        }
        .frame(height: ChargeBarTrack.band)
    }
}
