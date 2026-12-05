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
    /// Clean Home's bar (MainActivity.LockControl's compact switch): its height, its 20 pt corners, the state word, the
    /// arrow beside the thumb and Android's padlock glyph (HomeLockBarFit, LockThumbInk).
    var compact = false
    /// The state word inside the full switch; Widgets' lock card (DashboardScreen "lock") shows it as its heading instead.
    var wordInside = true
    /// Android's knob: the bar's 58 dp less 5 dp each side (MainActivity.java:2410).
    @ScaledMetric(relativeTo: .title3) private var scaledKnob: CGFloat = VoltMetrics.lockBarHeight - 2 * VoltMetrics.lockKnobInset
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var taps = 0
    @State private var ticks = 0
    /// The knob while a finger drags it (0 unlocked … 1 locked); nil at rest.
    /// This gesture's drag (LockDrag): reset at its end and on a cancel, with Android's 180 ms settle back to the side
    /// shown, so nothing carries over to the next gesture.
    @GestureState(resetTransaction: Transaction(animation: .timingCurve(0.2, 0, 0, 1, duration: 0.18)))
    private var drag = LockDrag()
    /// A finger is down on the bar as a drag (past the touch slop), slide or not; false again at its end or cancel.
    @GestureState private var touching = false
    /// This touch across a turn or a fold (LockSlideTouch): void from the bar's move to the finger's lift.
    @State private var touch = LockSlideTouch()
    /// The knob's place while a finger slides it; nil at rest and once a turn has voided the touch (the knob goes back).
    private var dragPosition: Float? { touch.voided ? nil : drag.position }
    @State private var settleWindow = LockSettle()
    /// The knob grows with the text, up to a size that leaves the word room on one line.
    private var knob: CGFloat { min(scaledKnob, 68) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if bar.live || bar.pending { liveBar } else { offline }
            if let note = bar.note {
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
        .voltSensoryFeedback(.warning, trigger: bar.note) { _, note in note != nil }
    }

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
                    HomeLockDrawing(bar: bar, geometry: geometry, position: position, size: proxy.size, dragging: dragPosition != nil,
                                    resting: restingPosition, textScale: compactScale)
                } else {
                    Capsule().fill(trackFill)
                    Capsule().strokeBorder(bar.state == .unlocked && !bar.pending ? VoltPalette.accent.opacity(0.45) : VoltPalette.outline,
                                           lineWidth: 1)
                    if wordInside { stateWord(geometry: geometry, width: CGFloat(width)) }
                    knobView
                        .frame(width: CGFloat(geometry.radius * 2), height: CGFloat(geometry.radius * 2))
                        .position(x: CGFloat(geometry.centerFor(position)), y: proxy.size.height / 2)
                }
            }
            // Reduce Motion: the knob is where it goes at once, the drag's settle back included (its resetTransaction).
            .transaction { if reduceMotion { $0.animation = nil } }
            .contentShape(RoundedRectangle(cornerRadius: compact ? min(20, proxy.size.height / 2) : proxy.size.height / 2))
            .gesture(slide(geometry: geometry, width: width))
            .onTapGesture { tapped() }
            // A haptic tick as a slide crosses the middle, as Android's.
            .onChange(of: dragPosition.map { $0 > 0.5 }) { old, new in if old != nil, new != nil, old != new { ticks += 1 } }
        }
        // A turn or a fold mid-slide (the bar's width or its place across the window changed): the finger's place no
        // longer means the side it meant, so the slide ends with nothing asked and the knob goes back, as #950 ends the
        // charge bar's and the widgets' gestures. Only x and the width: a page above that grows moves the bar down, not
        // the finger along it.
        .onGeometryChange(for: CGPoint.self) { proxy -> CGPoint in
            let frame = proxy.frame(in: .global)
            return CGPoint(x: frame.minX, y: frame.width)
        } action: { _ in
            VoltMotion.animate(reduce: reduceMotion, .timingCurve(0.2, 0, 0, 1, duration: 0.18)) { touch.moved(touching: touching) }
        }
        // The drag went away (lifted, or cancelled by the system with no end): the next touch starts fresh.
        .onChange(of: touching) { _, now in
            if !now { DispatchQueue.main.async { touch.gone() } }
        }
        .frame(height: compact ? compactHeight : knob + 2 * VoltMetrics.lockKnobInset)
        // VoiceOver: a button whose label is the state and whose hint is the action (Lock / Unlock), as TalkBack's
        // double-tap does performClick; the custom actions stay. While a change waits: the state and Updating only.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bar.accessibilityLabel)
        .accessibilityValue(bar.pending ? ControlsText.updatingAccessibility : "")
        .accessibilityHint(bar.accessibilityHint ?? "")
        .accessibilityAddTraits(bar.target != nil ? .isButton : [])
        .modifier(LockActions(target: bar.target, tap: tapped, request: request))
    }

    /// CleanHomeScreen.lockHeight: 64 pt grown with large text (Volt's size times the iPhone's), less its 10 pt gap.
    private var compactHeight: CGFloat { CGFloat(HomeLockBarFit.heightDp(scale: Float(compactScale))) }

    /// Android's text scale for the switch (Volt's text size times the system's): the iPhone's text size capped at
    /// Android's largest font scale, 2.0, so the bar and its word never grow past what Android's do.
    private var compactScale: CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let system: CGFloat = min(2, UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traits))
        return system * VoltTextScale.factor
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
                .font(VoltType.lockWord.font)
                .foregroundStyle(bar.state == .unlocked && !bar.pending ? VoltPalette.accentText : VoltPalette.text)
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
                guard !settling, !touch.voided else { return }
                state.move(dx: Float(value.translation.width), dy: Float(value.translation.height), x: Float(value.location.x),
                           geometry: geometry, bar: bar)
            }
            .onEnded { value in
                let target = touch.lifted(bar, dx: Float(value.translation.width), dy: Float(value.translation.height),
                                          x: Float(value.location.x), width: width)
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
            .buttonStyle(.plain)
            .fixedSize(horizontal: !stacked, vertical: true)
            .accessibilityLabel(L.cancelConnection)
        } else if let connect {
            Button(action: connect) {
                buttonLabel(connectTitle, stacked: stacked)
                    .background(ButtonShape(stacked: stacked).fill(VoltPalette.accent))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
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
private struct HomeLockDrawing: View {
    let bar: ControlPanel.LockBar
    let geometry: LockSliderGeometry
    let position: Float
    let size: CGSize
    let dragging: Bool
    let resting: Float
    /// Android's sp scale for the word (CleanHomeScreen.lockHeight's scale).
    let textScale: CGFloat
    @Environment(\.colorScheme) private var scheme

    /// Ui's danger and dim (Android): the unlocked word and arrow, the unavailable thumb.
    static let danger = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xFF6B6E) : UIColor(hex: 0xC21F2E) })
    static let dim = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x878982) : UIColor(hex: 0x7A7C76) })

    var body: some View {
        let available = bar.target != nil || bar.pending
        let known = bar.state != .unknown
        let locked = resting == 1
        let unlocked = !locked && known
        let dark = scheme == .dark
        let w = size.width, h = size.height
        let radius = min(20, h / 2)
        let knob = CGFloat(geometry.radius)
        let cx = CGFloat(geometry.centerFor(position))
        let wordColor: Color = !available ? HomeLockDrawing.dim : unlocked ? HomeLockDrawing.danger.opacity(235.0 / 255) : VoltPalette.muted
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
            thumb(available: available, locked: locked, dark: dark)
                .frame(width: knob * 2, height: knob * 2)
                .position(x: cx, y: h / 2)
        }
        .frame(width: w, height: h)
    }

    /// The state word ("Locked", "Unlocked"): 15 pt semibold, 13 where 15 doesn't fit, one line.
    private func word(locked: Bool, unlocked: Bool, available: Bool) -> some View {
        // While a change waits the switch keeps the state word of the side asked for (lockRungs of the shown value); the
        // spinner on the thumb says it's waiting.
        let shown: String = bar.pending ? (locked ? ControlsText.lockLocked : ControlsText.lockUnlocked) : bar.word
        let color: Color = !available ? HomeLockDrawing.dim : unlocked ? HomeLockDrawing.danger : VoltPalette.text
        return ViewThatFits(in: .horizontal) {
            Text(shown).font(.custom(Saira.Weight.semibold.rawValue, fixedSize: CGFloat(HomeLockBarFit.wordSp) * textScale)).lineLimit(1).fixedSize()
            Text(shown).font(.custom(Saira.Weight.semibold.rawValue, fixedSize: CGFloat(HomeLockBarFit.smallWordSp) * textScale)).lineLimit(1).fixedSize()
            Text(shown).font(.custom(Saira.Weight.semibold.rawValue, fixedSize: CGFloat(HomeLockBarFit.smallWordSp) * textScale))
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .foregroundStyle(color)
    }

    private func thumb(available: Bool, locked: Bool, dark: Bool) -> some View {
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
                ProgressView().tint(ink)
            } else {
                VoltLineIcon(key: locked ? "lock" : "unlock", size: knob * 0.95).foregroundStyle(ink)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Android's settle window (LockControl): a change moves the knob to its side over 180 ms, and a touch that starts
/// meanwhile does nothing. Kept with Reduce Motion on as well (#883 r1 F02): a second touch right after a slide can't
/// ask for the other side and so drop a lock still queued behind another write (LockTapQueue.request).
struct LockSettle {
    static let seconds: TimeInterval = 0.18
    private(set) var until: Date?
    mutating func begin(at now: Date = Date()) { until = now.addingTimeInterval(Self.seconds) }
    func settling(at now: Date = Date()) -> Bool { until.map { now < $0 } ?? false }
}

/// One lock-bar touch across a turn or a fold (#948 r1 F02). The release is judged from the finger's place in the bar
/// as it is at the lift (LockBarGesture.dragEnd), so a bar that turned under a held finger would read a slide that never
/// crossed the middle as crossed, and ask for Lock or Unlock. When the bar moves across the window or changes width
/// while a finger is down, that touch is void: the knob goes back to the side shown, the rest of the touch moves
/// nothing, and its lift asks for nothing. The next touch slides as ever. Android ends a touch on a fold the same way.
struct LockSlideTouch {
    /// This touch's slide was ended by the bar's move: it shows the resting knob and asks for nothing at its lift.
    private(set) var voided = false

    /// The bar's width or its place across the window changed; `touching`: a drag is in progress on it.
    mutating func moved(touching: Bool) {
        if touching { voided = true }
    }

    /// The finger's lift: the side this slide asks for (LockBarGesture.dragEnd's rule), or nil; nothing for a void
    /// touch. Either way the next touch starts fresh.
    mutating func lifted(_ bar: ControlPanel.LockBar, dx: Float, dy: Float, x: Float, width: Float) -> Bool? {
        defer { voided = false }
        guard !voided else { return nil }
        return LockBarGesture.dragEnd(bar, dx: dx, dy: dy, x: x, width: width)
    }

    /// The drag went away with no lift (the system cancelled it): the next touch starts fresh.
    mutating func gone() { voided = false }
}
