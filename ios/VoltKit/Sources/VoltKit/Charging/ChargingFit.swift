// Ports of the charging picture's fit rules: ChargingFit.java (how Clean's charging view shares its fixed-height slot),
// ChargePictureFit.java (the percentage over a charging picture, and the picture under it), ChargePercentShade.java
// (the halo or cut-off behind the number), ChargeFolded.java and ChargeWireModels.java (the per-model picture tables and
// their placement) and ChargeTrackShape.java (the track's fill and limit tick). Pure: the view measures its text and
// slot (pixels) and passes them in with the density; nothing here draws. Floats stay floats and doubles doubles, in
// Java's order, so the answers are Java's bit for bit (ios/Parity/charging-views-v1.json). Text is never given a scale
// factor here: where the slot is short the plan picks the line's shorter form or lets it make way, and the percentage's
// size is the plan's (Java's rule), never a shrink of words.
import Foundation

// MARK: - ChargingFit

public enum ChargingFit {
    /// The track's thickness and how far the limit's tick reaches above and below it (dp).
    public static let TRACK_DP = 7, TICK_DP = 4
    /// How far the track stops short of the stage's sides (dp), so the held mark stays whole at 0 and 100%.
    public static let TRACK_END_DP = 3
    /// How far the charge bar's view reaches below the stage's foot (dp).
    public static let BAR_BELOW_DP = 6
    /// The space between the line and the stage (dp).
    public static let LINE_GAP_DP = 4
    /// The space between the scooter's wheels and the track (dp).
    public static let PHOTO_GAP_DP = 8
    /// The space between the track and the readings: 24 dp, closing to 12 dp on a short slot.
    public static let READINGS_GAP_DP = 24, READINGS_GAP_MIN_DP = 12
    /// The photo's least height (dp); below it the photo does not show.
    public static let PHOTO_MIN_DP = 40
    /// Clean's reading values: text size (sp), least height (dp), and the row width from which the tiles pair (dp).
    public static let VALUE_SP = 21, VALUE_MIN_DP = 28, PAIR_DP = 240
    /// The percentage's text size (sp, before the text scale).
    public static let PERCENT_SP = 60
    /// The pill: its text size (sp), padding above and below, at its start and end, and the bolt with its gap (dp).
    public static let LINE_SP: Float = 12.5
    public static let LINE_PAD_DP = 4, LINE_START_DP = 10, LINE_END_DP = 12, LINE_GLYPH_DP = 14, LINE_GLYPH_GAP_DP = 5
    /// The percentage keeps half its size while the line shows; without the line it may get as small as this share.
    public static let HALF_SCALE: Float = 0.5, PERCENT_MIN_SCALE: Float = 0.3
    /// The least share of its size the percentage takes over the readings once the track has made way.
    public static let PERCENT_TINY_SCALE: Float = 0.15
    /// The least height (dp) the percentage is drawn at; below it the percentage gives way.
    public static let PERCENT_LEAST_DP = 10
    /// A reading tile's inner space at its sides (dp), and Widgets' narrow tile's.
    public static let TILE_INSET_DP = 12, TILE_NARROW_INSET_DP = 6
    /// Widgets' reading tiles are narrow below this width (dp, times the text scale).
    public static let TILE_NARROW_DP = 170
    /// The least share of its size a Clean charging tile's label takes to stay on one line before it wraps (Java's
    /// TILE_LABEL_MIN_SCALE). Android's FittedLabel; kept as the Java's number, see the PR's differences.
    public static let TILE_LABEL_MIN_SCALE: Float = 0.85

    /// What the view shows, and how tall each part is (pixels).
    public struct Plan: Equatable, Sendable, CustomStringConvertible {
        /// The line shows; shortLine: as its one-line short form ("Charging").
        public let line, shortLine: Bool
        /// The percentage shows, at a share of its full size.
        public let percent: Bool
        public let percentScale: Float
        /// The stage's height (the percentage, the photo, the glow and the track); 0 with no stage.
        public let stageHeight: Int
        /// The photo's height in the stage; 0 when it does not show.
        public let photoHeight: Int
        /// The track shows along the stage's bottom.
        public let track: Bool
        /// The readings show, and the space above them.
        public let readings: Bool
        public let readingsGap: Int
        /// The height the kept short line and its gap take above the rest (a slowed pill's plan); 0 otherwise.
        public let kept: Int

        public var photo: Bool { photoHeight > 0 }

        /// The height the plan stacks to, given the heights it was made from and the line gap.
        public func stacked(_ lineHeight: Int, _ shortLineHeight: Int, _ lineGap: Int, _ readingsHeight: Int) -> Int {
            (line ? (shortLine ? shortLineHeight : lineHeight) + lineGap : 0) + stageHeight + (readings ? readingsGap + readingsHeight : 0)
        }

        /// Java's toString (the percent scale as Java prints a float).
        public var description: String {
            "line=\(line ? shortLine ? "short" : "full" : "none") percent=\(percent ? ChargeViewText.float(percentScale) : "0") stage=\(stageHeight) photo=\(photoHeight) track=\(track) readings=\(readings) gap=\(readingsGap)"
        }
    }

    /// A height at a share of its size, rounded down so a shrunk percentage never needs more than planned.
    public static func scaled(_ height: Int, _ scale: Float) -> Int { ChargeViewJava.int(Double(Float(height) * scale).rounded(.down)) }

    /// The percentage percentHeight pixels tall at full size can still be read at this share of it.
    public static func readable(_ percentHeight: Int, _ scale: Float, _ density: Float) -> Bool {
        let product: Float = Float(percentHeight) * scale + 1e-3
        return ChargeViewJava.int(Double(product).rounded(.down)) >= dp(PERCENT_LEAST_DP, density)
    }

    /// The plan with the line kept where keepLine (the slowed pill, which must not vanish on a short slot).
    public static func plan(_ inner: Int, _ lineHeight: Int, _ shortLineHeight: Int, _ percentHeight: Int, _ readingsHeight: Int,
                            _ density: Float, keepLine: Bool) -> Plan {
        let plain = plan(inner, lineHeight, shortLineHeight, percentHeight, readingsHeight, density)
        if !keepLine || plain.line { return plain }
        let shortens = shortLineHeight < lineHeight
        let brief = (shortens ? shortLineHeight : lineHeight) + dp(LINE_GAP_DP, density)
        let rest = plan(Swift.max(0, inner - brief), lineHeight, shortLineHeight, percentHeight, readingsHeight, density)
        return Plan(line: true, shortLine: shortens, percent: rest.percent, percentScale: rest.percentScale, stageHeight: rest.stageHeight,
                    photoHeight: rest.photoHeight, track: rest.track, readings: rest.readings, readingsGap: rest.readingsGap, kept: brief)
    }

    /// The plan for a slot inner pixels tall, with the line (as it wraps at the slot's width), its one-line short form,
    /// the full-size percentage and the readings row measured at the slot's width. See ChargingFit.java for the order in
    /// which things give way.
    public static func plan(_ innerIn: Int, _ lineHeight: Int, _ shortLineIn: Int, _ percentHeight: Int, _ readingsHeight: Int,
                            _ density: Float) -> Plan {
        let lineGap = dp(LINE_GAP_DP, density), gap = dp(READINGS_GAP_DP, density), gapMin = dp(READINGS_GAP_MIN_DP, density)
        let under = dp(TRACK_DP + TICK_DP + PHOTO_GAP_DP, density)
        let photoMin = dp(PHOTO_MIN_DP, density)
        let inner = Swift.max(0, innerIn)
        let shortLineHeight = Swift.min(shortLineIn, lineHeight)
        let shortens = shortLineHeight < lineHeight
        let full = lineHeight + lineGap, brief = shortLineHeight + lineGap

        if readingsHeight <= inner {
            // 1-4. The percentage at full size: the line with the readings' gap full, then closed up; then the short line.
            let tries: [(Int, Int, Bool)] = [(full, gap, false), (full, gapMin, false), (brief, gap, true), (brief, gapMin, true)]
            for t in tries {
                let stage = inner - t.0 - t.1 - readingsHeight
                if stage >= percentHeight + under { return staged(true, t.2 && shortens, 1, stage, under, photoMin, true, t.1) }
            }
            // 5. The percentage smaller, to half its size, under the short line.
            var stage = inner - brief - gapMin - readingsHeight
            var scale = share(stage - under, percentHeight)
            if scale >= HALF_SCALE { return staged(true, shortens, scale, stage, under, photoMin, true, gapMin) }
            // 6-7. Without the line: at most half, down to its smallest; the freed height goes to the photo.
            stage = inner - gapMin - readingsHeight
            scale = share(stage - under, percentHeight)
            if scale >= PERCENT_MIN_SCALE {
                return staged(false, false, ChargeViewJava.min(HALF_SCALE, scale), stage, under, photoMin, true, gapMin)
            }
            // 8. The track, the photo and the gap make way; the percentage stays over the readings, no larger than step 7's
            // smallest, and gives way below its least readable height.
            stage = inner - readingsHeight
            scale = ChargeViewJava.min(PERCENT_MIN_SCALE, share(stage, percentHeight))
            let shows = stage > 0 && readable(percentHeight, scale, density)
            return Plan(line: false, shortLine: false, percent: shows, percentScale: shows ? scale : 0, stageHeight: Swift.max(0, stage),
                        photoHeight: 0, track: false, readings: true, readingsGap: 0, kept: 0)
        }
        // 9. Not even the readings fit: they stay, from the slot's top.
        return Plan(line: false, shortLine: false, percent: false, percentScale: 0, stageHeight: 0, photoHeight: 0, track: false,
                    readings: true, readingsGap: 0, kept: 0)
    }

    /// Whether an optional extra under the readings (Home's estimate tip) fits: the plan with it gives up nothing the plan
    /// without it keeps but some of the stage's height.
    public static func extraFits(_ with: Plan, _ without: Plan) -> Bool {
        with.line == without.line && with.shortLine == without.shortLine && with.readingsGap >= without.readingsGap
            && with.percent == without.percent && with.percentScale >= without.percentScale
            && with.photo == without.photo && with.track == without.track && with.readings == without.readings
    }

    /// Where the percentage sits in a stage with no photo: the percentage and the track zone centred together.
    public static func noPhotoTop(_ stage: Int, _ percent: Int, _ under: Int) -> Int { Swift.max(0, (stage - percent - under) / 2) }

    /// The shortest stage that still shows a photo (its least height over the track zone), in pixels.
    public static func photoStage(_ density: Float) -> Int { dp(PHOTO_MIN_DP, density) + dp(TRACK_DP + TICK_DP + PHOTO_GAP_DP, density) }

    private static func staged(_ line: Bool, _ shortLine: Bool, _ scale: Float, _ stage: Int, _ under: Int, _ photoMin: Int,
                               _ readings: Bool, _ gap: Int) -> Plan {
        let photo = stage - under
        return Plan(line: line, shortLine: shortLine, percent: true, percentScale: scale, stageHeight: stage,
                    photoHeight: photo >= photoMin ? photo : 0, track: true, readings: readings, readingsGap: gap, kept: 0)
    }

    /// How a reading tile lays out its label row.
    public struct Tile: Equatable, Sendable {
        public let insetDp: Int
        public let icon: Bool
        /// The least share of its size the label takes to stay on one line (1: it wraps at its size).
        public let labelMinScale: Float
    }

    /// A reading tile widthDp wide at textScale. Clean's two charging tiles: no icon, the 12 dp inset; Widgets': below
    /// TILE_NARROW_DP times the text scale the icon goes and the inset is 6 dp.
    public static func tile(clean: Bool, _ widthDp: Float, _ textScale: Float) -> Tile {
        if clean { return Tile(insetDp: TILE_INSET_DP, icon: false, labelMinScale: TILE_LABEL_MIN_SCALE) }
        let narrow = widthDp < Float(TILE_NARROW_DP) * textScale
        return Tile(insetDp: narrow ? TILE_NARROW_INSET_DP : TILE_INSET_DP, icon: !narrow, labelMinScale: 1)
    }

    static func share(_ room: Int, _ height: Int) -> Float { height <= 0 ? 1 : Float(Swift.max(0, room)) / Float(height) }

    /// dp to pixels as Android rounds them: Math.round(value * density).
    public static func dp(_ value: Int, _ density: Float) -> Int { ChargeViewJava.round(Float(value) * density) }
}

// MARK: - ChargeWireModels (the animated pictures' table)

public enum ChargeWireModels {
    /// One model's animated picture, in its cut-out's own pixels.
    public struct Model: Sendable {
        public let key: String
        public let width, height: Int
        /// The cable's centre line: cubic Bézier segments {x0,y0, x1,y1, x2,y2, x3,y3}, from the plug's tip to the right edge.
        public let wire: [[Double]]
        /// The cells' box {left, top, right, bottom}.
        public let cells: [Double]
        public let panelAbove, panelBelow, panelRight, panelLeftTop, panelLeftBottom, panelRadius: Double
        public let cableWidth: Double
        /// Its width as a share of the content width and its centre's place across it.
        public let widthShare, centreShare: Double
        /// The tyres' gap above the track's top (dp).
        public let tyreGapDp: Double

        func renamed(_ key: String) -> Model {
            Model(key: key, width: width, height: height, wire: wire, cells: cells, panelAbove: panelAbove, panelBelow: panelBelow,
                  panelRight: panelRight, panelLeftTop: panelLeftTop, panelLeftBottom: panelLeftBottom, panelRadius: panelRadius,
                  cableWidth: cableWidth, widthShare: widthShare, centreShare: centreShare, tyreGapDp: tyreGapDp)
        }
    }

    public static let UT5_MAX = Model(key: "ut5max", width: 1438, height: 691,
                                      wire: [[412.0, 436.7, 565.67, 425.13, 719.33, 365.97, 873.0, 343.77],
                                             [873.0, 343.77, 1061.33, 316.55, 1249.67, 344.84, 1438.0, 373.12]],
                                      cells: [434, 442, 776, 551], panelAbove: 10.4, panelBelow: 2, panelRight: 1, panelLeftTop: 1.8,
                                      panelLeftBottom: 6, panelRadius: 2, cableWidth: 7.6,
                                      widthShare: 283.6 / 308, centreShare: (21.3 + 283.6 / 2) / 308, tyreGapDp: 9.4)
    /// The UT5 Ultra X: the UT5 MAX's cut-out geometry with its own gold parts.
    public static let UT5_ULTRA_X = UT5_MAX.renamed("ut5ultrax")
    static let ALL = [UT5_MAX, UT5_ULTRA_X]

    /// The model's picture, or nil when it keeps the plain photo.
    public static func forKey(_ key: String?) -> Model? { key.flatMap { k in ALL.first { $0.key == k } } }
    public static func all() -> [Model] { ALL }

    /// Where the picture goes in a stage: its scale (view pixels per cut-out pixel) and its top-left corner.
    public struct Placement: Equatable, Sendable {
        public let scale, left, top: Float
        public func width(_ m: Model) -> Float { Float(m.width) * scale }
        public func height(_ m: Model) -> Float { Float(m.height) * scale }
    }

    /// The picture box pixels tall in a stage width pixels wide, its tyres at floor, kept at its centre's place across.
    public static func place(_ m: Model, _ width: Int, _ floor: Float, _ box: Float) -> Placement {
        if width <= 0 || box <= 0 { return Placement(scale: 0, left: 0, top: 0) }
        let scale: Float = box / Float(m.height)
        let w: Float = Float(m.width) * scale
        let left = Float(m.centreShare * Double(width) - Double(w / 2))
        return Placement(scale: scale, left: left, top: floor - Float(m.height) * scale)
    }
}

// MARK: - ChargeFolded (the still pictures' table)

public enum ChargeFolded {
    /// The picture's width as a share of the content width.
    public static let WIDTH_SHARE = 0.8

    public struct Model: Equatable, Sendable {
        /// The model's photo key (ModelRegistry.photo); the bundled cut-out is <key>_folded.
        public let key: String
        /// The cut-out's size in pixels and the row its tyres touch the floor on.
        public let width, height, tyreY: Int
    }

    public static let ST3_PRO = Model(key: "st3pro", width: 1062, height: 477, tyreY: 474)
    public static let N65I = Model(key: "n65i", width: 718, height: 352, tyreY: 351)
    public static let GT3_MAX = Model(key: "gt3max", width: 1100, height: 483, tyreY: 480)
    public static let GT5_MAX = Model(key: "gt5max", width: 1100, height: 538, tyreY: 537)
    public static let XT5_ULTRA = Model(key: "xt5ultra", width: 1100, height: 526, tyreY: 524)
    public static let G5_PRO = Model(key: "g5pro", width: 1100, height: 506, tyreY: 505)
    public static let GT3 = Model(key: "gt3", width: 1100, height: 483, tyreY: 481)
    public static let GT3_PRO = Model(key: "gt3pro", width: 1100, height: 483, tyreY: 481)
    public static let GT5_PRO = Model(key: "gt5pro", width: 1100, height: 493, tyreY: 491)
    public static let K100_MAX = Model(key: "k100max", width: 1100, height: 552, tyreY: 551)
    public static let N65I_II = Model(key: "n65iii", width: 1100, height: 524, tyreY: 522)
    public static let V25_SERIES = Model(key: "v25series", width: 720, height: 337, tyreY: 336)
    public static let V40_SERIES = Model(key: "v40series", width: 716, height: 349, tyreY: 348)
    public static let XT5_MAX = Model(key: "xt5max", width: 1100, height: 478, tyreY: 475)
    public static let XT5_PRO = Model(key: "xt5pro", width: 1100, height: 524, tyreY: 522)
    static let ALL = [ST3_PRO, N65I, GT3_MAX, GT5_MAX, XT5_ULTRA, G5_PRO, GT3, GT3_PRO, GT5_PRO, K100_MAX, N65I_II, V25_SERIES,
                      V40_SERIES, XT5_MAX, XT5_PRO]

    /// The model's folded picture, or nil when it has none.
    public static func forKey(_ key: String?) -> Model? { key.flatMap { k in ALL.first { $0.key == k } } }
    public static func all() -> [Model] { ALL }

    /// The picture at share of its full size (ChargePictureFit.Fit.boxShare), centred, its tyres at floor.
    public static func place(_ m: Model, _ width: Int, _ floor: Float, _ share: Float) -> ChargeWireModels.Placement {
        if width <= 0 || share <= 0 { return ChargeWireModels.Placement(scale: 0, left: 0, top: 0) }
        let shareCap = Double(ChargeViewJava.min(1, share))
        let scale = Float(WIDTH_SHARE * Double(width) / Double(m.width) * shareCap)
        let left: Float = (Float(width) - Float(m.width) * scale) / 2
        return ChargeWireModels.Placement(scale: scale, left: left, top: floor - Float(m.tyreY) * scale)
    }
}

// MARK: - ChargePictureFit

public enum ChargePictureFit {
    /// The prototype's picture height, its number's size and baseline depth (dp).
    public static let PROTO_BOX_DP = 283.6 * 691 / 1438, PROTO_TEXT_DP = 60.0, PROTO_OVERLAP_DP = 268 - 226.3
    /// The number's size per pixel of the box's height, and its baseline's depth into the box per pixel of height.
    public static let TEXT_PER_BOX = PROTO_TEXT_DP / PROTO_BOX_DP, OVERLAP_PER_BOX = PROTO_OVERLAP_DP / PROTO_BOX_DP
    public static let SLACK_DP = 1.0
    public static let WIDGETS_FOOT_DP = 20
    public static let WIDGETS_BOX_MAX_DP = 196
    /// View.MeasureSpec's mode bits and its EXACTLY mode (the platform's values).
    public static let MODE_MASK = 3 << 30, EXACTLY = 1 << 30
    /// The cable fades out this far past the picture's right edge, and keeps its full strength this far past it (dp).
    public static let FADE_DP = 60, FADE_FROM_DP = 12

    /// The fitted sizes (pixels).
    public struct Fit: Equatable, Sendable {
        /// The percentage's text size; the box's height (0: no picture); the percentage's top.
        public let text, box, percentTop: Float
        /// Where the tyres stand, from the stage's top.
        public let floor: Float

        /// The size the shade behind the number is drawn at: the text's, at most the box's share.
        public func shadeSize() -> Float { Float(chMin(Double(text), Double(box) * TEXT_PER_BOX)) }
        /// The box's scale against the picture the width alone allows (1: full size).
        public func boxShare(_ width: Float) -> Float {
            let w = ChargePictureFit.widthBox(width)
            return w <= 0 ? 0 : ChargeViewJava.min(1, box / w)
        }
    }

    /// A slot's plan (ChargingFit) and the fit on it.
    public struct SlotFit: Equatable, Sendable {
        public let plan: ChargingFit.Plan
        public let fit: Fit
    }

    /// The UT5 MAX picture's height when only the width limits it.
    public static func widthBox(_ width: Float) -> Float {
        let m = ChargeWireModels.UT5_MAX
        return width <= 0 ? 0 : Float(m.widthShare * Double(width) * Double(m.height) / Double(m.width))
    }

    /// Clean's stage: width wide, the tyres at floor below its top, the percentage's top at percentTop.
    public static func clean(_ width: Float, _ floor: Float, _ percentTop: Float, _ baselineShare: Float, _ textFull: Float,
                             _ textOneX: Float, _ textScale: Float, _ density: Float) -> Fit {
        if width <= 0 || floor <= 0 { return Fit(text: textFull, box: 0, percentTop: percentTop, floor: floor) }
        let slack = Float(SLACK_DP * Double(density))
        let cap = ChargeViewJava.min(widthBox(width), floor)
        let room: Float = floor - percentTop + slack
        let per: Double = 1 + Double(baselineShare) * TEXT_PER_BOX - OVERLAP_PER_BOX
        let proportional = Float(Double(room) / per)
        let text = Self.text(ChargeViewJava.min(cap, proportional), textFull, textOneX, textScale)
        let left: Float = floor - percentTop - baselineShare * text + slack
        let fitted = Float(Double(left) / (1 - OVERLAP_PER_BOX))
        let box = ChargeViewJava.max(0, ChargeViewJava.min(cap, fitted))
        return Fit(text: text, box: box, percentTop: percentTop, floor: floor)
    }

    /// Clean with a picture model, in a slot ChargingFit plans; the number never grows as the slot shrinks.
    public static func cleanSlot(_ inner: Int, _ line: Int, _ shortLine: Int, _ percent: Int, _ readings: Int, _ width: Float, _ foot: Float,
                                 _ lift: Float, _ padTop: Float, _ baselineShare: Float, _ textSize: Float, _ textScale: Float,
                                 _ density: Float) -> SlotFit {
        cleanSlot(inner, line, shortLine, percent, readings, width, foot, lift, padTop, baselineShare, textSize, textScale, textScale, density)
    }

    /// cleanSlot where the number's own size grew by sizeGrowth (measured), which gives its 1.0x size.
    public static func cleanSlot(_ inner: Int, _ line: Int, _ shortLine: Int, _ percent: Int, _ readings: Int, _ width: Float, _ foot: Float,
                                 _ lift: Float, _ padTop: Float, _ baselineShare: Float, _ textSize: Float, _ textScale: Float,
                                 _ sizeGrowth: Float, _ density: Float) -> SlotFit {
        let plan = ChargingFit.plan(inner, line, shortLine, percent, readings, density)
        var fit = onPlan(plan, width, foot, lift, padTop, baselineShare, textSize, textScale, sizeGrowth, density)
        // Every stage a taller slot can have that is not already larger lies within this reach.
        let gaps: Float = Float(ChargingFit.LINE_GAP_DP + ChargingFit.READINGS_GAP_DP) * density
        let reach = Swift.max(0, line) + ChargeViewJava.round(gaps) + 1
        var least = fit.text
        if reach > 0 {
            for taller in (inner + 1)...(inner + reach) {
                let above = ChargingFit.plan(taller, line, shortLine, percent, readings, density)
                if above.percent {
                    least = ChargeViewJava.min(least, onPlan(above, width, foot, lift, padTop, baselineShare, textSize, textScale, sizeGrowth, density).text)
                }
            }
        }
        if least < fit.text { fit = Fit(text: least, box: fit.box, percentTop: fit.percentTop, floor: fit.floor) }
        return SlotFit(plan: plan, fit: attached(fit, baselineShare))
    }

    /// The number kept on its picture: moved down until its baseline is the prototype's share into the box.
    public static func attached(_ fit: Fit, _ baselineShare: Float) -> Fit {
        if fit.box <= 0 { return fit }
        let baseline: Float = baselineShare * fit.text
        let top = Float(Double(fit.floor) - Double(fit.box) * (1 - OVERLAP_PER_BOX) - Double(baseline))
        return top > fit.percentTop ? Fit(text: fit.text, box: fit.box, percentTop: top, floor: fit.floor) : fit
    }

    /// The fit on one plan: the picture's with a photo, else the percentage no larger than over the smallest picture.
    public static func onPlan(_ plan: ChargingFit.Plan, _ width: Float, _ foot: Float, _ lift: Float, _ padTop: Float, _ baselineShare: Float,
                              _ textSize: Float, _ textScale: Float, _ density: Float) -> Fit {
        onPlan(plan, width, foot, lift, padTop, baselineShare, textSize, textScale, textScale, density)
    }

    public static func onPlan(_ plan: ChargingFit.Plan, _ width: Float, _ foot: Float, _ lift: Float, _ padTop: Float, _ baselineShare: Float,
                              _ textSize: Float, _ textScale: Float, _ sizeGrowth: Float, _ density: Float) -> Fit {
        let full: Float = textSize * plan.percentScale
        let oneX: Float = full / ChargeViewJava.max(1, sizeGrowth)
        if plan.photo {
            let top: Float = padTop - (plan.line ? lift : 0)
            return clean(width, Float(plan.stageHeight) - foot, top, baselineShare, full, oneX, textScale, density)
        }
        let least = clean(width, Float(ChargingFit.photoStage(density)) - foot, padTop, baselineShare, full, oneX, textScale, density).text
        return Fit(text: ChargeViewJava.min(full, least), box: 0, percentTop: padTop, floor: 0)
    }

    /// Widgets' stage, whose height follows the picture: the box as large as the width allows (at most WIDGETS_BOX_MAX_DP).
    public static func widgets(_ width: Float, _ baselineShare: Float, _ textFull: Float, _ textOneX: Float, _ textScale: Float,
                               _ density: Float) -> Fit {
        let box = ChargeViewJava.min(widthBox(width), Float(WIDGETS_BOX_MAX_DP) * density)
        if box <= 0 { return Fit(text: textFull, box: 0, percentTop: 0, floor: 0) }
        let text = Self.text(box, textFull, textOneX, textScale)
        let baseline: Float = baselineShare * text
        let top = Float(Double(baseline) - OVERLAP_PER_BOX * Double(box))
        let percentTop = ChargeViewJava.max(0, -top)
        let floor: Float = percentTop + top + box
        return Fit(text: text, box: box, percentTop: percentTop, floor: floor)
    }

    /// A picture layer's measured height: the stage's, only when it gives an exact one.
    public static func layerHeight(_ heightSpec: Int32) -> Int32 {
        (heightSpec & Int32(truncatingIfNeeded: MODE_MASK)) == Int32(truncatingIfNeeded: EXACTLY) ? heightSpec & ~Int32(truncatingIfNeeded: MODE_MASK) : 0
    }

    /// The charging picture is at rest: shown and charging, visible, not opening or closing, not editing, not closed.
    public static func atRest(shown: Bool, visible: Bool, revealing: Bool, editing: Bool, closed: Bool) -> Bool {
        shown && visible && !revealing && !editing && !closed
    }

    /// The parents stop clipping only at rest and only where the cable runs off the screen's edge.
    public static func unclipped(_ atRest: Bool, _ runsOff: Bool) -> Bool { atRest && runsOff }

    /// Where the cable ends: (fadeStart, fadeEnd), both infinite while it runs off the screen's edge.
    public static func cableEnd(_ pictureRight: Float, _ edge: Float, _ density: Float) -> (Float, Float) {
        let fade: Float = Float(FADE_DP) * density
        if edge.isNaN || edge - pictureRight <= fade { return (.infinity, .infinity) }
        return (pictureRight + Float(FADE_FROM_DP) * density, pictureRight + fade)
    }

    /// Whether the picture's parents must stop clipping for the cable to show whole.
    public static func needsRoom(_ ends: (Float, Float), _ clipEdge: Float) -> Bool { ends.1.isInfinite || ends.1 > clipEdge }

    /// How much larger than at 1.0x text the number's text size is: Volt's Text size times the system's font size.
    public static func growth(_ textScale: Float, _ fontScale: Float) -> Float {
        textScale * (fontScale > 0 && !fontScale.isInfinite ? fontScale : 1)
    }

    /// How much larger than at 1.0x text the number's own size really is (measured, not the font size).
    public static func sizeGrowth(_ convertedPx: Float, _ sp: Float, _ density: Float) -> Float {
        let g: Float = convertedPx / (sp * density)
        return g > 0 && !g.isInfinite ? g : 1
    }

    /// The number over a box this tall: its share of the box; at a larger Text size that share times the Text size, up
    /// to its 1.0x size; never above its full size.
    public static func text(_ box: Float, _ textFull: Float, _ textOneX: Float, _ textScale: Float) -> Float {
        let share = Float(TEXT_PER_BOX * Double(box))
        if share >= textFull - 0.5 { return textFull }
        let least = ChargeViewJava.min(ChargeViewJava.min(textOneX, textFull), share * ChargeViewJava.max(1, textScale))
        return ChargeViewJava.min(textFull, ChargeViewJava.max(least, share))
    }
}

// MARK: - ChargePercentShade

/// What sits behind the charging percentage over a picture: the halo (wire pictures) or the cut-off (folded pictures).
public enum ChargePercentShade {
    public static let NONE = 0, HALO = 1, CUTOFF = 2
    /// The prototype's text size, the unit every size below is a share of.
    public static let EM = 60.0
    public static let PERCENT_LEFT = 0.0
    public static let HALO_RADIUS = 84 / EM, HALO_RIGHT = 0.0, HALO_UP = 14 / EM
    public static let HALO_ALPHAS: [Float] = [0.47, 0.24, 0], HALO_STOPS: [Float] = [0, 0.55, 1]
    public static let CUT_SIDE = 7 / EM, CUT_ABOVE = 48 / EM, CUT_BELOW = 8.5 / EM, CUT_RADIUS = 14 / EM, CUT_SIGMA = 5 / EM
    public static let CUT_REACH = 3 * CUT_SIGMA

    /// How far the percentage moves left over a picture (px) at this text size.
    public static func percentLeft(_ size: Float) -> Float { Float(PERCENT_LEFT * Double(size)) }

    /// The halo's centre and radius, [cx, cy, r].
    public static func halo(_ left: Float, _ right: Float, _ baseline: Float, _ size: Float, _ em: Float) -> [Float] {
        let middle: Float = (left + right) / 2
        return [Float(Double(middle) + HALO_RIGHT * Double(size)), Float(Double(baseline) - HALO_UP * Double(size)), Float(HALO_RADIUS * Double(em))]
    }

    /// The unblurred cut-off box, [left, top, right, bottom].
    public static func cutoffBox(_ left: Float, _ right: Float, _ baseline: Float, _ size: Float, _ em: Float) -> [Float] {
        [Float(Double(left) - CUT_SIDE * Double(size)), Float(Double(baseline) - CUT_ABOVE * Double(size)),
         Float(Double(right) + CUT_SIDE * Double(size)), Float(Double(baseline) + CUT_BELOW * Double(em))]
    }
    public static func cutoffRadius(_ size: Float) -> Float { Float(CUT_RADIUS * Double(size)) }
    public static func cutoffSigma(_ size: Float) -> Float { Float(CUT_SIGMA * Double(size)) }
    public static func cutoffReach(_ size: Float) -> Float { Float(CUT_REACH * Double(size)) }

    /// The blurred box's opacity at (x, y), 0 to 1. Uses hypot and exp: within 1e-9 of the JDK's.
    public static func cutoffAlpha(_ box: [Float], _ radius: Float, _ sigma: Float, _ x: Double, _ y: Double) -> Double {
        // Java adds and subtracts the box's float edges in float, then halves in double.
        let sumX: Float = box[0] + box[2], sumY: Float = box[1] + box[3]
        let spanX: Float = box[2] - box[0], spanY: Float = box[3] - box[1]
        let cx = Double(sumX) / 2.0, cy = Double(sumY) / 2.0
        let hx = Double(spanX) / 2.0 - Double(radius), hy = Double(spanY) / 2.0 - Double(radius)
        let qx = abs(x - cx) - hx, qy = abs(y - cy) - hy
        let outside = hypot(chMax(qx, 0), chMax(qy, 0)), inside = chMin(chMax(qx, qy), 0)
        let distance = outside + inside - Double(radius)
        return sigma <= 0 ? (distance <= 0 ? 1 : 0) : phi(-distance / Double(sigma))
    }

    /// The blurred box's opacity at each pixel centre of a width x height grid from (x0, y0), as 0-255 alphas in rows.
    public static func cutoffMask(_ box: [Float], _ radius: Float, _ sigma: Float, _ x0: Float, _ y0: Float, _ width: Int, _ height: Int) -> [Int] {
        var alpha = [Int](repeating: 0, count: Swift.max(0, width) * Swift.max(0, height))
        if width <= 0 || height <= 0 { return alpha }
        for j in 0..<height {
            for i in 0..<width {
                let a = cutoffAlpha(box, radius, sigma, Double(x0) + Double(i) + 0.5, Double(y0) + Double(j) + 0.5)
                alpha[j * width + i] = Int(ChargeViewJava.round(255 * a))
            }
        }
        return alpha
    }

    /// The standard normal distribution's cumulative probability (Abramowitz and Stegun 7.1.26, within 1.5e-7).
    public static func phi(_ z: Double) -> Double {
        let x = abs(z) / 2.0.squareRoot(), t = 1 / (1 + 0.3275911 * x)
        let poly: Double = 0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429)))
        let erf = 1 - t * poly * exp(-x * x)
        return z >= 0 ? (1 + erf) / 2 : (1 - erf) / 2
    }
}

// MARK: - ChargeTrackShape

/// Where the charge track's parts go: a full rounded track, filled to the charge, with a tick at the charge limit (pixels
/// from the track's start).
public enum ChargeTrackShape {
    /// The fill's end for a level in percent, or NaN when there is no fill (unknown or empty level).
    public static func fillEnd(_ width: Float, _ thick: Float, _ level: Double) -> Float {
        if level.isNaN || level <= 0 || width <= 0 { return .nan }
        let share = Float(chMin(100, level) / 100)
        return ChargeViewJava.min(width, ChargeViewJava.max(thick, width * share))
    }

    /// The limit tick's centre, or NaN when there is none: unknown, 100% or above, or below 0.
    public static func tickAt(_ width: Float, _ limit: Double) -> Float {
        if limit.isNaN || limit >= 100 || limit < 0 || width <= 0 { return .nan }
        return width * Float(limit / 100)
    }

    /// The limit tick's top and bottom for a track from trackTop, thick tall.
    public static func tickSpan(_ trackTop: Float, _ thick: Float, _ above: Float, _ below: Float) -> [Float] {
        [trackTop - ChargeViewJava.max(0, above), trackTop + thick + ChargeViewJava.max(0, below)]
    }
}

/// Java's text for numbers the ports print (Float.toString).
enum ChargeViewText {
    /// Java's Float.toString for the plain range the plans print (scales 0 to 1): Swift's description matches it there.
    static func float(_ x: Float) -> String {
        if x.isNaN { return "NaN" }
        if x == 0 { return x.sign == .minus ? "-0.0" : "0.0" }
        let text = x.description
        return text.contains(".") || text.contains("e") ? text : text + ".0"
    }
}
