// Help support your model's optional "Name your drive modes" step, ported from Volt's DriveModeStep.java: after
// "Which scooter is this?", on a connected scooter that reports a drive mode, the owner presses the scooter's own mode
// button and names each mode it reports. Volt sends nothing but its usual settings read (the session's status read
// every 1.5 s); it only watches the reported mode (DriveModeWatch: live, fresh and since any disconnection). Skip sends
// the report without the names; Done (or the scooter coming back to its first mode) asks "Look right?" first.
import SwiftUI
import VoltKit

struct DriveModeStepView: View {
    /// The survey when the owner confirms it, nil when they skip.
    let done: (DriveModeSurvey?) -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var survey = DriveModeSurvey()
    @State private var watch = DriveModeWatch()
    /// The last tick's view of the scooter: connected, and its live mode (nil when stale or unread).
    @State private var ready = false
    @State private var code: Int?
    @State private var lastRefreshMs: Int64 = .min
    @State private var lastNowMs: Int64 = 0
    @State private var confirming = false
    @State private var finished = false
    /// Bumped on every change to the survey (a class), so the screen redraws.
    @State private var version = 0
    private let tick = Timer.publish(every: Double(DriveModeWatch.tickMs) / 1000, on: .main, in: .common).autoconnect()

    private static let choices: [DriveModeSurvey.Label] = [.WALK, .ECO, .DRIVE, .SPORT]

    var body: some View {
        Group {
            if confirming { confirmScreen } else { askScreen }
        }
        .onAppear { follow() }
        .onReceive(tick) { _ in follow() }
        .voltSensoryFeedback(.success, trigger: survey.count) { old, new in new > old }
        .accessibilityIdentifier("drive-mode-step")
    }

    // MARK: asking

    private var askScreen: some View {
        _ = version // the survey is a class: its changes redraw through version
        let asking = survey.asking
        let live = code != nil && code == asking
        return VoltSheet(title: TextCatalog.string("controls_drive_mode_title"), roundClose: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text(TextCatalog.string("controls_drive_mode_intro")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
                liveCard(asking: asking, live: live)
                VStack(spacing: 10) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 10) {
                            ForEach(0..<2, id: \.self) { col in chip(DriveModeStepView.choices[row * 2 + col], live: live) }
                        }
                    }
                }
                .padding(.top, 12)
                Button { choose(.UNSURE) } label: {
                    Text(DriveModeSurvey.Label.UNSURE.label).font(VoltTypeSpec(.medium, 14, .subheadline).font)
                        .foregroundStyle(VoltPalette.accentText)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.voltRow).disabled(!live).opacity(live ? 1 : 0.5)
                .accessibilityIdentifier("drive-mode-unsure")
                if survey.count > 0 {
                    Text(TextCatalog.string("controls_drive_mode_named", survey.uiSummary)).font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                        .accessibilityIdentifier("drive-mode-named")
                }
            }
        } bottom: {
            pair(TextCatalog.string("controls_drive_mode_skip"), id: "drive-mode-skip", { close(nil) },
                 TextCatalog.string("common_done"), id: "drive-mode-done", enabled: survey.count > 0, confirm)
        }
    }

    /// The live card: the pulsing dot and what the scooter reports, then the question.
    private func liveCard(asking: Int?, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                // The dot pulses 1 ↔ 0.25 every 0.9 s (DriveModeStep's ObjectAnimator), still with Reduce Motion.
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
                    Circle().fill(VoltPalette.accent).frame(width: 9, height: 9)
                        .opacity(reduceMotion ? 1 : DriveModeStepView.pulse(phase))
                }
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
                Text(reported).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
            }
            Text(prompt(asking: asking, live: live)).font(VoltTypeSpec(.bold, 18, .title3).font).foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("drive-mode-prompt")
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.raised))
    }

    private var reported: String {
        if !ready { return TextCatalog.string("controls_drive_mode_disconnected") }
        guard let code else { return TextCatalog.string("controls_drive_mode_waiting") }
        return TextCatalog.string("controls_drive_mode_reported", String(code))
    }

    /// Naming waits for a live reading of the mode being asked about: never while disconnected or stale.
    private func prompt(asking: Int?, live: Bool) -> String {
        if !ready { return TextCatalog.string("controls_drive_mode_reconnect") }
        if asking != nil && !live { return TextCatalog.string("controls_drive_mode_reading") }
        if asking != nil { return TextCatalog.string(survey.count == 0 ? "controls_drive_mode_ask_first" : "controls_drive_mode_ask_next") }
        if survey.count == 0 { return TextCatalog.string("controls_drive_mode_connecting") }
        return TextCatalog.string("controls_drive_mode_press_next")
    }

    /// Ui.chip at 16 sp, 52 dp tall: a used name is ticked and filled, the others wait for a live mode.
    private func chip(_ label: DriveModeSurvey.Label, live: Bool) -> some View {
        let used = survey.used(label)
        return Button { choose(label) } label: {
            Text(used ? TextCatalog.string("controls_drive_mode_choice_used", label.text) : label.text)
                .font(VoltTypeSpec(used ? .semibold : .regular, 16, .body).font)
                .foregroundStyle(used ? Color.white : VoltPalette.text)
                .lineLimit(1).minimumScaleFactor(1)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(used ? VoltPalette.accent : VoltPalette.raised))
                .contentShape(Capsule())
        }
        .buttonStyle(.voltPill(onAccent: used))
        .disabled(!live || used)
        .opacity(live || used ? 1 : 0.5)
        .accessibilityAddTraits(used ? .isSelected : [])
        .accessibilityIdentifier("drive-mode-" + label.text.lowercased())
    }

    /// The dot's opacity through one 1.8 s cycle: 1 down to 0.25 and back, eased.
    static func pulse(_ phase: Double) -> Double { 0.625 + 0.375 * cos(phase * 2 * .pi) }

    // MARK: confirming

    /// "Eco → Drive → Sport · Look right?" before the names join the report.
    private var confirmScreen: some View {
        _ = version
        return VoltSheet(title: TextCatalog.string("controls_drive_mode_confirm_title"), roundClose: false) {
            VStack(alignment: .leading, spacing: 4) {
                Text(survey.uiSummary).font(VoltTypeSpec(.bold, 20, .title3).font).foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                    .accessibilityIdentifier("drive-mode-summary")
                Text(TextCatalog.string(survey.closed ? "controls_drive_mode_confirm_closed" : "controls_drive_mode_confirm_named"))
                    .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
            }
        } bottom: {
            pair(TextCatalog.string("controls_drive_mode_start_over"), id: "drive-mode-start-over", startOver,
                 TextCatalog.string("controls_drive_mode_looks_right"), id: "drive-mode-confirm", enabled: true) { close(survey) }
        }
    }

    /// Two buttons side by side, secondary then primary, each half the width; stacked when the words don't fit.
    private func pair(_ first: String, id firstID: String, _ firstAction: @escaping () -> Void,
                      _ second: String, id secondID: String, enabled: Bool, _ secondAction: @escaping () -> Void) -> some View {
        let a = Button(first, action: firstAction).buttonStyle(VoltSecondaryButtonStyle()).accessibilityIdentifier(firstID)
        let b = Button(second, action: secondAction).buttonStyle(VoltPrimaryButtonStyle()).disabled(!enabled).accessibilityIdentifier(secondID)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { a.fixedSize(horizontal: false, vertical: true); b.fixedSize(horizontal: false, vertical: true) }
            VStack(spacing: 10) { b; a }
        }
    }

    // MARK: following the scooter

    /// DriveModeStep.tick: pulls a fresh settings read now and then and asks when the mode changes.
    private func follow() {
        if finished || confirming { return }
        let c = model.connection
        let now = c?.sessionNowMs ?? lastNowMs
        lastNowMs = now
        if lastRefreshMs == .min || now - lastRefreshMs > DriveModeWatch.refreshMs {
            lastRefreshMs = now
            if c?.phase == .ready { c?.session?.readStatusNow() }
        }
        read(c, now)
        if let code { _ = survey.observe(code) }
        if survey.closed { confirm(); return }
        version += 1
    }

    private func read(_ c: ScooterConnection?, _ now: Int64) {
        ready = c?.phase == .ready
        code = watch.reading(ready: ready, metric: c?.session?.telemetry.metric("driving_mode"), nowMs: now)
    }

    /// An answer counts only for the mode the scooter is reporting right now, the one on screen.
    private func choose(_ label: DriveModeSurvey.Label) {
        let c = model.connection
        read(c, c?.sessionNowMs ?? lastNowMs)
        if let code, code == survey.asking { survey.name(label) }
        version += 1
    }

    private func confirm() {
        guard !finished, survey.count > 0 else { return }
        confirming = true
    }

    private func startOver() {
        survey = DriveModeSurvey()
        confirming = false
        version += 1
        follow()
    }

    private func close(_ result: DriveModeSurvey?) {
        guard !finished else { return }
        finished = true
        done(result)
    }
}
