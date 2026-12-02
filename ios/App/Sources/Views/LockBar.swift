// The dashboard's lock bar, as Android's Home: a rounded bar with the state word and a round knob (locked: the knob at
// the end; unlocked: at the start), "a full-width bar you tap anywhere on, or slide, to lock and unlock" (Android's
// makeDashboardLock), and, while there's no live lock state, Android's "Lock state unknown" row with Connect. A tap and a
// slide make the same request (LockBarGesture → ScooterConnection.lock), so the gate decides (its refusal shows in
// Android's words under the bar) and the readback confirms; the knob glides to the side asked for (180 ms, Android's
// settle) and spins there while the change waits, and nothing else can be asked meanwhile. VoiceOver: a double-tap,
// or the Lock / Unlock custom action.

import SwiftUI
import VoltKit

struct LockBarView: View {
    let bar: ControlPanel.LockBar
    /// Connect, shown with an unknown or last-known state when the connection is idle or stopped; nil hides it.
    let connect: (() -> Void)?
    /// The Connect button's words (Allow Bluetooth while the permission is missing, as Android's Allow Nearby devices).
    var connectTitle: String = L.connect
    let toggle: (_ lock: Bool) -> Void
    /// Android's Cancel in the same place while connecting (MainActivity.updateConnectionAction: busy); nil hides it.
    var cancel: (() -> Void)? = nil
    @ScaledMetric(relativeTo: .title3) private var scaledKnob: CGFloat = 52
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @State private var taps = 0
    @State private var ticks = 0
    /// The knob while a finger drags it (0 unlocked … 1 locked); nil at rest.
    /// This gesture's drag (LockDrag): reset at its end and on a cancel, with Android's 180 ms settle back to the side
    /// shown, so nothing carries over to the next gesture.
    @GestureState(resetTransaction: Transaction(animation: .timingCurve(0.2, 0, 0, 1, duration: 0.18)))
    private var drag = LockDrag()
    private var dragPosition: Float? { drag.position }
    @State private var settlingUntil: Date?
    /// The knob grows with the text, up to a size that leaves the word room on one line.
    private var knob: CGFloat { min(scaledKnob, 68) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if bar.live || bar.pending { liveBar } else { offline }
            if let note = bar.note {
                Text(note)
                    .font(Saira.font(.semibold, 15, relativeTo: .subheadline))
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        // iOS's haptics: a tap as the request goes, success on the readback, a warning for a refusal or a doubt.
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .sensoryFeedback(.selection, trigger: ticks)
        .sensoryFeedback(.success, trigger: bar.confirmations)
        .sensoryFeedback(.warning, trigger: bar.note) { _, note in note != nil }
    }

    /// Android's Home lock: tap anywhere, or slide. The knob follows the finger once it moves sideways; letting go past
    /// the bar's middle on the other side asks for the change (LockSliderGeometry.releaseLocks), anywhere else it snaps
    /// back (180 ms, Android's curve). A touch that starts while the knob is still settling does nothing, as Android
    /// ignores touches while the switch is changing.
    private var liveBar: some View {
        GeometryReader { proxy in
            let width = Float(proxy.size.width)
            let geometry = LockSliderGeometry(width: width, height: Float(proxy.size.height), maximumDiameter: Float(knob + 12), inset: 6)
            let position = dragPosition ?? restingPosition
            ZStack(alignment: .leading) {
                Capsule().fill(trackFill)
                Capsule().strokeBorder(bar.state == .unlocked && !bar.pending ? VoltPalette.accent.opacity(0.45) : VoltPalette.outline,
                                       lineWidth: 1)
                stateWord(geometry: geometry, width: CGFloat(width))
                knobView
                    .frame(width: CGFloat(geometry.radius * 2), height: CGFloat(geometry.radius * 2))
                    .position(x: CGFloat(geometry.centerFor(position)), y: proxy.size.height / 2)
            }
            .contentShape(Capsule())
            .gesture(slide(geometry: geometry, width: width))
            .onTapGesture { tapped() }
            // A haptic tick as a slide crosses the middle, as Android's.
            .onChange(of: drag.position.map { $0 > 0.5 }) { old, new in if old != nil, new != nil, old != new { ticks += 1 } }
        }
        .frame(height: knob + 12)
        // VoiceOver: a button whose label is the state and whose hint is the action (Lock / Unlock), as TalkBack's
        // double-tap does performClick; the custom actions stay. While a change waits: the state and Updating only.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bar.accessibilityLabel)
        .accessibilityValue(bar.pending ? ControlsText.updatingAccessibility : "")
        .accessibilityHint(bar.accessibilityHint ?? "")
        .accessibilityAddTraits(bar.target != nil ? .isButton : [])
        .modifier(LockActions(target: bar.target, tap: tapped, request: request))
    }

    /// Where the knob rests: the confirmed side, or the side a waiting change asked for.
    private var restingPosition: Float {
        if let waiting = bar.pendingLocks { return waiting ? 1 : 0 }
        return bar.state == .unlocked ? 0 : 1
    }

    private var trackFill: some ShapeStyle {
        bar.state == .unlocked && !bar.pending
            ? AnyShapeStyle(LinearGradient(colors: [VoltPalette.accent.opacity(0.32), VoltPalette.accent.opacity(0.08)],
                                           startPoint: .leading, endPoint: .trailing))
            : AnyShapeStyle(VoltPalette.surface)
    }

    /// The state word between the knob's two ends, with the arrow the slide goes (left to unlock, right to lock).
    private func stateWord(geometry: LockSliderGeometry, width: CGFloat) -> some View {
        let diameter = CGFloat(geometry.diameter)
        let locked = restingPosition == 1
        return HStack(spacing: 6) {
            // One line, never broken mid-word: the word shrinks a little at the largest sizes instead.
            Text(bar.word)
                .font(Saira.font(.bold, 22, relativeTo: .title3))
                .foregroundStyle(bar.state == .unlocked && !bar.pending ? VoltPalette.accentText : VoltPalette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)
            if !bar.pending && dragPosition == nil && !typeSize.isAccessibilitySize {
                Image(systemName: locked ? "chevron.left" : "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        .padding(.leading, locked ? 18 : diameter + 4)
        .padding(.trailing, locked ? diameter + 4 : 18)
        .frame(width: width)
        .opacity(dragPosition == nil ? 1 : 0.5)
    }

    /// Android's LockControl.onTouchEvent: past the touch slop and more sideways than up or down, the gesture is a slide
    /// and the knob follows the finger; on release a slide asks for the side it ends on (LockBarGesture.dragEnd, judged
    /// from this gesture alone); a cancel or an interrupted drag settles back (the GestureState reset). Anything that
    /// isn't a slide asks for nothing here (a tap goes to tapped()).
    private func slide(geometry: LockSliderGeometry, width: Float) -> some Gesture {
        DragGesture(minimumDistance: CGFloat(LockDrag.touchSlop))
            .updating($drag) { value, state, _ in
                guard !settling else { return }
                state.move(dx: Float(value.translation.width), dy: Float(value.translation.height), x: Float(value.location.x),
                           geometry: geometry, bar: bar)
            }
            .onEnded { value in
                guard !settling else { return }
                let target = LockBarGesture.dragEnd(bar, dx: Float(value.translation.width), dy: Float(value.translation.height),
                                                    x: Float(value.location.x), width: width)
                if let target { settle { request(target) } }
            }
    }

    /// A tap anywhere asks for the other side (Android's performClick → apply(!shown)); the knob glides there.
    private func tapped() {
        guard !settling, let target = LockBarGesture.tap(bar) else { return }
        settle { request(target) }
    }

    /// Android's settle: the knob moves to the side shown over 180 ms; touches that start meanwhile are ignored.
    private func settle(_ change: () -> Void) {
        settlingUntil = Date().addingTimeInterval(0.18)
        withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.18)) { change() }
    }
    private var settling: Bool { settlingUntil.map { Date() < $0 } ?? false }

    private func request(_ target: Bool) {
        taps += 1
        toggle(target)
    }

    /// Android's LockThumbInk: locked, a white knob with a dark padlock (the text colour's knob with a light padlock on
    /// the light theme); unlocked, a red knob with a white open padlock; waiting, a spinner where the padlock was.
    private var knobView: some View {
        let locked = restingPosition == 1
        let fill: Color = locked ? (scheme == .dark ? .white : VoltPalette.text) : VoltPalette.accent
        let ink: Color = locked ? (scheme == .dark ? Color(white: 0.12) : VoltPalette.background) : .white
        return ZStack {
            Circle().fill(fill).shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            if bar.pending {
                ProgressView().tint(ink)
            } else {
                Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(ink)
            }
        }
        .accessibilityHidden(true)
    }

    private var offline: some View {
        VoltTile(padding: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    offlineIcon
                    offlineWord
                    Spacer(minLength: 0)
                    connectButton
                }
                VStack(alignment: .leading, spacing: 10) {
                    offlineWord
                    connectButton
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var offlineIcon: some View {
        Image(systemName: "lock")
            .font(.title3)
            .foregroundStyle(VoltPalette.muted)
            .frame(width: 48, height: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
            .accessibilityHidden(true)
    }

    private var offlineWord: some View {
        Text(bar.word)
            .font(Saira.font(.semibold, 18, relativeTo: .title3))
            .foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var connectButton: some View {
        if let cancel, connect == nil {
            // Android's busy style: raised with an outline, in the text colour.
            Button(action: cancel) {
                Text(L.cancel)
                    .font(Saira.font(.semibold, 18, relativeTo: .body))
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Capsule().fill(VoltPalette.raised))
                    .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
                    .foregroundStyle(VoltPalette.text)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(L.cancelConnection)
        } else if let connect {
            // The label ladder at the largest text sizes: the full words on one line, then the same words a line each
            // (never a break inside a word), then the short form; VoiceOver always reads the full words.
            ViewThatFits(in: .horizontal) {
                connectLabel(Text(connectTitle), action: connect)
                connectLabel(VStack(spacing: 0) { ForEach(Array(connectWords.enumerated()), id: \.offset) { Text($0.element) } },
                             lines: connectWords.count, action: connect)
                connectLabel(Text(L.shortConnectTitle(connectTitle)), action: connect)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(connectTitle)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { connect() }
        }
    }
}

extension LockBarView {
    fileprivate var connectWords: [String] { connectTitle.split(separator: " ").map(String.init) }

    fileprivate func connectLabel<Label: View>(_ label: Label, lines: Int = 1, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .font(Saira.font(.semibold, 18, relativeTo: .body))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18).padding(.vertical, 10)
                // One line: the pill. A word a line: a rounded card, so the pill doesn't swell into an oval.
                .background(RoundedRectangle(cornerRadius: lines > 1 ? 22 : 999, style: .continuous).fill(VoltPalette.accent))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}

/// The bar's VoiceOver actions, only while a tap may ask for something: the default (double-tap) and Lock / Unlock.
private struct LockActions: ViewModifier {
    let target: Bool?
    let tap: () -> Void
    let request: (Bool) -> Void

    func body(content: Content) -> some View {
        if let target {
            content
                .accessibilityAction { tap() }
                .accessibilityAction(named: target ? ControlsText.lockActionLock : ControlsText.lockActionUnlock) { request(target) }
        } else {
            content
        }
    }
}
