// Riding mode's tune disc and stopped Lock and Record as they show and hide (RidingDisc, RidingDiscAnimator,
// RidingStoppedMotion): one motion for all of them, Motion.CHANGE_MS (220 ms) on Motion.STANDARD (0.2, 0, 0, 1), its
// length scaled by what's left when the rider's state turns mid-way, and none with Reduce Motion (Android: animations
// off). The buttons fade and grow from their own centres (RidingDisc.alpha, scale); the power readout under them is gone
// by halfway and comes back only once they've nearly left (RidingDisc.readout), so the two never overlap; the tune disc's
// place beside the status pill grows with it (RidingDisc.width). Taps stop the moment a hide starts.

import QuartzCore
import SwiftUI
import VoltKit

/// Where the motion is and where it's going, on a millisecond clock (RidingDiscAnimator's ValueAnimator).
struct RidingDiscMotion: Equatable {
    var from: Float = 0, to: Float = 0
    var startMs: Double = 0, durationMs: Double = 0

    /// The progress at time `nowMs`: STANDARD-eased from `from` to `to`.
    func at(_ nowMs: Double) -> Float {
        guard durationMs > 0 else { return to }
        let share: Double = (nowMs - startMs) / durationMs
        let eased = Float(MotionCurve.standard.at(share))
        return from + (to - from) * eased
    }

    /// Turns toward shown or gone from where it is now; the length (seconds) for the rest of the way, 0 with motion off.
    mutating func want(_ shown: Bool, nowMs: Double, animationsOn: Bool) -> Double {
        let here = at(nowMs)
        let ms = VoltKit.RidingDisc.duration(fullMs: MotionTiming.CHANGE_MS, from: here, target: shown, animationsOn: animationsOn)
        from = here; to = shown ? 1 : 0; startMs = nowMs; durationMs = Double(ms)
        return Double(ms) / 1000
    }

    static func nowMs() -> Double { CACurrentMediaTime() * 1000 }

    /// Motion.STANDARD over `seconds`; nil (no animation) for none.
    static func curve(_ seconds: Double) -> Animation? { seconds > 0 ? .timingCurve(0.2, 0, 0, 1, duration: seconds) : nil }
}

/// One part of the motion drawn at an animated progress, so each frame uses RidingDisc's own shapes (the readout gone by
/// halfway, the eased scale) rather than a straight blend between the ends.
struct RidingDiscFrame: ViewModifier, Animatable {
    enum Part: Equatable {
        /// The power readout under the stopped buttons.
        case readout
        /// A stopped button: faded and grown from its centre.
        case button
        /// The tune disc in its place beside the status pill: the place grows, the disc fades and grows in it.
        case tune(place: CGFloat)
    }
    var progress: Double
    let part: Part
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = Float(progress)
        switch part {
        case .readout:
            content.opacity(Double(VoltKit.RidingDisc.readout(p)))
        case .button:
            content.scaleEffect(CGFloat(VoltKit.RidingDisc.scale(p))).opacity(Double(VoltKit.RidingDisc.alpha(p)))
        case .tune(let place):
            content.scaleEffect(CGFloat(VoltKit.RidingDisc.scale(p))).opacity(Double(VoltKit.RidingDisc.alpha(p)))
                .frame(width: place * CGFloat(VoltKit.RidingDisc.width(p)), alignment: .trailing)
        }
    }
}

/// The state a host keeps for one disc motion: the animated progress, whether its views are in the hierarchy (until a
/// hide has finished), and the motion's clock.
struct RidingDiscMotionState {
    var progress: Double = 0
    var present = false
    var motion = RidingDiscMotion()

    /// Starts toward `shown`; the hide's end takes the views away (unless the rider's state turned back meanwhile).
    static func follow(_ state: Binding<RidingDiscMotionState>, shown: Bool, reduceMotion: Bool, isShown: @escaping () -> Bool) {
        let seconds = state.wrappedValue.motion.want(shown, nowMs: RidingDiscMotion.nowMs(), animationsOn: !reduceMotion)
        if shown { state.wrappedValue.present = true }
        // With Reduce Motion the length is 0 (RidingDisc.duration), so no curve: an instant change.
        guard let curve = RidingDiscMotion.curve(seconds) else {
            state.wrappedValue.progress = shown ? 1 : 0
            state.wrappedValue.present = shown
            return
        }
        withAnimation(VoltMotion.animation(curve, reduce: reduceMotion)) { state.wrappedValue.progress = shown ? 1 : 0 } completion: {
            if !isShown() { state.wrappedValue.present = false }
        }
    }
}
