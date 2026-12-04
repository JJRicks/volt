// Keep the scooter on while charging on screen (KeepOnHub): the Battery & charging page's row with its switch
// (MainActivity.KeepOnRow, under the battery alerts in CHARGING), Home's quiet line while this charge's lock duration is
// raised (KeepOnLine) and its one-time suggestion with the sheet it opens (ChargeEstimateTip.Tip.KEEP_ON,
// KeepOnTipSheet).

import SwiftUI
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
            VoltCard(padding: 0) {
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
                    .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                    .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L.labelValueDetail(L.keepOnRow, hub.enabled ? L.on : L.off, L.keepOnRowDetail))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("keep-on-row")
                .sensoryFeedback(.selection, trigger: hub.enabled)
            }
            // A search result for the row lands here (Android's keep_on_charging_row tag).
            .searchAnchor(HubSearchTables.rowKeepOn)
        }
    }
}

/// Home's charging view, under its tiles: the line while Volt has raised this charge's lock duration, and the one-time
/// suggestion (which opens its sheet). Either comes and goes with motion.
struct KeepOnHomeLines: View {
    @ObservedObject var hub: KeepOnHub
    /// The charging view's time left (ScooterConnection.minutesLeft).
    let minutesLeft: Double?
    /// The charging view is shown (Home's visible copy; false for its hidden measuring copy): the suggestion counts as
    /// shown once it is also inside the page's scrolled viewport.
    let shown: Bool
    @State private var sheet = false
    /// The suggestion is inside the scroll view's visible bounds (at least half of it).
    @State private var inView = false

    var body: some View {
        let back = hub.backToHours
        let tip = showsTip()
        VStack(spacing: 0) {
            if let back { KeepOnLine(set: KeepOnCharging.hours(KeepOnCharging.raisedValue), back: back).transition(.opacity) }
            if tip {
                Button { sheet = true } label: {
                    // The narrow-label ladder: the full words where they fit, else the short ones.
                    ViewThatFits(in: .horizontal) {
                        tipLabel(L.keepOnTip).fixedSize()
                        tipLabel(L.keepOnTipShort).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L.keepOnTip)
                .accessibilityIdentifier("keep-on-tip")
                .padding(.top, 6)
                // Shown once it's really on screen, not when Home builds it below the fold (#753 r1 F07).
                .onGeometryChange(for: Bool.self) { proxy in
                    KeepOnHomeLines.onScreen(proxy.size, viewport: proxy.bounds(of: .scrollView))
                } action: { inView = $0 }
                .onChange(of: shown && inView, initial: true) { _, now in if now { hub.tipOnScreen() } }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: back)
        .animation(.easeInOut(duration: 0.25), value: tip)
        #if DEBUG
        .onAppear { if shown && KeepOnRenders.showsTip { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { sheet = true } } }
        #endif
        .sheet(isPresented: $sheet) {
            KeepOnTipSheet(hours: hub.lockHours, turnOn: { hub.tipAnswered(turnOn: true) }, notNow: { hub.tipAnswered(turnOn: false) })
        }
    }

    /// A view `size` big is on screen when at least half its height lies inside the scroll view's visible bounds
    /// (`viewport`, in the view's own space; nil outside a scroll view, where it is on screen as laid out).
    static func onScreen(_ size: CGSize, viewport: CGRect?) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }
        guard let viewport else { return true }
        let seen = CGRect(origin: .zero, size: size).intersection(viewport)
        return !seen.isNull && seen.width > 0 && seen.height * 2 >= size.height
    }

    /// ChargeEstimateTip.withKeepOn: the suggestion comes first (the iPhone shows no other estimate tip yet).
    private func showsTip() -> Bool {
        #if DEBUG
        if KeepOnRenders.showsTip { return true }
        #endif
        return ChargeEstimateTip.withKeepOn(nil, true, hub.suggested(minutesLeft: minutesLeft)) == .keepOn
    }

    private func tipLabel(_ words: String) -> some View {
        Label { Text(words) } icon: { Image(systemName: "lock") }
            .font(VoltType.caption.font.weight(.semibold))
            .foregroundStyle(VoltPalette.accentText)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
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
