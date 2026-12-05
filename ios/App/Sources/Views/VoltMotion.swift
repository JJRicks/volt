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
