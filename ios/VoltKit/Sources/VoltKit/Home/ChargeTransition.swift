// Port of ChargeTransition.java's timing (Clean Home's "Plug in"): the change between the parked card and the charging
// view, played on a real change between the two only (never on Home's first show, a rebuild, another scooter, or with
// animations off, where it is instant).
//
// Arriving (IN_MS, 560 ms): the parked photo glides and scales into the charging picture's place while the two crossfade,
// the percentage travels from the card to its charging place and size, and the card fades away; then the cable past the
// cut-out is drawn in from the screen's edge, a bright dash runs in along it to the bay, the bay lights up to the
// battery's percent, and the Charging pill and the readings rise in. After the arrival the bay's light fades out as the
// charge pulse takes over (fadeFill, FILL_FADE_MS). Leaving (OUT_MS, 360 ms) plays it back. A quick unplug and replug turns
// the same progress back from where it is, its duration scaled by how far is left to go.
//
// Each change is one progress p, 0 (parked at rest) to 1 (charging at rest), running evenly in time; every part eases
// within its own share of p (CleanParts). Pure: the view gives it the times (ms on a steady clock) and reads the parts.
//
// Widgets Home's takeover (WIDGETS_IN_MS 600, WIDGETS_OUT_MS 300) is the same kind of change for the charging view above
// the grid: it opens (its height, on the even curve), fades in and drops 16 pt into place, then its stage, percentage,
// glow, pill and readings arrive in their own shares (WidgetsParts); closing plays it back.

import Foundation

public enum ChargeTransition {
    /// Clean's whole arrival and leaving (each scaled by how far is left to go).
    public static let IN_MS: Int64 = 560, OUT_MS: Int64 = 360
    /// Widgets' takeover opening and closing (ChargingHero.showAnimated).
    public static let WIDGETS_IN_MS: Int64 = 600, WIDGETS_OUT_MS: Int64 = 300
    /// The bay's light handing over to the charge pulse after an arrival (fadeFill).
    public static let FILL_FADE_MS: Int64 = 700

    /// t's share of the span from..to, clamped to 0..1.
    public static func seg(_ p: Double, _ from: Double, _ to: Double) -> Double { max(0, min(1, (p - from) / (to - from))) }
    static func ease(_ t: Double) -> Double { MotionCurve.standard.at(t) }
    static func fade(_ t: Double) -> Double { MotionCurve.fade.at(t) }

    /// The bay's lit share as the change's own: arriving, it fills to the percent over the arrival's last part; leaving,
    /// none.
    public static func fillFor(_ p: Double, into: Bool, level: Double?) -> Double {
        guard into, let level, !level.isNaN else { return 0 }
        return ease(seg(p, 0.76, 1)) * max(0, min(100, level)) / 100
    }

    /// The card's fade at progress p (0 shown, 1 gone), and the charging view's number's opacity where the two numbers
    /// crossfade (nothing to travel between): the card's number shows at one less this, so one is always readable.
    public static func numberCrossfade(_ p: Double) -> Double { fade(seg(p, 0, 0.3)) }

    /// The bay's light across a turn (council review of #534, F02): a change that starts or turns back while the bay is
    /// lit carries that light on and eases it to the new direction's own share within DRAIN of progress, so it drains
    /// with the reversal instead of going out in one frame. Before any turn it is the change's own share (fillFor).
    public struct Fill: Equatable, Sendable {
        /// How much progress the carried light takes to reach the new direction's own share.
        public static let DRAIN = 0.3
        private var turnedAt: Double = .nan
        private var turnedIn = false
        private var lit: Double = 0
        private var turnedLevel: Double?

        public init() {}

        /// The change starts or turns at progress p toward `into`, with the bay lit to `lit`.
        public mutating func turn(_ p: Double, into: Bool, lit: Double, level: Double?) {
            turnedAt = p
            turnedIn = into
            self.lit = max(0, min(1, lit))
            turnedLevel = level
        }

        /// The bay's share at progress p.
        public func at(_ p: Double, into: Bool, level: Double?) -> Double {
            let own = ChargeTransition.fillFor(p, into: into, level: level)
            if turnedAt.isNaN || into != turnedIn { return own }
            let start = ChargeTransition.fillFor(turnedAt, into: into, level: turnedLevel ?? level)
            var carry = 1 - ChargeTransition.fade(min(1, abs(p - turnedAt) / Fill.DRAIN))
            // Gone by the change's end, whatever the turn's place, so the rest (and the fade) takes over from its own share.
            let left = into ? (turnedAt < 1 ? (1 - p) / (1 - turnedAt) : 0) : (turnedAt > 0 ? p / turnedAt : 0)
            carry = min(carry, max(0, min(1, left)))
            return max(0, min(1, own + (lit - start) * carry))
        }
    }

    /// Every part of Clean's top area at one progress (ChargeTransition.Clean.apply): opacities 0..1, and the shares the
    /// view's movements ease by.
    public struct CleanParts: Equatable, Sendable {
        /// The parked card's opacity.
        public var card: Double = 0
        /// The charging picture's layers (or the stage's photo).
        public var images: Double = 1
        /// The floor glow and the charge track.
        public var glow: Double = 1
        /// The Charging pill (its rise is 1 - line of 10 points).
        public var line: Double = 1
        /// The readings (their rise is 1 - rows of 14 points).
        public var rows: Double = 1
        /// The cable past the cut-out drawn in (1: all of it), the dash running in (nil: none), the bay's lit share.
        public var plug: Double = 1
        public var charge: Double?
        public var fill: Double = 0
        /// The parked photo's copy on its way: its opacity, and how far it (and the picture) has glided, 0 to 1.
        public var photo: Double = 0
        public var glide: Double = 1
        /// How far the percentage has travelled from the card's place and size to its own, 0 to 1.
        public var number: Double = 1
        /// The charging view's number where there is nothing to travel between (it crossfades with the card's).
        public var numbers: Double = 1
        /// The charge pulse waits (the picture's animation and the glow's breathing).
        public var holdPulse = false

        public init() {}

        /// Charging at rest: everything in place, the card gone.
        public static let charging = CleanParts()
    }

    /// The parts at progress p toward `into` (true: arriving).
    public static func clean(_ p: Double, into: Bool, level: Double?, fill: Fill) -> CleanParts {
        var out = CleanParts()
        out.card = 1 - numberCrossfade(p)
        out.images = fade(seg(p, 0.15, 0.5))
        out.glow = fade(seg(p, 0.3, 0.8))
        // The pill and the readings rise in on the even curve, their opacity with them.
        out.line = fade(seg(p, 0.5, 0.82))
        out.rows = fade(seg(p, 0.6, 0.92))
        // The picture's cable, dash and bay (arriving: the dash runs in and the bay fills; leaving: neither).
        let plugFrom = 0.4, plugTo = 0.68
        out.plug = ease(seg(p, plugFrom, plugTo))
        let charge = into && p < 1 ? seg(p, plugFrom + 0.18, plugTo + 0.14) : .nan
        out.charge = charge > 0 && charge < 1 ? charge : nil
        out.fill = fill.at(p, into: into, level: level)
        out.photo = 1 - fade(seg(p, 0.12, 0.45))
        out.glide = ease(seg(p, 0, 0.62))
        out.number = ease(seg(p, 0.05, 0.6))
        out.numbers = numberCrossfade(p)
        return out
    }

    /// Widgets' takeover at progress p (styleWidgets): its height share, its own fade and drop, then its parts.
    public struct WidgetsParts: Equatable, Sendable {
        /// The share of the takeover's height shown (widgetsHeight).
        public var height: Double = 1
        /// The whole view's opacity; it sits 16 pt above its place by (1 - whole).
        public var whole: Double = 1
        /// The stage (picture, percentage and charge bar together), the percentage within it, the floor glow and track.
        public var stage: Double = 1
        public var percent: Double = 1
        public var glow: Double = 1
        /// The pill (rising 8 pt) and the readings (rising 12 pt).
        public var line: Double = 1
        public var rows: Double = 1
        public var plug: Double = 1
        public var charge: Double?
        public var fill: Double = 0
        public var holdPulse = false
        public init() {}
        public static let rest = WidgetsParts()
    }

    /// The takeover's height share at p: it opens first, then its parts arrive, on the even curve both ways.
    public static func widgetsHeight(_ p: Double) -> Double { fade(seg(p, 0, 0.45)) }

    public static func widgets(_ p: Double, into: Bool, level: Double?, fill: Fill) -> WidgetsParts {
        var out = WidgetsParts()
        out.height = widgetsHeight(p)
        out.whole = fade(seg(p, 0, 0.35))
        out.stage = fade(seg(p, 0.18, 0.5))
        out.percent = fade(seg(p, 0.35, 0.65))
        out.glow = fade(seg(p, 0.4, 0.8))
        out.line = fade(seg(p, 0.3, 0.6))
        out.rows = fade(seg(p, 0.55, 0.9))
        let plugFrom = 0.45, plugTo = 0.72
        out.plug = ease(seg(p, plugFrom, plugTo))
        let charge = into && p < 1 ? seg(p, plugFrom + 0.18, plugTo + 0.14) : .nan
        out.charge = charge > 0 && charge < 1 ? charge : nil
        out.fill = fill.at(p, into: into, level: level)
        return out
    }

    /// One top area's change over time (ChargeTransition.Clean's change, run and settle).
    public struct Run: Equatable, Sendable {
        /// A change was started and not settled since (it may have reached its end: then it rests, or fades the bay's light).
        public private(set) var active = false
        /// Where the change began (its progress then), where it goes, when it began and how long it takes (ms).
        public private(set) var from: Double = 0
        public private(set) var to: Double = 0
        public private(set) var startMs: Int64 = 0
        public private(set) var durationMs: Int64 = 1
        private var fill = Fill()
        /// The battery's percent at the change's start: the bay's light after the arrival fades from it.
        private var level: Double?

        public init() {}

        /// Arriving (toward charging).
        public var arriving: Bool { to == 1 }

        /// The arrival or leaving is still moving at nowMs.
        public func moving(_ nowMs: Int64) -> Bool { active && nowMs < startMs + durationMs }

        /// Something still changes on screen at nowMs: the move, or after an arrival the bay's light fading.
        public func animating(_ nowMs: Int64) -> Bool { active && nowMs < endMs }

        /// When the change, with any fade of the bay's light after it, is over.
        public var endMs: Int64 { startMs + durationMs + (arriving ? ChargeTransition.FILL_FADE_MS : 0) }

        /// The progress at nowMs (the target once it has arrived).
        public func progress(_ nowMs: Int64) -> Double {
            guard moving(nowMs) else { return to }
            let t = Double(max(0, nowMs - startMs)) / Double(durationMs)
            return from + (to - from) * max(0, min(1, t))
        }

        /// What the bay has lit now (Fill's turn reads it: the arrival's fill, or its fade after the arrival).
        public func litNow(_ nowMs: Int64, level: Double?) -> Double {
            guard active else { return 0 }
            if moving(nowMs) { return fill.at(progress(nowMs), into: arriving, level: level) }
            return bayFade(nowMs) ?? 0
        }

        /// The bay's light fading after an arrival (fadeFill: from the percent to none on the even curve), or nil.
        func bayFade(_ nowMs: Int64) -> Double? {
            guard active, arriving, !moving(nowMs), nowMs < endMs, let level, !level.isNaN else { return nil }
            let t = Double(nowMs - startMs - durationMs) / Double(ChargeTransition.FILL_FADE_MS)
            return max(0, min(100, level)) / 100 * (1 - ChargeTransition.fade(max(0, min(1, t))))
        }

        /// Plays a change toward charging (true) or parked from where the area is: a change under way turns back from
        /// its progress, one at rest starts from the other end.
        public mutating func change(toCharging: Bool, nowMs: Int64, level: Double?, inMs: Int64 = ChargeTransition.IN_MS,
                                    outMs: Int64 = ChargeTransition.OUT_MS) {
            let lit = litNow(nowMs, level: level)
            let p = moving(nowMs) ? progress(nowMs) : (toCharging ? 0 : 1)
            let target: Double = toCharging ? 1 : 0
            fill.turn(p, into: toCharging, lit: lit, level: level)
            from = p
            to = target
            startMs = nowMs
            durationMs = max(1, Int64((Double(toCharging ? inMs : outMs) * abs(target - p)).rounded()))
            self.level = level
            active = true
        }

        /// Ends a change where it is going, at once (any other change, animations off): every part at rest.
        public mutating func settle() { active = false }

        /// The parts at nowMs, or nil at rest (no change on screen). `level` is the battery's percent now.
        public func parts(_ nowMs: Int64, level: Double?) -> CleanParts? {
            guard active else { return nil }
            if moving(nowMs) {
                let p = progress(nowMs)
                var out = ChargeTransition.clean(p, into: arriving, level: level, fill: fill)
                // The pulse waits for the arrival. Leaving from rest it was running and runs on under the fade; turned back
                // mid-arrival it never started, and stays held.
                out.holdPulse = arriving || from < 1
                return out
            }
            guard let fade = bayFade(nowMs) else { return nil }
            var out = CleanParts.charging
            out.fill = fade
            return out
        }

        /// Widgets' takeover at nowMs, or nil at rest (WidgetsParts; a change made with the WIDGETS_ durations).
        public func widgetsParts(_ nowMs: Int64, level: Double?) -> WidgetsParts? {
            guard active else { return nil }
            if moving(nowMs) {
                var out = ChargeTransition.widgets(progress(nowMs), into: arriving, level: level, fill: fill)
                out.holdPulse = arriving || from < 1
                return out
            }
            guard let fade = bayFade(nowMs) else { return nil }
            var out = WidgetsParts.rest
            out.fill = fade
            return out
        }
    }
}
