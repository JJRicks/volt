// Volt's motion with Reduce Motion on (Android's Motion: "everything collapses to an instant change when Android
// animations are off", Ui.motionEnabled = ValueAnimator.areAnimatorsEnabled). An animation that moves something, or
// changes a size that moves its neighbours, runs as an instant change instead. Views that already decide their own
// reduced look (the charging pulse, Home's moments, the recording pills) keep doing so.

import SwiftUI

enum VoltMotion {
    /// The animation to run: none with Reduce Motion on.
    static func animation(_ animation: Animation?, reduce: Bool) -> Animation? { reduce ? nil : animation }

    /// withAnimation, or the change at once with Reduce Motion on.
    static func animate<Result>(reduce: Bool, _ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
        if reduce { return try body() }
        return try withAnimation(animation, body)
    }
}

/// `.animation(_:value:)` that reads Reduce Motion from the environment.
private struct VoltAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation?
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(VoltMotion.animation(animation, reduce: reduceMotion), value: value)
    }
}

extension View {
    /// `.animation(animation, value: value)`, none with Reduce Motion on.
    func voltAnimation<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(VoltAnimation(animation: animation, value: value))
    }
}

// MARK: Things that come and go (Motion.reveal; parity D5, C11)

/// Android's Motion.reveal (Motion.java:493-503): a notice or button that comes fades in over CHANGE_MS, one that goes
/// fades out over EXIT_MS, and the page around them glides to its new place over CHANGE_MS, all on STANDARD. With
/// Reduce Motion everything is an instant change, as Android's with animations off.
enum VoltReveal {
    /// Motion.EXIT_MS and Motion.CHANGE_MS (the glide and the arrival's fade share it).
    static let exitMs = 150, changeMs = 220

    /// Motion.STANDARD, quick start and long gentle settle, over `ms`.
    static func standard(_ ms: Int) -> Animation { .timingCurve(0.2, 0, 0, 1, duration: Double(ms) / 1000) }
    /// The page's glide and the arrival's fade.
    static var change: Animation { standard(changeMs) }
    /// The departure's fade.
    static var exit: Animation { standard(exitMs) }
    /// How a revealed view comes (with its container's CHANGE_MS) and goes (over EXIT_MS). As Motion's Veil, a view that
    /// goes takes no tap and leaves VoiceOver from the moment it starts fading, so a second quick tap can't reach it.
    static var transition: AnyTransition {
        .asymmetric(insertion: .opacity,
                    removal: AnyTransition.opacity.combined(with: .modifier(active: Departing(gone: true), identity: Departing(gone: false)))
                        .animation(exit))
    }
}

/// Motion.Veil: a departing view's picture only, with no touch or accessibility.
struct Departing: ViewModifier {
    let gone: Bool
    func body(content: Content) -> some View { content.allowsHitTesting(!gone).accessibilityHidden(gone) }
}

private struct VoltRevealed: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View { content.transition(reduceMotion ? .identity : VoltReveal.transition) }
}

extension View {
    /// A view that comes and goes through Motion.reveal: it fades in, and out over EXIT_MS. Its container says when, with
    /// `voltReveals(_:)`.
    func voltRevealed() -> some View { modifier(VoltRevealed()) }

    /// The container whose revealed views come and go as `value` changes: they fade while everything in it glides over
    /// CHANGE_MS on STANDARD; none with Reduce Motion.
    func voltReveals<Value: Equatable>(_ value: Value) -> some View { voltAnimation(VoltReveal.change, value: value) }
}
