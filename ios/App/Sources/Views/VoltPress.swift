// Android's press feedback, one rule for the whole app (parity C03, D2).
//
// Android gives every tappable thing a ripple in its own outline: rows tint in the accent at 26/255 inside 10 dp corners
// (MoreScreen.clickable :735, MainActivity.rowRipple, Ui.java:679), buttons and tiles ripple in their fill's colour, and
// buttons, the Ride page's tiles and the HISTORY card also shrink to 98% while held (Ui.pressFeedback, Ui.java:141-155:
// 90 ms down with ObjectAnimator's default ease-in-out, 140 ms back on STANDARD), never with animations off
// (Ui.motionEnabled). The iPhone draws the ripple as a tint over the control in the same outline, shown while the finger
// is down; Reduce Motion keeps the tint and drops the shrink. A disabled control shows no press.

import SwiftUI

/// The outline a press tint fills: Android masks each ripple to its control's own shape.
enum VoltPressShape: Equatable {
    case rounded(CGFloat)
    case capsule
    case circle

    var shape: AnyShape {
        switch self {
        case .rounded(let radius): return AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        case .capsule: return AnyShape(Capsule())
        case .circle: return AnyShape(Circle())
        }
    }
}

enum VoltPress {
    /// Ui.pressFeedback: a held control draws at 98%; its layout size doesn't change.
    static let pressScale: CGFloat = 0.98
    /// Ui.pressFeedback's two animators.
    static let downMs = 90, upMs = 140

    /// The ripple colours' alphas, out of 255 as Android writes them.
    static let rowAlpha = 26.0 / 255      // MoreScreen.clickable, MainActivity.rowRipple, Ui.java:679
    static let primaryAlpha = 45.0 / 255  // Ui.button: white over the accent
    static let secondaryAlpha = 30.0 / 255 // Ui.secondaryButton: the accent over raised
    static let dangerAlpha = 30.0 / 255   // Ui.dangerButton: the danger red
    static let cardAlpha = 30.0 / 255     // ChargeHistoryCard, RidesScreen.rideTile on the surface
    static let discAlpha = 40.0 / 255     // Ui.chip, RidesScreen's round close
    static let segmentAlpha = 28.0 / 255  // SegmentedSelector's choices
    static let pillAlpha = 45.0 / 255     // Ui.editToggle's done pill (Ui.java:727): white over an accent fill
    /// MoreScreen.clickable's mask corners.
    static let rowRadius: CGFloat = 10

    static var rowTint: Color { VoltPalette.accent.opacity(rowAlpha) }
    static var primaryTint: Color { Color.white.opacity(primaryAlpha) }
    static var secondaryTint: Color { VoltPalette.accent.opacity(secondaryAlpha) }
    static var dangerTint: Color { VoltPalette.danger.opacity(dangerAlpha) }
    static var cardTint: Color { VoltPalette.accent.opacity(cardAlpha) }
    static var discTint: Color { VoltPalette.accent.opacity(discAlpha) }
    static var segmentTint: Color { VoltPalette.accent.opacity(segmentAlpha) }
    static var pillTint: Color { Color.white.opacity(pillAlpha) }

    /// The scale a control draws at: 0.98 while held, if it is one that shrinks and Reduce Motion is off.
    static func scale(pressed: Bool, scales: Bool, reduceMotion: Bool) -> CGFloat {
        pressed && scales && !reduceMotion ? pressScale : 1
    }

    /// Into the pressed look: 90 ms ease-in-out (ObjectAnimator's default); back out: 140 ms on STANDARD.
    static func animation(pressed: Bool) -> Animation {
        pressed ? .easeInOut(duration: Double(downMs) / 1000)
            : .timingCurve(0.2, 0, 0, 1, duration: Double(upMs) / 1000)
    }
}

/// The pressed look itself: the tint in `shape` over the control, and the 98% shrink when `scales`. Only the tint and
/// the scale animate, so a label that changes as its tap lands doesn't pick up the press's animation.
private struct VoltPressLook: ViewModifier {
    let pressed: Bool
    let tint: Color
    let shape: VoltPressShape
    let scales: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    #if DEBUG
    @Environment(\.voltPressHeld) private var held
    #else
    private let held = false
    #endif

    func body(content: Content) -> some View {
        let on = (pressed || held) && enabled
        content
            .overlay {
                shape.shape.fill(tint)
                    .animation(VoltMotion.animation(VoltPress.animation(pressed: on), reduce: reduceMotion)) { $0.opacity(on ? 1 : 0) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .animation(VoltMotion.animation(VoltPress.animation(pressed: on), reduce: reduceMotion)) {
                $0.scaleEffect(VoltPress.scale(pressed: on, scales: scales, reduceMotion: reduceMotion))
            }
    }
}

#if DEBUG
/// Renders only (VoltFeelRenderTests): every Volt press in the subtree draws as held, since a still can't hold a finger.
private struct VoltPressHeldKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var voltPressHeld: Bool {
        get { self[VoltPressHeldKey.self] }
        set { self[VoltPressHeldKey.self] = newValue }
    }
}
#endif

extension View {
    /// Android's press look for a control drawn by its own ButtonStyle: the tint over `shape` and the 98% shrink.
    func voltPress(_ pressed: Bool, tint: Color, shape: VoltPressShape = .rounded(VoltMetrics.buttonRadius),
                   scales: Bool = true) -> some View {
        modifier(VoltPressLook(pressed: pressed, tint: tint, shape: shape, scales: scales))
    }
}

/// The ButtonStyle every plain Volt button uses: the label as drawn, with Android's press look.
struct VoltPressStyle: ButtonStyle {
    var tint: Color = VoltPress.rowTint
    var shape: VoltPressShape = .rounded(VoltPress.rowRadius)
    var scales = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.voltPress(configuration.isPressed, tint: tint, shape: shape, scales: scales)
    }
}

extension ButtonStyle where Self == VoltPressStyle {
    /// A row (MoreScreen.clickable): the accent at 26/255 in 10 pt corners, no shrink.
    static var voltRow: VoltPressStyle { VoltPressStyle() }
    /// A row drawn as its own card (a setup choice, a found scooter): the row's tint in the card's corners.
    static func voltRow(radius: CGFloat) -> VoltPressStyle { VoltPressStyle(shape: .rounded(radius)) }
    /// A round button (a sheet's close disc, setup's back disc): the accent at 40/255 in a circle, no shrink.
    static var voltDisc: VoltPressStyle { voltDisc(onAccent: false) }
    /// A round button whose disc may be filled with the accent (Just back's map toggle when on, riding's Record):
    /// there the accent tint wouldn't show, so it takes the pill's white at 45/255.
    static func voltDisc(onAccent: Bool) -> VoltPressStyle {
        VoltPressStyle(tint: onAccent ? VoltPress.pillTint : VoltPress.discTint, shape: .circle)
    }
    /// A pill on the surface or raised colour (Dismiss, Identify, a maintenance choice): the row's tint in a capsule.
    static var voltPill: VoltPressStyle { voltPill(onAccent: false) }
    /// A pill that may be filled with the accent (Home's RIDE, the editor's Done): Android's pill ripple, white at
    /// 45/255 in the target's capsule (Ui.editToggle, Ui.java:727); the row's tint otherwise. No shrink.
    static func voltPill(onAccent: Bool) -> VoltPressStyle {
        VoltPressStyle(tint: onAccent ? VoltPress.pillTint : VoltPress.rowTint, shape: .capsule)
    }
    /// A filter chip (the charts' series chips): Ui.chip's accent at 40/255 in the chip's corners.
    static func voltChip(radius: CGFloat) -> VoltPressStyle { VoltPressStyle(tint: VoltPress.discTint, shape: .rounded(radius)) }
    /// One of Ui's buttons drawn by hand (the lock card's Connect and Cancel): the accent fill takes Ui.button's white
    /// at 45/255, the raised one Ui.secondaryButton's accent at 30/255, in the button's 14 pt corners, and both shrink.
    static func voltButton(filled: Bool) -> VoltPressStyle {
        VoltPressStyle(tint: filled ? VoltPress.primaryTint : VoltPress.secondaryTint,
                       shape: .rounded(VoltMetrics.buttonRadius), scales: true)
    }
    /// A choice in a segmented selector (SegmentedSelector :145): the accent at 28/255 in the chip's 14 pt corners.
    static var voltSegment: VoltPressStyle { VoltPressStyle(tint: VoltPress.segmentTint, shape: .rounded(14)) }
    /// A tile or card that is one button (the Record ride tile, the HISTORY card): the accent at 30/255 in the card's
    /// corners, and the 98% shrink.
    static func voltTile(radius: CGFloat = VoltMetrics.cardRadius) -> VoltPressStyle {
        VoltPressStyle(tint: VoltPress.cardTint, shape: .rounded(radius), scales: true)
    }
}

// MARK: Switch rows (parity D3)

/// MoreScreen.toggleRow and Ui.toggleRow: a tap anywhere on a switch row flips its switch (`row.setOnClickListener` →
/// `toggle.performClick()`, so the switch's haptic plays toward the new side), and only while the switch can be used.
/// The switch still takes its own taps. The row adds no accessibility element or action: VoiceOver keeps the row's one
/// switch.
enum SwitchRow {
    /// The row was tapped: flips `on` through `set` (with the switch's haptic) when `enabled`. Returns whether it flipped.
    @MainActor @discardableResult
    static func tap(on: Bool, enabled: Bool, set: (Bool) -> Void) -> Bool {
        guard enabled else { return false }
        // Saved first, then the buzz (FeedbackSwitch: performClick saves, then Haptics.toggle), so the Haptic
        // feedback row's own flip buzzes when it turns haptics on and stays silent when it turns them off.
        set(!on)
        VoltHaptics.toggle(!on)
        return true
    }
}

private struct SwitchRowTap: ViewModifier {
    let on: Bool
    let enabled: Bool
    let set: (Bool) -> Void
    @Environment(\.isEnabled) private var environmentEnabled

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture { SwitchRow.tap(on: on, enabled: enabled && environmentEnabled, set: set) }
    }
}

extension View {
    /// The whole row flips its switch (SwitchRow.tap); `enabled` adds to the environment's `.disabled`.
    func switchRowTap(_ isOn: Binding<Bool>, enabled: Bool = true) -> some View {
        modifier(SwitchRowTap(on: isOn.wrappedValue, enabled: enabled, set: { isOn.wrappedValue = $0 }))
    }

    /// The same for a switch whose value and change come from its screen (the Security rows).
    func switchRowTap(on: Bool, enabled: Bool, set: @escaping (Bool) -> Void) -> some View {
        modifier(SwitchRowTap(on: on, enabled: enabled, set: set))
    }
}

// MARK: Selector haptics (parity C12)

/// SegmentedSelector's tap (SegmentedSelector.java:155-160): a choice other than the chosen one ticks (Haptics.tick)
/// and is taken; tapping the chosen one again does nothing.
enum SelectorTick {
    @MainActor @discardableResult
    static func choose(_ choice: Int, chosen: Int, take: (Int) -> Void) -> Bool {
        guard choice != chosen else { return false }
        VoltHaptics.tick()
        take(choice)
        return true
    }
}
