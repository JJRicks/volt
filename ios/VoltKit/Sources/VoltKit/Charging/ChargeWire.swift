// Ports of the animated charging picture's Android-free logic: ChargeWire.java (the cable's path by arc length, the
// procedural cells and the dark panel, in the cut-out's pixels), ChargeWirePulses.java (the pulses and landings as pure
// functions of time, the mode with its band, the animation clock under a duration scale, the schedule that carries the
// phase across a change of mode, the cells' light and the glow's rings) and ChargeWireComet.java (each pulse's layers as
// strokes and soft stamps handed to a sink, with no drawing here). The view asks for the state at a time and draws it;
// nothing reads a clock. Values through hypot, exp, log, cos or pow may differ from the JDK's in the last bit (see the
// PR); everything else is Java's arithmetic in Java's order.
import Foundation

// MARK: - ChargeWire

public final class ChargeWire {
    /// The lead-in inside the plug and the least straight run past the picture's edge (cut-out pixels).
    public static let LEAD = 18.0, EXT = 320.0
    /// The arc-length table's greatest step.
    public static let STEP = 2.0
    /// The cells: 8 staggered rows of 16 and 15, their tops squashed to SQUASH.
    public static let COLUMNS = 16, ROWS = 8
    public static let SQUASH = 0.57
    /// The short wall under each top.
    public static let WALL = 3.4 * (1 - SQUASH * SQUASH).squareRoot() / (1 - 0.4 * 0.4).squareRoot()
    /// The lit cells light in half-pitch columns, connector side first.
    public static let HALF_COLUMNS = COLUMNS * 2

    public let model: ChargeWireModels.Model
    public let ext: Double
    public let length, cableStart: Double
    public let step: Double
    public let count: Int
    public let xs, ys: [Float]
    public let cellCount: Int
    public let cellX, cellY: [Float]
    public let cellRow, cellColumn: [Int]
    public let rx, ry, wall: Float
    /// Each row's top centre line, back row first.
    public let rowY: [Float]

    public convenience init(_ model: ChargeWireModels.Model) { self.init(model, ext: Self.EXT) }

    public init(_ model: ChargeWireModels.Model, ext extIn: Double) {
        self.model = model
        let ext = chMax(Self.EXT, extIn)
        self.ext = ext
        let bez = model.wire
        let first = bez[0], last = bez[bez.count - 1]
        let t0x = first[2] - first[0], t0y = first[3] - first[1], t0 = hypot(t0x, t0y)
        let t1x = last[6] - last[4], t1y = last[7] - last[5], t1 = hypot(t1x, t1y)
        let leadX = first[0] - Self.LEAD * t0x / t0, leadY = first[1] - Self.LEAD * t0y / t0
        let extX = last[6] + ext * t1x / t1, extY = last[7] + ext * t1y / t1
        let perSegment = 2000
        let n = 2 + bez.count * perSegment + 1
        var px = [Double](repeating: 0, count: n), py = [Double](repeating: 0, count: n), acc = [Double](repeating: 0, count: n)
        var k = 0
        px[k] = leadX; py[k] = leadY; k += 1
        px[k] = first[0]; py[k] = first[1]; k += 1
        for s in bez {
            for i in 1...perSegment {
                let t = Double(i) / Double(perSegment), u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                let x: Double = a * s[0] + b * s[2] + c * s[4] + d * s[6]
                let y: Double = a * s[1] + b * s[3] + c * s[5] + d * s[7]
                px[k] = x; py[k] = y
                k += 1
            }
        }
        px[k] = extX; py[k] = extY; k += 1
        for i in 1..<k { acc[i] = acc[i - 1] + hypot(px[i] - px[i - 1], py[i] - py[i - 1]) }
        length = acc[k - 1]
        cableStart = acc[1]
        count = Int((length / Self.STEP).rounded(.up)) + 1
        step = length / Double(count - 1)
        var xs = [Float](repeating: 0, count: count), ys = [Float](repeating: 0, count: count)
        var j = 0
        for i in 0..<count {
            let s = chMin(length, Double(i) * step)
            while j < k - 2 && acc[j + 1] < s { j += 1 }
            let span = acc[j + 1] - acc[j], f = span > 0 ? (s - acc[j]) / span : 0
            xs[i] = Float(px[j] + f * (px[j + 1] - px[j]))
            ys[i] = Float(py[j] + f * (py[j + 1] - py[j]))
        }
        self.xs = xs; self.ys = ys

        // The cells, inside the box less 1 px: back row first, so front rows overlap it.
        let box = model.cells
        let x0 = box[0] + 1, y0 = box[1] + 1, x1 = box[2] - 1, y1 = box[3] - 1
        let pitch = (x1 - x0) / Double(Self.COLUMNS), radius = pitch / 2 - 0.9, squash = radius * Self.SQUASH
        let rowPitch = ((y1 - y0) - 2 * squash - Self.WALL - 1) / Double(Self.ROWS - 1)
        rx = Float(radius); ry = Float(squash); wall = Float(Self.WALL)
        cellCount = Self.ROWS / 2 * Self.COLUMNS + Self.ROWS / 2 * (Self.COLUMNS - 1)
        var cellX: [Float] = [], cellY: [Float] = [], cellRow: [Int] = [], cellColumn: [Int] = [], rowY: [Float] = []
        for r in 0..<Self.ROWS {
            let stagger = r % 2 == 1 ? pitch / 2 : 0, cy = y0 + squash + 0.5 + Double(r) * rowPitch
            let across = r % 2 == 1 ? Self.COLUMNS - 1 : Self.COLUMNS
            rowY.append(Float(cy))
            for i in 0..<across {
                let cx = x0 + pitch / 2 + stagger + Double(i) * pitch
                cellX.append(Float(cx)); cellY.append(Float(cy)); cellRow.append(r)
                let column = Int(ChargeViewJava.round((cx - x0) / (pitch / 2))) - 1
                cellColumn.append(column >= 0 && column < Self.HALF_COLUMNS ? column : 0)
            }
        }
        self.cellX = cellX; self.cellY = cellY; self.cellRow = cellRow; self.cellColumn = cellColumn; self.rowY = rowY
    }

    /// The point at arc length s (clamped to the path).
    public func point(_ s: Double) -> (Float, Float) {
        let u = chMax(0, chMin(length, s)) / step
        let i = Swift.min(count - 2, ChargeViewJava.int(u.rounded(.down)))
        let f = Float(chMin(1, u - Double(i)))
        let x: Float = xs[i] + f * (xs[i + 1] - xs[i])
        let y: Float = ys[i] + f * (ys[i + 1] - ys[i])
        return (x, y)
    }

    /// x at arc length s; outside the path it continues the end's slope.
    public func xAt(_ s: Double) -> Float {
        let u = s / step
        if u <= 0 { return Float(Double(xs[0]) + u * Double(xs[1] - xs[0])) }
        if u >= Double(count - 1) {
            let beyond = u - Double(count - 1)
            return Float(Double(xs[count - 1]) + beyond * Double(xs[count - 1] - xs[count - 2]))
        }
        let i = ChargeViewJava.int(u.rounded(.down))
        return Float(Double(xs[i]) + (u - Double(i)) * Double(xs[i + 1] - xs[i]))
    }

    /// The table index of the first sample strictly after arc length s.
    public func after(_ s: Double) -> Int { Swift.max(0, Swift.min(count, ChargeViewJava.int((s / step).rounded(.down)) + 1)) }

    public func panelTop() -> Double { model.cells[1] - model.panelAbove }
    public func panelBottom() -> Double { model.cells[3] + model.panelBelow }
    public func panelRight() -> Double { model.cells[2] + model.panelRight }
    /// The panel's leaning left edge at y.
    public func panelLeft(_ y: Double) -> Double {
        let top = panelTop(), bottom = panelBottom()
        return model.cells[0] - model.panelLeftTop - (model.panelLeftBottom - model.panelLeftTop) * (y - top) / (bottom - top)
    }
}

// MARK: - ChargeWirePulses

public enum ChargeWirePulses {
    public static let FAST_WATTS = 200.0
    public static let UP_WATTS = 205.0, DOWN_WATTS = 195.0
    public static let SLOTS = 5
    public static let MAX_LANDS = 8
    public static let LAND_SPAN = 2.5
    public static let ATTACK = 0.10

    /// One mode's timing (seconds; the trail as a share of a trip's time).
    public final class Mode: Sendable, CustomStringConvertible {
        public let name: String
        public let trip, period, trail, sweep, decay: Double
        /// The landing curve's highest value (exp: within 1e-9 of the JDK's).
        public let peak: Double
        init(_ name: String, _ trip: Double, _ period: Double, _ trail: Double, _ sweep: Double, _ decay: Double) {
            self.name = name; self.trip = trip; self.period = period; self.trail = trail; self.sweep = sweep; self.decay = decay
            var m = 0.0, x = 0.0
            while x < 2 { m = chMax(m, ChargeWirePulses.landing(x, decay)); x += 0.002 }
            peak = m
        }
        /// How long a pulse stays on the cable: its trip, then a moment while its lit trail runs into the plug.
        public func onCable() -> Double { 1 + trail * 1.2 / trip }
        public var description: String { name }
    }

    public static let STOCK = Mode("stock", 1.8, 2.3, 0.45, 0.40, 0.42)
    public static let FAST = Mode("fast", 1.1, 1.1 / 3, 0.35, 0.30, 0.30)

    /// The mode for a reported charging power (W); unknown power runs the single pulse.
    public static func mode(_ watts: Double?) -> Mode { watts != nil && watts! >= FAST_WATTS ? FAST : STOCK }
    /// The mode once one runs: the other only past the band; unknown power runs the single pulse.
    public static func mode(_ running: Mode?, _ watts: Double?) -> Mode {
        guard let running else { return mode(watts) }
        guard let watts, watts >= DOWN_WATTS else { return STOCK }
        if watts >= UP_WATTS { return FAST }
        return running
    }

    /// The system's animation speed as a divisor of the animation's time: the scale, or 1 where it is 0 or unknown.
    /// (iOS has no animator duration scale; the app passes 1. A scale of 0 runs at normal speed, as Java's does: the view
    /// stops the pulses itself under Reduce Motion, as ChargeWireView does with Ui.motionEnabled.)
    public static func timeScale(_ scale: Float) -> Double { scale > 0 && !scale.isInfinite ? Double(scale) : 1 }

    /// The animation's time (s) from the frame clock (ms) under a duration scale that can change while it runs.
    public struct Clock: Sendable {
        private var fromMs: Int64 = 0
        private var fromSeconds = 0.0
        public private(set) var divisor = 1.0
        public private(set) var startedMs: Int64 = 0
        public init() {}
        public mutating func start(_ nowMs: Int64, _ scale: Float) { fromMs = nowMs; startedMs = nowMs; fromSeconds = 0; divisor = ChargeWirePulses.timeScale(scale) }
        public mutating func rescale(_ nowMs: Int64, _ scale: Float) {
            let next = ChargeWirePulses.timeScale(scale)
            if next == divisor { return }
            fromSeconds = seconds(nowMs); fromMs = nowMs; divisor = next
        }
        public func seconds(_ nowMs: Int64) -> Double { fromSeconds + Double(nowMs - fromMs) / 1000.0 / divisor }
    }

    /// How brightly a landing x seconds ago lights the cells.
    public static func landing(_ x: Double, _ decay: Double) -> Double {
        if x < 0 { return 0 }
        return (1 - exp(-x / ATTACK)) * exp(-x / decay)
    }
    /// A touch of acceleration into the plug.
    public static func easeIn(_ p: Double) -> Double { p * p * 0.3 + p * 0.7 }
    /// Brightness along a comet layer, 1 at the head to 0 at its tail's end.
    public static func easeOut(_ u: Double, _ k: Double) -> Double { 0.5 + 0.5 * cos(Double.pi * pow(u, k)) }

    /// The state at one time: the pulses on the cable and the landings still lighting the cells.
    public struct State: Sendable {
        public internal(set) var pulses = 0
        public internal(set) var number = [Int64](repeating: 0, count: SLOTS)
        public internal(set) var progress = [Double](repeating: 0, count: SLOTS)
        public internal(set) var mode = [Mode?](repeating: nil, count: SLOTS)
        public internal(set) var lands = 0
        public internal(set) var since = [Double](repeating: 0, count: MAX_LANDS)
        public internal(set) var landMode = [Mode?](repeating: nil, count: MAX_LANDS)
        public init() {}
    }

    /// The state at t seconds: pulse n leaves the right edge at n periods and lands a trip later.
    public static func state(_ t: Double, _ m: Mode, _ out: inout State) {
        out.pulses = 0; out.lands = 0
        add(t, m, 0, Int64.min, Int64.max, &out)
    }

    static func floorLong(_ x: Double) -> Int64 {
        let f = x.rounded(.down)
        if f.isNaN { return 0 }
        if f >= 9.223372036854775807e18 { return Int64.max }
        if f <= -9.223372036854775808e18 { return Int64.min }
        return Int64(f)
    }

    static func add(_ t: Double, _ m: Mode, _ origin: Double, _ first: Int64, _ last: Int64, _ out: inout State) {
        let hi = Swift.min(last, floorLong((t - origin) / m.period))
        let lo = Swift.max(first, floorLong((t - origin - m.trip - LAND_SPAN) / m.period))
        if lo > hi { return }
        var n = lo
        while true {
            let start = origin + Double(n) * m.period, p = (t - start) / m.trip
            if p >= 0 && p <= m.onCable() && out.pulses < SLOTS {
                out.number[out.pulses] = n; out.progress[out.pulses] = p; out.mode[out.pulses] = m; out.pulses += 1
            }
            let x = t - (start + m.trip)
            if x >= 0 && x < LAND_SPAN && out.lands < MAX_LANDS { out.landMode[out.lands] = m; out.since[out.lands] = x; out.lands += 1 }
            if n == hi { break }
            n += 1
        }
    }

    /// The pulses over time as the reported power changes: a switch carries the phase over (see ChargeWirePulses.java).
    public struct Schedule: Sendable {
        static let RUNS = 4
        private var mode = [Mode?](repeating: nil, count: RUNS)
        private var origin = [Double](repeating: 0, count: RUNS)
        private var first = [Int64](repeating: 0, count: RUNS), last = [Int64](repeating: 0, count: RUNS)
        private var runs = 0
        public init() {}

        public mutating func reset() { runs = 0 }
        public var current: Mode? { runs == 0 ? nil : mode[runs - 1] }

        /// Follows the reported power at time t (seconds, never going back); returns the mode now running.
        @discardableResult public mutating func follow(_ watts: Double?, _ t: Double) -> Mode {
            let now = current, next = ChargeWirePulses.mode(now, watts)
            guard let now else { push(next, 0, Int64.min); return next }
            if next === now { return now }
            let r = runs - 1
            let lastN = floorLong((t - origin[r]) / now.period)
            if lastN < first[r] { runs -= 1 } else { last[r] = lastN }
            var start = t
            if runs > 0 {
                let q = runs - 1
                let left = origin[q] + Double(last[q]) * mode[q]!.period, lands = left + mode[q]!.trip
                start = chMax(t, chMax(left + next.period, lands + next.period - next.trip))
            }
            while runs > 0 && last[0] != Int64.max && t > origin[0] + Double(last[0]) * mode[0]!.period + mode[0]!.trip + LAND_SPAN { drop() }
            push(next, start, 0)
            return next
        }

        /// The state at time t, from every run still on screen.
        public func state(_ t: Double, _ out: inout State) {
            out.pulses = 0; out.lands = 0
            for r in 0..<runs { ChargeWirePulses.add(t, mode[r]!, origin[r], first[r], last[r], &out) }
        }

        private mutating func push(_ m: Mode, _ o: Double, _ firstN: Int64) {
            if runs == Self.RUNS { drop() }
            mode[runs] = m; origin[runs] = o; first[runs] = firstN; last[runs] = Int64.max; runs += 1
        }
        private mutating func drop() {
            for r in stride(from: 1, to: runs, by: 1) { mode[r - 1] = mode[r]; origin[r - 1] = origin[r]; first[r - 1] = first[r]; last[r - 1] = last[r] }
            runs -= 1
        }
    }

    public static func slot(_ n: Int64) -> Int { Int(((n % Int64(SLOTS)) + Int64(SLOTS)) % Int64(SLOTS)) }
    public static func head(_ length: Double, _ progress: Double) -> Double { length * (1 - easeIn(progress)) }
    public static func headVisible(_ progress: Double) -> Double { chMax(0, chMin(1, (1 - progress) / 0.04)) }
    public static func trail(_ length: Double, _ m: Mode) -> Double { length / m.trip * m.trail }

    /// Each half-pitch column's light (0..1, connector side first); returns the pack's overall light.
    public static func cells(_ s: State, _ m: Mode, _ levels: inout [Float]) -> Double {
        let columns = levels.count
        var energy = 0.0
        for c in 0..<columns { levels[c] = 0 }
        for i in 0..<s.lands {
            let x = s.since[i]
            let lm = s.landMode[i] ?? m
            let step = lm.sweep / Double(columns)
            energy = chMax(energy, landing(x, lm.decay) / lm.peak)
            for c in 0..<columns {
                levels[c] = Float(chMax(Double(levels[c]), chMin(1, landing(x - Double(c) * step, lm.decay) / lm.peak)))
            }
        }
        return chMin(1, energy)
    }

    /// The glow's rings, outermost first, in sigmas outside the glow stroke's edge.
    public static let GLOW_Z: [Double] = [2.2, 1.2, 0.3, -0.6, -1.5]

    /// The glow's nested strokes: each ring's half-width and the blurred profile just inside it; returns the count.
    public static func glowRings(_ width: Double, _ sigma: Double, _ half: inout [Double], _ profile: inout [Double]) -> Int {
        var n = 0
        for z in GLOW_Z {
            let h = width / 2 + sigma * z
            if h < 0.5 { break }
            half[n] = h; n += 1
        }
        for k in 0..<n {
            let inner = k + 1 < n ? half[k + 1] : 0, mid = (half[k] + inner) / 2
            profile[k] = blurred(mid, width, sigma)
        }
        return n
    }

    /// A stroke width wide blurred by sigma: its opacity at distance d from its centre line.
    public static func blurred(_ d: Double, _ width: Double, _ sigma: Double) -> Double {
        ChargePercentShade.phi((width / 2 - d) / sigma) - ChargePercentShade.phi((-width / 2 - d) / sigma)
    }

    /// Each ring's opacity so that drawn over each other they build peak times the blurred profile in every band.
    public static func glowAlphas(_ peak: Double, _ profile: [Double], _ n: Int, _ alpha: inout [Double]) {
        var below = 0.0
        for k in 0..<n {
            let target = chMax(below, chMin(1, peak * profile[k]))
            alpha[k] = below >= 1 ? 0 : 1 - (1 - target) / (1 - below)
            below = target
        }
    }
}

// MARK: - ChargeWireComet

/// What the view draws for the comets: pieces of the cable, a round front, soft glow stamps.
public protocol ChargeWireCometSink: AnyObject {
    /// The cable from arc length s0 to s1 as a solid stroke of this colour (with its opacity) and width.
    func piece(_ s0: Double, _ s1: Double, _ argb: UInt32, _ width: Float)
    /// The comet's round front at arc length s: a half disc of this radius, ahead of it.
    func cap(_ s: Double, _ argb: UInt32, _ radius: Float)
    /// A glow layer's soft stamp centred on the cable at arc length s, at this overall opacity (0..1).
    func glow(_ s: Double, _ layer: Int, _ alpha: Float)
}

public final class ChargeWireComet {
    public static let HALO: Float = 44, BLUR: Float = 11, HEAD: Float = 30
    public static let GRADIENT_STOPS = 24
    public static let REACH = Double(HALO) / 2.0 + Double(BLUR) * ChargeWirePulses.GLOW_Z[0]
    public static let STAMP_SPACING = 0.7
    public static let STAMP_TABLE = 64
    static let BAYER = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

    /// A glow layer's stamp as a side x side image (ARGB, unpremultiplied), dithered so it has no 8-bit steps.
    public static func stampPixels(_ layer: Layer, _ argb: UInt32, _ side: Int) -> [UInt32] {
        var out = [UInt32](repeating: 0, count: side * side)
        let rgb = argb & 0xFFFFFF
        let c = Double(side) / 2.0
        for y in 0..<side {
            for x in 0..<side {
                let r = hypot(Double(x) + 0.5 - c, Double(y) + 0.5 - c) / c * layer.radius
                let v = layer.stamp(r) * 255
                let a = ChargeViewJava.int((v + (Double(BAYER[(y & 3) * 4 + (x & 3)]) + 0.5) / 16.0).rounded(.down))
                out[y * side + x] = withAlpha(rgb, Swift.max(0, Swift.min(255, a)))
            }
        }
        return out
    }

    /// One layer of a pulse: a stroke along the cable, brightest at the head and fading out down its tail.
    public final class Layer {
        public let glow, head: Bool
        public let width: Float
        public let length: Double
        public let pieces: Int
        public internal(set) var colors = [UInt32](repeating: 0, count: GRADIENT_STOPS + 1)
        public let rings: Int
        public let half: [Double], profile: [Double]
        public let sigma, radius, spacing, centre: Double
        private var stampAlphas = [Float](repeating: 0, count: STAMP_TABLE + 1)

        init(_ glow: Bool, _ head: Bool, _ width: Float, _ length: Double, _ pieces: Int) {
            self.glow = glow; self.head = head; self.width = width; self.length = length; self.pieces = pieces
            var half = [Double](repeating: 0, count: ChargeWirePulses.GLOW_Z.count), profile = half
            rings = glow ? ChargeWirePulses.glowRings(Double(width), Double(BLUR), &half, &profile) : 0
            self.half = half; self.profile = profile
            if !glow { sigma = 0; radius = 0; spacing = 0; centre = 0; return }
            centre = ChargeWirePulses.blurred(0, Double(width), Double(BLUR))
            // The blurred stroke's half-maximum distance, by bisection; a Gaussian of the same half-maximum.
            var lo = 0.0, hi = Double(width) / 2 + 6 * Double(BLUR)
            let halfMax = ChargeWirePulses.blurred(0, Double(width), Double(BLUR)) / 2
            for _ in 0..<50 {
                let mid = (lo + hi) / 2
                if ChargeWirePulses.blurred(mid, Double(width), Double(BLUR)) > halfMax { lo = mid } else { hi = mid }
            }
            sigma = lo / (2 * log(2.0)).squareRoot()
            radius = chMin(3 * sigma, REACH)
            spacing = sigma * STAMP_SPACING
            let reach = Int((radius / spacing).rounded(.up))
            var g: [Double] = []
            for k in -reach...reach { g.append(stampAt(Double(abs(k)) * spacing)) }
            for i in 0...STAMP_TABLE {
                let target = chMin(0.999, Double(i) / Double(STAMP_TABLE))
                var a0 = 0.0, a1 = 1.0
                for _ in 0..<40 {
                    let a = (a0 + a1) / 2
                    var clear = 1.0
                    for v in g { clear *= 1 - a * v }
                    if 1 - clear < target { a0 = a } else { a1 = a }
                }
                stampAlphas[i] = Float(a1)
            }
        }

        private func stampAt(_ r: Double) -> Double {
            if !glow || r >= radius { return 0 }
            let edge = exp(-radius * radius / (2 * sigma * sigma))
            return chMax(0, (exp(-r * r / (2 * sigma * sigma)) - edge) / (1 - edge))
        }
        /// A stamp's opacity at distance r from its centre (1 at the centre, 0 from its radius out).
        public func stamp(_ r: Double) -> Double { stampAt(r) }

        /// The opacity a stamp gets for the band's centre to show at opacity target (0..1).
        public func stampAlpha(_ target: Double) -> Float {
            let f = chMax(0, chMin(1, target)) * Double(STAMP_TABLE)
            let i = Swift.min(STAMP_TABLE - 1, ChargeViewJava.int(f))
            return Float(Double(stampAlphas[i]) + Double(stampAlphas[i + 1] - stampAlphas[i]) * (f - Double(i)))
        }

        /// The colour at u (0 head to 1 tail), between the table's stops.
        public func colorAt(_ u: Double) -> UInt32 {
            let f = chMax(0, chMin(1, u)) * Double(GRADIENT_STOPS)
            let i = Swift.min(GRADIENT_STOPS - 1, ChargeViewJava.int(f))
            return ChargeWireComet.mix(colors[i], colors[i + 1], Float(f - Double(i)))
        }
    }

    public let layers: [Layer]

    /// The layers for a cable this wide, coloured for the page: the glow's green, the lit cable's, the head's body from
    /// its front to its back, its near-white core, and the glow's strength.
    public init(cableWidth: Float, glowGreen: UInt32, litCable: UInt32, bodyHead: UInt32, bodyTail: UInt32, core: UInt32, glowShare: Float) {
        layers = [Layer(true, false, Self.HALO, 0.55, 8), Layer(true, false, Self.HALO * 0.55, 0.85, 8), Layer(false, false, cableWidth, 1, 14),
                  Layer(false, true, cableWidth * 1.22, 2.4, 6), Layer(false, true, cableWidth * 0.8, 1.5, 4)]
        let fades: [[Double]] = [[0.46, 1.1], [0.50, 1.25], [0.90, 1.5], [0.92, 1.15], [1, 1.2]]
        for j in layers.indices {
            for k in 0...Self.GRADIENT_STOPS {
                let u = Float(k) / Float(Self.GRADIENT_STOPS)
                let base: UInt32 = j < 2 ? glowGreen : j == 2 ? litCable : j == 3 ? Self.mix(bodyHead, bodyTail, ChargeViewJava.min(1, u * 2)) : core
                let alpha = fades[j][0] * ChargeWirePulses.easeOut(Double(u), fades[j][1]) * (j < 2 ? Double(glowShare) : 1)
                layers[j].colors[k] = Self.withAlpha(base, Int(ChargeViewJava.round(255 * alpha)))
            }
        }
    }

    /// Hands the sink every stroke of the pulses in state; returns how many it drew. The cable keeps its full opacity
    /// up to x = fadeStart (cut-out pixels) and fades to nothing at fadeEnd (both infinite: no fade).
    @discardableResult
    public func draw(_ w: ChargeWire, _ state: ChargeWirePulses.State, _ mode: ChargeWirePulses.Mode, _ fadeStart: Double, _ fadeEnd: Double,
                     _ sink: ChargeWireCometSink) -> Int {
        let length = w.length
        var drawn = 0
        for p in 0..<state.pulses {
            let progress = state.progress[p]
            let trail = ChargeWirePulses.trail(length, state.mode[p] ?? mode)
            let head = ChargeWirePulses.head(length, progress), visible = ChargeWirePulses.headVisible(progress)
            for (j, layer) in layers.enumerated() {
                let len = layer.head ? Double(Self.HEAD) * layer.length : trail * layer.length
                let a = chMax(0, head), b = chMin(length, head + len)
                if b - a <= 0.01 || (layer.head && visible <= 0) { continue }
                let x1 = w.xAt(head)
                let span = ChargeViewJava.max(0.01, w.xAt(head + len) - x1)
                let fade = layer.head ? visible : 1
                if layer.glow {
                    let first = head < 0 ? ChargeViewJava.int((-head / layer.spacing).rounded(.up)) : 0
                    var k = first
                    while true {
                        let at = head + Double(k) * layer.spacing
                        if at > b + 1e-9 { break }
                        k += 1
                        if at < a - 1e-9 { continue }
                        let x = w.xAt(at)
                        let color = layer.colorAt(Double((x - x1) / span))
                        let peak = Double(color >> 24) / 255.0 * fade * Self.fadeAt(Double(x), fadeStart, fadeEnd)
                        if peak <= 0.002 { continue }
                        let alpha = layer.stampAlpha(peak * layer.centre)
                        if alpha * 255 < 0.5 { continue }
                        sink.glow(at, j, alpha); drawn += 1
                    }
                    continue
                }
                for k in 0..<layer.pieces {
                    let s0 = chMax(a, head + len * Double(k) / Double(layer.pieces)), s1 = chMin(b, head + len * Double(k + 1) / Double(layer.pieces))
                    if s1 - s0 <= 0.01 { continue }
                    let mid = w.xAt((s0 + s1) / 2)
                    let color = layer.colorAt(Double((mid - x1) / span))
                    let peak = Double(color >> 24) / 255.0 * fade * Self.fadeAt(Double(mid), fadeStart, fadeEnd)
                    if peak <= 0.002 { continue }
                    let front = s0 <= a + 0.01 && a > 0
                    let alpha = Int(ChargeViewJava.round(255 * peak))
                    sink.piece(s0, s1, Self.withAlpha(color, alpha), layer.width); drawn += 1
                    if front { sink.cap(a, Self.withAlpha(color, alpha), layer.width / 2); drawn += 1 }
                }
            }
        }
        return drawn
    }

    /// The cable's opacity at x: full to fadeStart, a smooth fade to nothing at fadeEnd.
    public static func fadeAt(_ x: Double, _ fadeStart: Double, _ fadeEnd: Double) -> Double {
        if !(x > fadeStart) { return 1 }
        if x >= fadeEnd { return 0 }
        let u = (x - fadeStart) / (fadeEnd - fadeStart)
        return 1 - u * u * (3 - 2 * u)
    }

    /// An ARGB colour with this opacity (0-255).
    public static func withAlpha(_ argb: UInt32, _ alpha: Int) -> UInt32 { UInt32(Swift.max(0, Swift.min(255, alpha))) << 24 | (argb & 0xFFFFFF) }

    /// Between two ARGB colours, channel by channel (t 0 to 1).
    public static func mix(_ a: UInt32, _ b: UInt32, _ t: Float) -> UInt32 {
        var out: UInt32 = 0
        for shift in stride(from: 0, to: 32, by: 8) {
            let ca = Int((a >> UInt32(shift)) & 255), cb = Int((b >> UInt32(shift)) & 255)
            let channel: Float = Float(ca) + Float(cb - ca) * t
            out |= UInt32(truncatingIfNeeded: ChargeViewJava.round(channel)) << UInt32(shift)
        }
        return out
    }
}
