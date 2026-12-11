// The dashboard's lock bar, as Android's Home: a rounded bar with the state word and a round knob (locked: the knob at
// the end; unlocked: at the start), "a full-width bar you tap anywhere on, or slide, to lock and unlock" (Android's
// makeDashboardLock), and, while there's no live lock state, Android's "Lock state unknown" row with Connect. A tap and a
// slide make the same request (LockBarGesture → ScooterConnection.lock), so the gate decides (its refusal shows in
// Android's words under the bar) and the readback confirms; the knob glides to the side asked for (180 ms, Android's
// settle) and spins there while the change waits, and nothing else can be asked meanwhile. While it waits the bar says
// Updating… in the confirmed state's colours, never the asked side's word (LockWaitLook). VoiceOver: a double-tap, or the
// Lock / Unlock custom action.

import QuartzCore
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
    /// While connecting, the scooter's name for the offline row's "Connecting to <name>." ("" for none); nil otherwise.
    var connectingTo: String? = nil
    /// Clean Home's bar (MainActivity.LockControl's compact switch): its height, its 20 pt corners, the state word, the
    /// arrow beside the thumb and Android's padlock glyph (HomeLockBarFit, LockThumbInk).
    var compact = false
    /// The state word inside the full switch; Widgets' lock card (DashboardScreen "lock") shows it as its heading instead.
    var wordInside = true
    /// A fixed height for the switch (riding mode's 56 pt slot); nil: its own.
    var height: CGFloat? = nil
    /// The warning buzz when a note appears under the bar (a refusal or a doubt). Riding mode's bar plays none: riding mode
    /// buzzes its own reject for every refused tap, so one refusal buzzes once (Android's single Haptics.reject).
    var refusalWarning = true
    /// The note's line under the bar. Riding mode's switch has none (MainActivity.ridingLock: the switch alone); its notes
    /// float at the foot as Android's toasts (RidingModel.lockBarNote), so the stopped controls never move.
    var noteBelow = true
    /// Android's knob: the bar's 58 dp less 5 dp each side (MainActivity.java:2410).
    @ScaledMetric(relativeTo: .title3) private var scaledKnob: CGFloat = VoltMetrics.lockBarHeight - 2 * VoltMetrics.lockKnobInset
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    /// Off in Widgets' edit mode (the card's .disabled): no Cancel or Waiting words then, as Android's disabled switch.
    @Environment(\.isEnabled) private var isEnabled
    @State private var taps = 0
    @State private var ticks = 0
    /// The knob while a finger drags it (0 unlocked … 1 locked); nil at rest.
    /// This gesture's drag (LockDrag): reset at its end and on a cancel, with Android's 180 ms settle back to the side
    /// shown, so nothing carries over to the next gesture.
    @GestureState(resetTransaction: Transaction(animation: .timingCurve(0.2, 0, 0, 1, duration: 0.18)))
    private var drag = LockDrag()
    /// A finger is down on the bar as a drag (past the touch slop), slide or not; false again at its end or cancel.
    @GestureState private var touching = false
    /// This touch across a turn or a fold (LockSlideTouch): void from the turn to the finger's lift.
    @State private var touch = LockSlideTouch()
    /// The bar in the window, as last measured (its width is what a turn changes).
    @State private var barFrame: LockSlideTouch.Frame?
    /// The window (VoltWindowReader; zero where nothing measured it).
    @Environment(\.voltWindow) private var measuredWindow
    /// The knob's place while a finger slides it; nil at rest and once a turn has voided the touch (the knob goes back).
    private var dragPosition: Float? { touch.voided ? nil : drag.position }
    @State private var settleWindow = LockSettle()
    /// The speed trail behind the thumb (every switch, as Android's) (LockSliderTrail): its samples, and whether the bar redraws every frame
    /// for it (from a move until a little after the last one; never with Reduce Motion).
    @State private var trailBox = LockTrailBox()
    @State private var trailing = false
    @State private var trailToken = 0
    /// The knob grows with the text, up to a size that leaves the word room on one line.
    private var knob: CGFloat { min(scaledKnob, 68) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if bar.live || bar.pending { liveBar } else { offline }
            if noteBelow, let note = bar.note {
                Text(note)
                    .font(VoltType.caption.weight(.semibold).font)
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        // iOS's haptics: a tap as the request goes, success on the readback, a warning for a refusal or a doubt.
        .voltSensoryFeedback(.impact(weight: .medium), trigger: taps)
        .voltSensoryFeedback(.selection, trigger: ticks)
        .voltSensoryFeedback(.success, trigger: bar.confirmations)
        .voltSensoryFeedback(.warning, trigger: bar.note) { [refusalWarning] _, note in LockBarView.warns(note, refusalWarning: refusalWarning) }
    }

    /// Whether the full switch draws its speed trail: one that can be used (a side to ask for, or a change waiting) on an
    /// enabled card. Widgets' edit mode (the card's .disabled) draws none, as Android's disabled switch clears its trail
    /// (#1076 F01).
    static func fullTrailShown(enabled: Bool, target: Bool, pending: Bool) -> Bool { enabled && (target || pending) }

    /// Whether a note that appears under the bar plays the warning buzz.
    static func warns(_ note: String?, refusalWarning: Bool) -> Bool { refusalWarning && note != nil }

    /// Android's Home lock: tap anywhere, or slide. The knob follows the finger once it moves sideways; letting go past
    /// the bar's middle on the other side asks for the change (LockSliderGeometry.releaseLocks), anywhere else it snaps
    /// back (180 ms, Android's curve). A touch that starts while the knob is still settling does nothing, as Android
    /// ignores touches while the switch is changing.
    private var liveBar: some View {
        GeometryReader { proxy in
            let width = Float(proxy.size.width)
            let geometry = compact
                ? LockSliderGeometry(width: width, height: Float(proxy.size.height), maximumDiameter: HomeLockBarFit.maxDiameterDp,
                                     inset: HomeLockBarFit.insetDp)
                : LockSliderGeometry(width: width, height: Float(proxy.size.height), maximumDiameter: Float(knob + 2 * VoltMetrics.lockKnobInset),
                                     inset: Float(VoltMetrics.lockKnobInset))
            let position = dragPosition ?? restingPosition
            ZStack(alignment: .leading) {
                if compact {
                    // Redrawn each frame while the thumb moves and just after, so the trail behind it shrinks away.
                    TimelineView(.animation(paused: !trailing || reduceMotion)) { _ in
                        HomeLockDrawing(bar: bar, geometry: geometry, position: position, size: proxy.size, dragging: dragPosition != nil,
                                        resting: restingPosition, textScale: compactScale, trail: trailBox, motion: !reduceMotion)
                    }
                } else {
                    Capsule().fill(trackFill)
                    Capsule().strokeBorder(LockWaitLook.looksUnlocked(bar) ? VoltPalette.accent.opacity(0.45) : VoltPalette.outline,
                                           lineWidth: 1)
                    if wordInside { stateWord(geometry: geometry, width: CGFloat(width)) }
                    // The same speed trail behind the knob as Clean's bar (Android draws it on every switch; parity A13).
                    TimelineView(.animation(paused: !trailing || reduceMotion)) { _ in
                        FullLockThumb(geometry: geometry, position: position, size: proxy.size,
                                      available: LockBarView.fullTrailShown(enabled: isEnabled, target: bar.target != nil, pending: bar.pending),
                                      ink: knobFill, trail: trailBox, motion: !reduceMotion,
                                      knob: knobView(radius: CGFloat(geometry.radius)))
                    }
                }
            }
            // Reduce Motion: the knob is where it goes at once, the drag's settle back included (its resetTransaction).
            .transaction { if reduceMotion { $0.animation = nil } }
            .contentShape(RoundedRectangle(cornerRadius: compact ? min(20, proxy.size.height / 2) : proxy.size.height / 2))
            .gesture(slide(geometry: geometry, width: width))
            .onTapGesture { tapped() }
            // A haptic tick as a slide crosses the middle, as Android's.
            .onChange(of: dragPosition.map { $0 > 0.5 }) { old, new in if old != nil, new != nil, old != new { ticks += 1 } }
            // The thumb moves (a slide, or a settle to a new side): the trail's frames run until shortly after.
            .onChange(of: dragPosition) { (_: Float?, _: Float?) in wakeTrail() }
            .onChange(of: restingPosition) { (_: Float, _: Float) in wakeTrail() }
        }
        // A turn or a fold mid-slide: the finger's place no longer means the side it meant, so the slide ends with
        // nothing asked and the knob goes back, as #950 ends the charge bar's and the widgets' gestures. Seen here as
        // the bar's width or the window changing (LockSlideTouch decides; the bar's position alone never counts: riding
        // mode's burn-in drift moves it every second), and at each drag event and the lift as the scene's window size
        // or orientation differing from the slide's start (a half turn changes neither width).
        .onGeometryChange(for: LockSlideTouch.Frame.self) { proxy -> LockSlideTouch.Frame in
            LockSlideTouch.Frame(proxy.frame(in: .global))
        } action: { (frame: LockSlideTouch.Frame) in barFrame = frame }
        .onChange(of: barFrame) { (old: LockSlideTouch.Frame?, new: LockSlideTouch.Frame?) in
            guard let old, let new else { return }
            VoltMotion.animate(reduce: reduceMotion, .timingCurve(0.2, 0, 0, 1, duration: 0.18)) {
                touch.barChanged(from: old, to: new, touching: touching)
            }
        }
        .onChange(of: measuredWindow) { (_: CGSize, _: CGSize) in
            VoltMotion.animate(reduce: reduceMotion, .timingCurve(0.2, 0, 0, 1, duration: 0.18)) { touch.windowChanged(touching: touching) }
        }
        // The drag went away (lifted, or cancelled by the system with no end): the next touch starts fresh.
        .onChange(of: touching) { _, now in
            if !now { DispatchQueue.main.async { touch.gone() } }
        }
        .frame(height: height ?? (compact ? compactHeight : knob + 2 * VoltMetrics.lockKnobInset))
        // VoiceOver: a button whose label is the state and whose hint is the action (Lock / Unlock), as TalkBack's
        // double-tap does performClick; the custom actions stay. While a change waits: the state with what a double-tap
        // does then (take an unsent tap back, or wait for the scooter: LockBar.spokenLabel), and Updating as its value.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bar.spokenLabel(enabled: isEnabled))
        .accessibilityValue(bar.pending ? ControlsText.updatingAccessibility : "")
        .accessibilityHint(bar.accessibilityHint ?? "")
        .accessibilityAddTraits(bar.target != nil ? .isButton : [])
        .modifier(LockActions(target: bar.target, tap: tapped, request: request))
    }

    /// CleanHomeScreen.lockHeight: 64 pt grown with large text (Volt's size times the iPhone's), less its 10 pt gap.
    private var compactHeight: CGFloat { CGFloat(HomeLockBarFit.heightDp(scale: Float(compactScale))) }

    /// The trail's frames from now until 0.4 s after the thumb's last move (its 180 ms settle and 56 ms window inside).
    private func wakeTrail() {
        guard !reduceMotion else { return }
        trailing = true
        trailToken += 1
        let token = trailToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if token == trailToken { trailing = false } }
    }

    /// Android's text scale for the switch (Volt's text size times the system's): the iPhone's text size capped at
    /// Android's largest font scale, 2.0, so the bar and its word never grow past what Android's do.
    private var compactScale: CGFloat {
        let system: CGFloat = min(2, VoltPageColumn.systemScale(typeSize))
        return system * VoltTextScale.factor
    }

    /// Where the knob rests: the confirmed side, or the side a waiting change asked for.
    private var restingPosition: Float {
        if let waiting = bar.pendingLocks { return waiting ? 1 : 0 }
        return bar.state == .unlocked ? 0 : 1
    }

    /// The confirmed state's track, a waiting change's too (LockWaitLook): the unlocked gradient only for a confirmed unlocked.
    private var trackFill: some ShapeStyle {
        LockWaitLook.looksUnlocked(bar)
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
                .font(VoltType.lockWord.font)
                .foregroundStyle(LockWaitLook.looksUnlocked(bar) ? VoltPalette.unlockedWord : VoltPalette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)
            if !bar.pending && dragPosition == nil && !typeSize.isAccessibilitySize {
                Image(systemName: locked ? "chevron.left" : "chevron.right")
                    .voltSymbol(13, weight: .semibold)
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        .padding(.leading, locked ? VoltMetrics.lockLane : diameter + 4)
        .padding(.trailing, locked ? diameter + 4 : VoltMetrics.lockLane)
        .frame(width: width)
        .opacity(dragPosition == nil ? 1 : 0.5)
    }

    /// Android's LockControl.onTouchEvent: past the touch slop and more sideways than up or down, the gesture is a slide
    /// and the knob follows the finger; on release a slide asks for the side it ends on (LockBarGesture.dragEnd, judged
    /// from this gesture alone); a cancel or an interrupted drag settles back (the GestureState reset). Anything that
    /// isn't a slide asks for nothing here (a tap goes to tapped()), nor does a touch a turn has voided (LockSlideTouch).
    private func slide(geometry: LockSliderGeometry, width: Float) -> some Gesture {
        DragGesture(minimumDistance: CGFloat(LockDrag.touchSlop))
            .updating($touching) { _, down, _ in down = true }
            .updating($drag) { value, state, _ in
                guard !settling, touch.follows(in: .current()) else { return }
                state.move(dx: Float(value.translation.width), dy: Float(value.translation.height), x: Float(value.location.x),
                           geometry: geometry, bar: bar)
            }
            .onChanged { _ in
                VoltMotion.animate(reduce: reduceMotion, .timingCurve(0.2, 0, 0, 1, duration: 0.18)) { touch.dragged(in: .current()) }
            }
            .onEnded { value in
                let target = touch.lifted(bar, dx: Float(value.translation.width), dy: Float(value.translation.height),
                                          x: Float(value.location.x), width: width, in: .current())
                guard !settling, let target else { return }
                settle { request(target) }
            }
    }

    /// A tap anywhere asks for the other side (Android's performClick → apply(!shown)); the knob glides there.
    private func tapped() {
        guard !settling, let target = LockBarGesture.tap(bar) else { return }
        settle { request(target) }
    }

    /// Android's settle: the knob moves to the side shown over 180 ms (at once with Reduce Motion); touches that start
    /// meanwhile are ignored either way (LockSettle).
    private func settle(_ change: () -> Void) {
        settleWindow.begin()
        VoltMotion.animate(reduce: reduceMotion, .timingCurve(0.2, 0, 0, 1, duration: 0.18)) { change() }
    }
    private var settling: Bool { settleWindow.settling() }

    private func request(_ target: Bool) {
        taps += 1
        toggle(target)
    }

    /// Android's PendingSpinner on the thumb (MainActivity's lock slider: a ring half the thumb's radius, 2.5 dp strokes,
    /// the padlock's ink over a faint ring of it at alpha 60), in place of the padlock while a change waits.
    static func pendingSpinner(radius: CGFloat, ink: Color) -> some View {
        VoltSpinner(side: radius, ink: ink, track: ink.opacity(60.0 / 255.0), stroke: 2.5, inset: 1.25, sweep: 100)
    }

    /// Android's LockThumbInk: locked, a white knob with a dark padlock (the text colour's knob with a light padlock on
    /// the light theme); unlocked, a red knob with a white open padlock; waiting, a spinner where the padlock was, the
    /// knob on the asked side in the confirmed state's colours (LockWaitLook).
    /// The full switch's knob fill, which its trail's discs fade from.
    private var knobFill: Color {
        LockWaitLook.looksLocked(knobLocked: restingPosition == 1, bar: bar) ? (scheme == .dark ? .white : VoltPalette.text) : VoltPalette.accent
    }

    private func knobView(radius: CGFloat) -> some View {
        let locked = LockWaitLook.looksLocked(knobLocked: restingPosition == 1, bar: bar)
        let fill = knobFill
        let ink: Color = locked ? (scheme == .dark ? Color(white: 0.12) : VoltPalette.background) : .white
        return ZStack {
            Circle().fill(fill).shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            if bar.pending {
                LockBarView.pendingSpinner(radius: radius, ink: ink)
            } else {
                Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                    .voltSymbol(18, relativeTo: .title3, weight: .semibold)
                    .foregroundStyle(ink)
            }
        }
        .accessibilityHidden(true)
    }

    private var offline: some View {
        VoltTile(padding: VoltMetrics.cardPadding) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: VoltMetrics.rowIconGap) {
                    offlineIcon
                    offlineWord
                    Spacer(minLength: 0)
                    connectButton(stacked: false)
                }
                // Too narrow for one row (large text, a long label such as Allow Bluetooth): the button goes under the
                // words at the card's full width and its label wraps between words, never wider than the screen.
                VStack(alignment: .leading, spacing: 10) {
                    offlineWord
                    connectButton(stacked: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var offlineIcon: some View {
        Image(systemName: "lock")
            .voltSymbol(17)
            .foregroundStyle(VoltPalette.muted)
            .frame(width: VoltMetrics.rowIcon, height: VoltMetrics.rowIcon)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.rowIconRadius, style: .continuous).fill(VoltPalette.raised))
            .accessibilityHidden(true)
    }

    private var offlineWord: some View {
        Text(bar.word)
            .font(VoltType.lockOffline.font)
            .foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
            // MainActivity's offlineTitle description: the last known state to verify, and the scooter being connected to.
            .accessibilityLabel(bar.offlineSpoken(compact: compact, connectingTo: connectingTo))
    }

    /// Connect (or Allow Bluetooth), or Cancel while connecting. Beside the words it keeps its one-line size; stacked
    /// under them it takes the card's width and wraps between words.
    @ViewBuilder private func connectButton(stacked: Bool) -> some View {
        if let cancel, connect == nil {
            // Android's busy style: raised with an outline, in the text colour.
            Button(action: cancel) {
                buttonLabel(L.cancel, stacked: stacked)
                    .background(ButtonShape(stacked: stacked).fill(VoltPalette.raised))
                    .overlay(ButtonShape(stacked: stacked).strokeBorder(VoltPalette.outline, lineWidth: 1))
                    .foregroundStyle(VoltPalette.text)
            }
            .buttonStyle(.voltButton(filled: false))
            .fixedSize(horizontal: !stacked, vertical: true)
            .accessibilityLabel(L.cancelConnection)
        } else if let connect {
            Button(action: connect) {
                buttonLabel(connectTitle, stacked: stacked)
                    .background(ButtonShape(stacked: stacked).fill(VoltPalette.accent))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.voltButton(filled: true))
            .fixedSize(horizontal: !stacked, vertical: true)
        }
    }

    private func buttonLabel(_ title: String, stacked: Bool) -> some View {
        Text(title)
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal).padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: stacked ? .infinity : nil, minHeight: VoltMetrics.minTap)
    }
}

/// The lock card's button outline: Ui.button's rounded rectangle (14 corners) on one line and stacked alike, as Android
/// draws Connect beside "Lock state unknown" (no capsule).
private struct ButtonShape: InsettableShape {
    let stacked: Bool
    var inset: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let radius = min(VoltMetrics.buttonRadius, r.height / 2)
        return RoundedRectangle(cornerRadius: max(0, radius), style: .continuous).path(in: r)
    }
    func inset(by amount: CGFloat) -> ButtonShape { ButtonShape(stacked: stacked, inset: inset + amount) }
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

/// MainActivity.LockControl.onDraw for the compact (Clean Home) switch: the track with 20 pt corners (the unlocked
/// accent gradient and outline), the thumb in LockThumbInk's colours with Android's padlock line glyph (a spinner while a
/// change waits), the arrow 10 pt past the thumb pointing the way it slides, and the state word centred in its lane,
/// fading as the thumb leaves its side.
private struct HomeLockDrawing: View, Animatable {
    let bar: ControlPanel.LockBar
    let geometry: LockSliderGeometry
    /// The thumb's place, drawn frame by frame as it settles (Animatable), so the trail follows it as Android's draw does.
    var position: Float
    let size: CGSize
    let dragging: Bool
    let resting: Float
    /// Android's sp scale for the word (CleanHomeScreen.lockHeight's scale).
    let textScale: CGFloat
    /// The speed trail's samples (a sample at each frame drawn) and whether motion is allowed (Reduce Motion off).
    let trail: LockTrailBox
    let motion: Bool
    @Environment(\.colorScheme) private var scheme

    var animatableData: Double {
        get { Double(position) }
        set { position = Float(newValue) }
    }

    /// Ui's dim (Android): the unavailable thumb. The unlocked word and arrow are LockThumbInk.unlockedWord (#965).
    static let dim = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x878982) : UIColor(hex: 0x7A7C76) })

    var body: some View {
        let available = bar.target != nil || bar.pending
        let known = bar.state != .unknown
        let locked = resting == 1
        // The colours: the knob's side, or the confirmed state while a change waits (LockWaitLook).
        let unlocked = !LockWaitLook.looksLocked(knobLocked: locked, bar: bar) && known
        let dark = scheme == .dark
        let w = size.width, h = size.height
        let radius = min(20, h / 2)
        let knob = CGFloat(geometry.radius)
        let cx = CGFloat(geometry.centerFor(position))
        let wordColor: Color = !available ? HomeLockDrawing.dim : unlocked ? VoltPalette.unlockedWord : VoltPalette.muted
        let alpha = Double(max(0, 1 - 4 * abs(position - resting)))
        let arrow = available && known && !dragging && !bar.pending
        let lane: CGFloat = CGFloat(arrow ? HomeLockBarFit.arrowLaneDp : HomeLockBarFit.plainLaneDp)
        let d = CGFloat(geometry.diameter)
        let far = CGFloat(HomeLockBarFit.farPaddingDp)
        let left: CGFloat = locked || !known ? far : d + lane
        let right: CGFloat = locked || !known ? w - d - lane : w - far
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(unlocked && available
                      ? AnyShapeStyle(LinearGradient(colors: [VoltPalette.accent.opacity(82.0 / 255), VoltPalette.accent.opacity(20.0 / 255)],
                                                     startPoint: .leading, endPoint: .trailing))
                      : AnyShapeStyle(VoltPalette.surface))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(unlocked && available ? VoltPalette.accent.opacity(110.0 / 255) : VoltPalette.raised, lineWidth: 1)
            word(locked: locked, unlocked: unlocked, available: available)
                .opacity(alpha)
                .frame(width: max(0, right - left), height: h)
                .offset(x: left)
            if arrow {
                VoltLineIcon(key: locked ? "back" : "chevron", size: CGFloat(HomeLockBarFit.arrowDp))
                    .foregroundStyle(wordColor)
                    .opacity(alpha)
                    .position(x: locked ? cx - knob - CGFloat(HomeLockBarFit.arrowGapDp) : cx + knob + CGFloat(HomeLockBarFit.arrowGapDp), y: h / 2)
            }
            // The speed trail: faint, shrinking discs back to where the thumb was 56 ms ago, inside the track and under
            // the thumb (MainActivity's lock slider draw; parity A13).
            let discs = trailDiscs(available: available, cx: cx)
            if !discs.isEmpty {
                // The thumb's own fill: the confirmed state's while a change waits (LockWaitLook).
                let ink = HomeLockDrawing.thumbFill(available: available, locked: LockWaitLook.looksLocked(knobLocked: locked, bar: bar), dark: dark)
                Canvas { g, _ in
                    for disc in discs {
                        let r = disc.radius
                        g.fill(Path(ellipseIn: CGRect(x: disc.x - r, y: h / 2 - r, width: 2 * r, height: 2 * r)), with: .color(ink.opacity(disc.alpha)))
                    }
                }
                .frame(width: w, height: h)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            thumb(available: available, locked: locked, dark: dark)
                .frame(width: knob * 2, height: knob * 2)
                .position(x: cx, y: h / 2)
        }
        .frame(width: w, height: h)
    }

    /// Samples the thumb now and reads the trail's discs behind it; none (and the trail cleared) without motion or while
    /// the switch can't be used.
    private func trailDiscs(available: Bool, cx: CGFloat) -> [LockSliderTrail.Disc] {
        trail.discs(position: position, geometry: geometry, cx: cx, show: motion && available)
    }

    /// The thumb's fill (LockThumbInk.thumb), which the trail's discs fade from.
    static func thumbFill(available: Bool, locked: Bool, dark: Bool) -> Color {
        switch LockThumbInk.thumb(available: available, locked: locked, dark: dark) {
        case .dim: return HomeLockDrawing.dim
        case .accent: return VoltPalette.accent
        case .text: return VoltPalette.text
        case .white: return .white
        }
    }

    /// The state word ("Locked", "Unlocked", or Updating… while a change waits): 15 pt semibold, 13 where 15 doesn't fit,
    /// one line.
    private func word(locked: Bool, unlocked: Bool, available: Bool) -> some View {
        // While a change waits the switch says Updating… (ControlPanel.LockBar.word), never the asked side's word, until
        // the scooter reads the change back (LockWaitLook); the spinner on the thumb says it's waiting.
        let shown = bar.word
        let color: Color = !available ? HomeLockDrawing.dim : unlocked ? VoltPalette.unlockedWord : VoltPalette.text
        return ViewThatFits(in: .horizontal) {
            Text(shown).font(.custom(Saira.Weight.semibold.rawValue, fixedSize: CGFloat(HomeLockBarFit.wordSp) * textScale)).lineLimit(1).fixedSize()
            Text(shown).font(.custom(Saira.Weight.semibold.rawValue, fixedSize: CGFloat(HomeLockBarFit.smallWordSp) * textScale)).lineLimit(1).fixedSize()
            if bar.pending {
                // A long Updating… (Bezig met bijwerken…) that fits neither size: the confirmed state's padlock in the lane
                // (Android's drawLockIcon), never a shrunken word (the narrow-label ladder); VoiceOver says Updating.
                VoltLineIcon(key: unlocked ? "unlock" : "lock", size: LockWaitLook.laneIcon(height: size.height))
            } else {
                Text(shown).font(.custom(Saira.Weight.semibold.rawValue, fixedSize: CGFloat(HomeLockBarFit.smallWordSp) * textScale))
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
        }
        .foregroundStyle(color)
    }

    private func thumb(available: Bool, locked: Bool, dark: Bool) -> some View {
        // The knob's side, or the confirmed state while a change waits (LockWaitLook).
        let locked = LockWaitLook.looksLocked(knobLocked: locked, bar: bar)
        let fill: Color
        switch LockThumbInk.thumb(available: available, locked: locked, dark: dark) {
        case .dim: fill = HomeLockDrawing.dim
        case .accent: fill = VoltPalette.accent
        case .text: fill = VoltPalette.text
        case .white: fill = .white
        }
        let ink: Color
        switch LockThumbInk.glyph(available: available, locked: locked, dark: dark) {
        case .surface: ink = VoltPalette.surface
        case .onAccent: ink = .white
        case .background: ink = VoltPalette.background
        }
        let knob = CGFloat(geometry.radius)
        return ZStack {
            Circle().fill(fill)
            if bar.pending {
                LockBarView.pendingSpinner(radius: knob, ink: ink)
            } else {
                VoltLineIcon(key: locked ? "lock" : "unlock", size: knob * 0.95).foregroundStyle(ink)
            }
        }
        .accessibilityHidden(true)
    }
}

/// LockSliderTrail.java: a short history of the thumb's places on a monotonic clock, for the trail behind it. The trail
/// runs from where the thumb was 56 ms ago to where it is now, so it lengthens with speed and shrinks to nothing within
/// one window once the thumb stops. Visual only: it never touches the lock.
struct LockSliderTrail: Equatable {
    static let windowMs: Int64 = 56, capacity = 16
    private var positions = [Float](repeating: 0, count: LockSliderTrail.capacity)
    private var times = [Int64](repeating: 0, count: LockSliderTrail.capacity)
    private var newest = -1, size = 0

    mutating func clear() { newest = -1; size = 0 }
    var isEmpty: Bool { size == 0 }

    /// Adds a sample; a clock that goes backwards starts a fresh trail rather than inventing motion.
    mutating func record(_ position: Float, _ nowMs: Int64) {
        if size > 0 && nowMs < times[newest] { clear() }
        if size > 0 && nowMs == times[newest] { positions[newest] = position; return }
        newest = (newest + 1) % Self.capacity
        positions[newest] = position
        times[newest] = nowMs
        if size < Self.capacity { size += 1 }
    }

    /// Where the thumb was one window ago, interpolated between samples, `current` being the sample at nowMs; current
    /// itself when idle or empty.
    mutating func tail(_ nowMs: Int64, current: Float) -> Float {
        if size == 0 { return current }
        if nowMs < times[newest] { clear(); return current }
        let target = nowMs - Self.windowMs
        var laterPosition = current, laterTime = nowMs
        for i in 0..<size {
            let index = (newest - i + Self.capacity) % Self.capacity
            let time = times[index], position = positions[index]
            if time <= target {
                if laterTime == time { return position }
                let f = Float(target - time) / Float(laterTime - time)
                return position + (laterPosition - position) * f
            }
            laterPosition = position
            laterTime = time
        }
        // The history doesn't reach a whole window back: the oldest sample kept bounds the trail.
        return laterPosition
    }

    /// One of the trail's discs: its centre's x, radius and alpha (0...1, of the thumb's colour).
    struct Disc: Equatable { let x: CGFloat; let radius: CGFloat; let alpha: Double }

    /// The discs for a thumb `lag` points ahead of where it was (MainActivity's draw): the lag held within 1.5 thumbs;
    /// none under half a point; 5 to 12 discs at most a third of a radius apart, each smaller and fainter toward the tail.
    static func discs(lag raw: CGFloat, knob: CGFloat, diameter: CGFloat, cx: CGFloat) -> [Disc] {
        let lag = max(-diameter * 1.5, min(diameter * 1.5, raw))
        guard abs(lag) > 0.5 else { return [] }
        let strength = min(1, abs(lag) / max(1, diameter))
        let steps = max(5, min(12, Int((abs(lag) / max(1, knob * 0.35)).rounded(.up))))
        return (1...steps).reversed().map { i in
            let f = CGFloat(i) / CGFloat(steps + 1)
            let alpha = (56 * strength * (1 - f) * 5 / CGFloat(steps)).rounded() / 255
            return Disc(x: cx - lag * f, radius: knob * (1 - 0.15 * f), alpha: Double(alpha))
        }
    }
}

/// The trail's samples, kept across the drawing's frames (the drawing samples the thumb as it draws).
final class LockTrailBox {
    var trail = LockSliderTrail()
    /// The monotonic clock the samples take (ms); renders fix it so a still shows the trail.
    var nowMs: () -> Int64 = { Int64((CACurrentMediaTime() * 1000).rounded(.down)) }

    /// Samples the thumb now and reads the trail's discs behind it; none (and the trail cleared) when not shown (Reduce
    /// Motion, or a switch that can't be used).
    func discs(position: Float, geometry: LockSliderGeometry, cx: CGFloat, show: Bool) -> [LockSliderTrail.Disc] {
        guard show else { trail.clear(); return [] }
        let now = nowMs()
        trail.record(position, now)
        let tail = trail.tail(now, current: position)
        let lag = cx - CGFloat(geometry.centerFor(tail))
        return LockSliderTrail.discs(lag: lag, knob: CGFloat(geometry.radius), diameter: CGFloat(geometry.diameter), cx: cx)
    }
}

/// The full-size switch's knob (Widgets' lock card, Security) with the speed trail behind it: faint, shrinking discs back
/// to where the knob was 56 ms ago, inside the track and under the knob, drawn frame by frame as it settles (Animatable),
/// as MainActivity.LockControl.onDraw draws it on every switch (MainActivity.java:2506-2518; parity A13).
struct FullLockThumb<Knob: View>: View, Animatable {
    let geometry: LockSliderGeometry
    var position: Float
    let size: CGSize
    let available: Bool
    /// The knob's fill (the confirmed state's while a change waits, LockWaitLook), which the discs fade from.
    let ink: Color
    let trail: LockTrailBox
    let motion: Bool
    let knob: Knob

    var animatableData: Double {
        get { Double(position) }
        set { position = Float(newValue) }
    }

    var body: some View {
        let cx = CGFloat(geometry.centerFor(position))
        let radius = CGFloat(geometry.radius)
        let h = size.height
        let discs = trail.discs(position: position, geometry: geometry, cx: cx, show: motion && available)
        return ZStack(alignment: .topLeading) {
            if !discs.isEmpty {
                Canvas { g, _ in
                    for disc in discs {
                        let r = disc.radius
                        g.fill(Path(ellipseIn: CGRect(x: disc.x - r, y: h / 2 - r, width: 2 * r, height: 2 * r)), with: .color(ink.opacity(disc.alpha)))
                    }
                }
                .frame(width: size.width, height: h)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            knob
                .frame(width: radius * 2, height: radius * 2)
                .position(x: cx, y: h / 2)
        }
        .frame(width: size.width, height: h)
    }
}

/// Android's settle window (LockControl): a change moves the knob to its side over 180 ms, and a touch that starts
/// meanwhile does nothing. Kept with Reduce Motion on as well (#883 r1 F02): a second touch right after a slide can't
/// ask for the other side and so drop a lock still queued behind another write (LockTapQueue.request).
/// No lock control names a state the scooter hasn't confirmed (owner, Dec 10 2026: honest on both apps, over matching
/// Android). While a change waits (held by a LockTapQueue for a full stop or behind another write, or sent and not yet
/// read back) every lock bar (Clean Home's, the Widgets lock bar and lock card, Security's, riding mode's) says Updating…
/// in the confirmed state's colours, the knob on the asked side with its spinner. Only a readback brings Locked or
/// Unlocked; a refusal, a timeout, a take-back or a dropped link ends the wait and the confirmed or last-known words come
/// back at once. Display only: what is sent, and when, stays LockTapQueue's and the gate's.
enum LockWaitLook {
    /// The state the colours show (true: locked): the knob's side, or while a change waits the state the scooter last
    /// confirmed (unknown draws as locked: the neutral look).
    static func looksLocked(knobLocked: Bool, bar: ControlPanel.LockBar) -> Bool {
        bar.pending ? bar.state != .unlocked : knobLocked
    }

    /// The full bar's unlocked look (its gradient, outline and red word): the confirmed unlocked state, waiting or not.
    static func looksUnlocked(_ bar: ControlPanel.LockBar) -> Bool { bar.state == .unlocked }

    /// The padlock drawn in the word's lane when Updating… fits neither size (Android's drawLockIcon: 16 pt, at most 60%
    /// of the bar's height).
    static func laneIcon(height: CGFloat) -> CGFloat { min(16, height * 0.6) }
}

struct LockSettle {
    static let seconds: TimeInterval = 0.18
    private(set) var until: Date?
    mutating func begin(at now: Date = Date()) { until = now.addingTimeInterval(Self.seconds) }
    func settling(at now: Date = Date()) -> Bool { until.map { now < $0 } ?? false }
}

/// One lock-bar touch across a turn or a fold (#948 r1 F02, r2 F01/F03). The release is judged from the finger's place
/// in the bar as it is at the lift (LockBarGesture.dragEnd), so a bar that turned under a held finger would read a slide
/// that never crossed the middle as crossed, and ask for Lock or Unlock. When the window turns, folds or flips while a
/// drag is in progress, that touch is void: the knob goes back to the side shown, the rest of the touch moves nothing,
/// and its lift asks for nothing. The next touch slides as ever. Android ends a touch on a fold the same way.
///
/// What counts as a turn: the bar's own width changing, the measured window changing, or the scene's window size or
/// interface orientation differing from the slide's first drag event (a half turn, sideways to sideways, changes no
/// width). The bar's position alone never does: riding mode's burn-in drift moves the whole screen every second, and a
/// scroll or a card growing above moves it too, none of which moves the finger along the bar.
struct LockSlideTouch {
    /// The window a slide happens in: its size (VoltScene's window) and the scene's interface orientation.
    struct Place: Equatable {
        var window: CGSize
        var orientation: UIInterfaceOrientation

        static func current() -> Place {
            let orientation = VoltScene.front()?.effectiveGeometry.interfaceOrientation ?? .unknown
            return Place(window: VoltScene.windowSize(), orientation: orientation)
        }
    }

    /// The bar in the window, as measured: where it starts across and how wide it is.
    struct Frame: Equatable {
        var minX: CGFloat
        var width: CGFloat
        init(minX: CGFloat, width: CGFloat) { self.minX = minX; self.width = width }
        init(_ rect: CGRect) { self.init(minX: rect.minX, width: rect.width) }
    }

    /// This touch's slide was ended by a turn: it shows the resting knob and asks for nothing at its lift.
    private(set) var voided = false
    /// The window at the slide's first drag event.
    private(set) var start: Place?

    /// A width change smaller than this isn't a turn. Riding mode's drift moves the bar by a third of a point, and the
    /// bar measured at its new place can come back a hair narrower (218 → 217.99999999999997 pt on the Duo's outer
    /// display), which an exact comparison read as a turn. A turn changes the width by tens or hundreds of points; one
    /// that keeps it (the Duo's 640 pt column) is seen through the window instead.
    static let turnWidth: CGFloat = 1

    /// The bar was measured again; `touching`: a drag is in progress on it. Only a new width voids it.
    mutating func barChanged(from old: Frame, to new: Frame, touching: Bool) {
        if touching, abs(old.width - new.width) >= Self.turnWidth { voided = true }
    }

    /// The measured window changed size while a drag is in progress (`touching`).
    mutating func windowChanged(touching: Bool) {
        if touching { voided = true }
    }

    /// Whether the knob may follow the finger now: not after a turn, nor in a window other than the slide's start.
    func follows(in place: Place) -> Bool {
        !voided && (start == nil || start == place)
    }

    /// A drag event: the first one records the window; any later one in another window size or orientation voids it.
    mutating func dragged(in place: Place) {
        guard let start else { self.start = place; return }
        if start != place { voided = true }
    }

    /// The finger's lift: the side this slide asks for (LockBarGesture.dragEnd's rule), or nil; nothing for a void
    /// touch, or one lifted in another window size or orientation than it started in. The next touch starts fresh.
    mutating func lifted(_ bar: ControlPanel.LockBar, dx: Float, dy: Float, x: Float, width: Float, in place: Place) -> Bool? {
        defer { voided = false; start = nil }
        guard follows(in: place) else { return nil }
        return LockBarGesture.dragEnd(bar, dx: dx, dy: dy, x: x, width: width)
    }

    /// The drag went away with no lift (the system cancelled it): the next touch starts fresh.
    mutating func gone() { voided = false; start = nil }
}
