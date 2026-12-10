// Clean Home's charging view, as Android's Home shows it while the scooter charges (DashboardScreen's ChargingHero,
// `clean`): the charging pill (Charging, the limit, or slowed with its cause), the stage (the battery percent over the
// model's charging picture, its photo, or neither, with the charge track at its foot), then Charging power and the
// charging time. The view fills the top area's height, shared by ChargingFit's plan: the pill makes way, then the gap
// over the readings closes, then the percentage shrinks, and the stage takes the rest. With a limit the time tile holds
// two readings (to the limit and to 100%): a tap switches them, and the choice is kept for the scooter. What it says
// comes from VoltKit's ChargingDisplay; this only draws it. Shown only while the estimate says charging.

import SwiftUI
import UIKit
import VoltKit

struct ChargingHero: View {
    let display: ChargingDisplay
    let preferred: Int
    let switchTime: () -> Void
    /// The top area's height the view fills (CleanHomeScreen's top); 0 lays it out at its natural height, which Home
    /// measures for the area's least height.
    var area: CGFloat = 0
    /// The model's photo key (ModelRegistry.photo) and its photo: the charging picture, or the photo, in the stage.
    var photoKey: String? = nil
    var photo: UIImage? = nil
    /// The photo's spoken description: the model's own (ParkedPhoto.label, ScooterPhotos.show's), as Android (#828 r1).
    var photoLabel: String? = nil
    /// The screen's size (the wire picture's cable runs off its right edge; the picture rests while it's scrolled off
    /// screen); zero when unknown.
    var screen: CGSize = .zero
    /// The view is on screen while charging: the picture's pulses and the glow's breathing run.
    var animates: Bool = false
    /// Home's own charging view (not its measuring copy): the track's mark can be dragged (ChargeBarTrack).
    var interactive = false
    /// Plug in's moment (PlugIn.Look): each part's opacity and movement while the change between parked and charging
    /// plays; at rest, everything in place.
    var look = PlugIn.Look.rest
    /// Told where the stage, its picture (or photo) and the percentage rest in the top area (PlugIn.space), for Plug in.
    var placed: ((PlugIn.Hero?) -> Void)? = nil
    /// Under the tiles: Keep the scooter on's line and suggestion (KeepOnHomeLines), as Android's rows hold them. It is
    /// told whether it is the shown copy: the hidden measuring copy never counts the suggestion as shown.
    var below: ((_ shown: Bool) -> AnyView)? = nil
    /// Widgets Home's takeover (ChargingHero without `clean`): the pill, the percentage over the stage (on the charging
    /// picture, or above the photo), the charge bar's floor line, then the readings, at its natural height.
    var widgets = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The time tile's switch (ChargeTimeReadings.Switch): the reading it rests on, the one it heads for, which way.
    @State private var timeSwitch = ChargeTimeReadings.Switch()
    /// How far the faces have gone, as drawn (animated toward the switch's goal; the switch's own while a finger drags).
    @State private var timeProgress: Double = 0
    /// The last run's number: a run that a newer one replaced doesn't settle the switch when it ends.
    @State private var timeRun = 0
    /// The faces travel a drag's distance (true) or a tap's shorter slide.
    @State private var timeFromDrag = false
    /// The faces' width, which sets how far they travel.
    @State private var timeWidth: CGFloat = 0
    /// Where the long press is, while the tile's tooltip shows (Android's tooltip on ChargeTimeTile: what TalkBack says).
    @State private var timeTooltip: CGPoint?
    @State private var timeTooltipRun = 0
    @Environment(\.layoutDirection) private var layoutDirection
    /// What the plan is made from, measured at the view's width: the pill (wrapping), its short form, the readings row.
    @State private var width: CGFloat = 0
    @State private var lineHeight: CGFloat = 0
    @State private var shortHeight: CGFloat = 0
    @State private var readingsHeight: CGFloat = 0
    /// The keep-on lines' height under the readings (0 with none).
    @State private var belowHeight: CGFloat = 0
    /// The percentage's drawn width, and the stage's left edge on screen (where the cable's run to the edge starts).
    @State private var percentWidth: CGFloat = 0
    @State private var stageLeft: CGFloat = 0
    /// The stage is on screen (Android's updatePulse: intersectsViewport); scrolled away, the picture and glow rest.
    @State private var onScreen = true
    /// A large sheet or a full-screen presentation covers Home (CoverProbe): the picture and glow rest behind it.
    @State private var covered = false
    /// The stage's frame in the top area (PlugIn.space).
    @State private var stageFrame: CGRect = .zero

    /// The track's thickness, the tick's reach, and the zone under the percentage: the track, its tick and the photo's gap.
    private static let track = CGFloat(ChargingFit.TRACK_DP), tick = CGFloat(ChargingFit.TICK_DP)
    private static let under = CGFloat(ChargingFit.TRACK_DP + ChargingFit.TICK_DP + ChargingFit.PHOTO_GAP_DP)

    var body: some View {
        Group {
            if widgets { widgetsView } else if area > 0 { planned } else { natural }
        }
        // minWidth 0: the hero takes the width it's offered, never its content's. The parts are framed at `width`, which
        // `measures` reads from this frame, so without it a window that narrows while Volt runs (the iPhone Duo turned
        // upright when open) kept the old, wider width forever and the page was cut off at both sides.
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(alignment: .top) { measures }
        .background { CoverProbe(watching: animates) { covered = $0 }.frame(width: 0, height: 0).accessibilityHidden(true) }
        // The estimate tip under the tiles lines up with the time tile (EstimateTipSlot).
        .environment(\.timeTileColumn, timeColumn)
        .id("charging")
    }

    // MARK: plan

    /// The percentage's full size (ChargingFit.PERCENT_SP times Volt's text size and the iPhone's), and how much larger
    /// than at 1.0x that is (ChargePictureFit.growth and sizeGrowth: the iPhone grows text linearly, so the two agree).
    private var percentFull: CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: CGFloat(ChargingFit.PERCENT_SP) * VoltTextScale.factor(for: .largeTitle),
                                                                     compatibleWith: traits)
    }
    private var growth: Float { Float(percentFull / CGFloat(ChargingFit.PERCENT_SP)) }

    private var picture: ChargePictureKind? { ChargePictureKind.forKey(photoKey) }

    /// The model's photo (renders: none for the no-photo tour).
    private var shownPhoto: UIImage? {
        #if DEBUG
        if ChargePictureTour.key == "-nophoto" { return nil }
        #endif
        return photo
    }

    private func plan(rows: CGFloat) -> ChargingFit.Plan {
        ChargingFit.plan(Int(area.rounded(.down)), Int(lineHeight.rounded(.up)), Int(shortHeight.rounded(.up)),
                         PercentFont.height(percentFull), Int(rows.rounded(.up)), 1, keepLine: display.pill.slowed)
    }

    /// The plan, and whether the keep-on lines show under the readings: only where they cost the area nothing but some
    /// of the stage's height (ChargingHero.onMeasure's keep-on line, ChargingFit.extraFits); else they take no room.
    private var fitted: (plan: ChargingFit.Plan, below: Bool) {
        let without = plan(rows: readingsHeight)
        guard below != nil, belowHeight > 0 else { return (without, false) }
        return Self.fit(with: plan(rows: readingsHeight + belowHeight), without: without)
    }

    static func fit(with: ChargingFit.Plan, without: ChargingFit.Plan) -> (plan: ChargingFit.Plan, below: Bool) {
        ChargingFit.extraFits(with, without) ? (with, true) : (without, false)
    }

    /// The pill, the stage and the readings as the plan shares the top area (ChargingHero.onMeasure).
    private var planned: some View {
        let (plan, showsBelow) = fitted
        let stage = StageLayout.make(plan, area: area, width: width, percentFull: percentFull, growth: growth, picture: picture,
                                     photo: shownPhoto != nil, lineHeight: lineHeight, shortHeight: shortHeight,
                                     readingsHeight: readingsHeight + (showsBelow ? belowHeight : 0))
        return VStack(spacing: 0) {
            if plan.line {
                (plan.shortLine ? AnyView(pillLine(ChargingText.charging).fixedSize()) : AnyView(pill))
                    .offset(y: stage.drop + look.lineOffset)
                    .opacity(look.line)
                    .zIndex(1)
                Color.clear.frame(height: CGFloat(ChargingFit.LINE_GAP_DP))
            }
            if plan.stageHeight > 0 { stageView(plan, stage).frame(height: CGFloat(plan.stageHeight)) }
            if plan.readings {
                Color.clear.frame(height: CGFloat(plan.readingsGap))
                tiles.id("charging-tiles")
                    .opacity(look.rows).offset(y: look.rowsOffset)
                // The keep-on suggestion counts as shown only once the readings are coming in: an unplug during Plug in's
                // arrival never uses it up unseen (#802 r1).
                if showsBelow, let below { below(look.rows > 0).opacity(look.rows).offset(y: look.rowsOffset) }
            }
        }
        .frame(height: area, alignment: .top)
        .onChange(of: placed == nil ? nil : places(plan, stage), initial: true) { _, places in placed?(places) }
    }

    /// Where the stage's picture (or photo) and the percentage rest, for Plug in; nil without a stage.
    private func places(_ plan: ChargingFit.Plan, _ s: StageLayout) -> PlugIn.Hero? {
        guard plan.stageHeight > 0, width > 0, stageFrame.width > 0 else { return nil }
        var out = PlugIn.Hero(stage: stageFrame)
        if let kind = picture, s.box > 0 {
            out.image = ChargePictureLayer.bounds(kind, width: width, floor: s.floor, box: s.box)
        } else if s.photoSide > 0, let photo = shownPhoto {
            out.image = PlugIn.fitted(photo.size, in: CGRect(x: (width - s.photoSide) / 2, y: s.photoTop, width: s.photoSide, height: s.photoSide))
        }
        // With no reading (the dash) there is no number to fly: the two crossfade (#802 r1).
        if plan.percent && percentWidth > 0 && display.level != nil {
            out.percent = CGPoint(x: (width - percentWidth) / 2, y: s.percentTop)
            out.percentSize = s.percentSize
        }
        return out
    }

    // MARK: Widgets

    /// Widgets' percentage size (ui.text 72 sp, times the Text size): Clean's PERCENT_SP size scaled to 72.
    private var widgetsPercent: CGFloat { percentFull * 72 / CGFloat(ChargingFit.PERCENT_SP) }

    /// Widgets' takeover at rest (DashboardScreen.ChargingHero, not `clean`): 2 pt above, 14 below, everything centred.
    private var widgetsView: some View {
        VStack(spacing: 0) {
            pill.opacity(look.line).offset(y: look.lineOffset).zIndex(1)
            if let kind = picture, shownPhoto != nil, width > 0,
               let s = WidgetsStage.picture(width: width, percentFull: percentFull, growth: growth, kind: kind) {
                widgetsStage(s, kind: kind)
            } else {
                // No charging picture: the percentage above the stage at its own size, 6 pt under the pill.
                percentView(widgetsPercent)
                    .opacity(look.images * look.percent)
                    .padding(.top, 6)
                widgetsStage(WidgetsStage.photo(width: width, photo: shownPhoto != nil), kind: nil)
            }
            VStack(spacing: 0) {
                tiles.id("charging-tiles")
                if let below { below(look.rows > 0) }
            }
            .opacity(look.rows).offset(y: look.rowsOffset)
        }
        .padding(.top, 2).padding(.bottom, 14)
    }

    /// The stage: the picture (its layers, the floor glow, the percentage on it with its shade) or the photo with its
    /// glow, and the charge bar's line along its foot.
    private func widgetsStage(_ s: WidgetsStage, kind: ChargePictureKind?) -> some View {
        let dark = scheme == .dark
        let running = Self.runs(animates: animates, reduceMotion: reduceMotion, onScreen: onScreen && !covered) && !look.holdPulse
        let baseline = s.percentTop + PercentFont.ascender(s.percentSize)
        let left = (width - percentWidth) / 2
        return ZStack(alignment: .topLeading) {
            if kind == nil, s.photoHeight > 0, let photo = shownPhoto {
                Image(uiImage: photo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: width, height: s.photoHeight)
                    .offset(y: s.height - WidgetsStage.photoBottom - s.photoHeight)
                    .opacity(look.images)
                    .accessibilityLabel(photoLabel ?? TextCatalog.string("dashboard_hero_photo"))
            }
            if kind != nil {
                if s.shade != ChargePercentShade.NONE && percentWidth > 0 {
                    ChargePercentShadeView(kind: s.shade, left: left, right: left + percentWidth, baseline: baseline, size: s.percentSize,
                                           em: s.shadeSize, dark: dark)
                        .frame(width: width, height: s.height)
                        .opacity(look.images * look.percent)
                }
                percentView(s.percentSize)
                    .opacity(look.images * look.percent)
                    .frame(width: width)
                    .offset(y: s.percentTop)
            }
            WidgetsChargeBar(level: display.level, limit: display.limit)
                .frame(width: width, height: WidgetsStage.barHeight(s.height))
                .offset(y: s.height - WidgetsStage.barHeight(s.height))
                .opacity(look.images)
        }
        .frame(width: width, height: s.height, alignment: .topLeading)
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if let glow = s.glow {
                    TimelineView(.animation(paused: !running)) { context in
                        ChargeFloorGlow(centre: glow.centre, rx: glow.rx, ry: glow.ry,
                                        alpha: glow.alpha(running ? context.date.timeIntervalSinceReferenceDate : nil) * CGFloat(look.glow),
                                        dark: dark)
                    }
                    .frame(width: width, height: s.height + 40)
                }
                if let kind, s.box > 0 {
                    let edge = screen.width > 0 ? screen.width - stageLeft : CGFloat.nan
                    let margin: CGFloat = 24
                    ChargePictureLayer(kind: kind, width: width, floor: s.floor, box: s.box, edge: edge, margin: margin,
                                       watts: display.inputWatts, running: running, dark: dark, arrival: look.arrival)
                        .frame(width: max(width, edge.isNaN ? width : edge + 40), height: s.height + 2 * margin)
                        .offset(y: -margin)
                        .opacity(look.images)
                }
            }
            .frame(width: width, height: s.height, alignment: .topLeading)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            stageLeft = frame.minX
            onScreen = Self.visible(frame, screen: screen)
        }
    }

    /// The view at its natural height (the percentage at full size, the readings' gap closed): Home's least top area.
    private var natural: some View {
        VStack(spacing: 0) {
            // Widgets' takeover (ChargeTransition.WidgetsParts): the pill and the readings rise in on their shares.
            pill.opacity(look.line).offset(y: look.lineOffset)
            Color.clear.frame(height: CGFloat(ChargingFit.LINE_GAP_DP + PercentFont.height(percentFull)) + Self.under
                              + CGFloat(ChargingFit.READINGS_GAP_MIN_DP))
            tiles.opacity(look.rows).offset(y: look.rowsOffset)
            // Widgets: Keep the scooter on's line and the estimate tip under the readings (Clean's measuring copy has none).
            if let below { below(look.rows > 0).opacity(look.rows).offset(y: look.rowsOffset) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The parts the plan is made from, measured hidden at the view's width.
    private var measures: some View {
        VStack(spacing: 0) {
            pill.fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { lineHeight = $0 }
            pillLine(ChargingText.charging).fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shortHeight = $0 }
            tiles(live: false).fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { readingsHeight = $0 }
            Group { if let below { below(false) } }
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { belowHeight = $0 }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .hidden()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    // MARK: stage

    private func stageView(_ plan: ChargingFit.Plan, _ s: StageLayout) -> some View {
        let dark = scheme == .dark
        // Plug in holds the pulse while charging arrives (ChargeTransition's holdPulse).
        let running = Self.runs(animates: animates, reduceMotion: reduceMotion, onScreen: onScreen && !covered) && !look.holdPulse
        let stageHeight = CGFloat(plan.stageHeight)
        let baseline = s.percentTop + PercentFont.ascender(s.percentSize)
        let left = (width - percentWidth) / 2
        return ZStack(alignment: .topLeading) {
            if s.photoSide > 0, let photo = shownPhoto {
                // "Every other model keeps its photo": a square picture from the stage's top down to the wheels.
                Image(uiImage: photo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: s.photoSide, height: s.photoSide)
                    .offset(x: (width - s.photoSide) / 2, y: s.photoTop)
                    .opacity(look.images)
                    .plugInMove(scale: look.imageScale, shift: look.imageShift)
                    .accessibilityLabel(photoLabel ?? TextCatalog.string("dashboard_hero_photo"))
            }
            if plan.percent && s.shade != ChargePercentShade.NONE && percentWidth > 0 {
                ChargePercentShadeView(kind: s.shade, left: left, right: left + percentWidth, baseline: baseline, size: s.percentSize,
                                       em: s.shadeSize, dark: dark)
                    .frame(width: width, height: stageHeight)
                    // It moves with the number's flight and takes its opacity, unscaled (Android's Shade.draw reads the
                    // number's translation and alpha, not its scale).
                    .offset(look.shadeShift)
                    .opacity(look.percent)
            }
            if plan.percent && s.photoSide > 0 && picture == nil && percentWidth > 0 {
                PercentFade(centreX: width / 2, baseline: baseline, cap: PercentFont.cap(s.percentSize), width: percentWidth, dark: dark)
                    .frame(width: width, height: stageHeight)
                    .opacity(look.images)
            }
            if plan.percent {
                percentView(s.percentSize)
                    .plugInMove(scale: look.percentScale, shift: look.percentShift)
                    .opacity(look.percent)
                    .frame(width: width)
                    .offset(y: s.percentTop)
            }
            if plan.track && interactive {
                // The draggable mark's track (ChargeBarViews): its band centred on the track's line; it comes in with the
                // floor glow (ChargeTransition's glowIn).
                ChargeBarTrack(level: display.level, limit: display.limit, dark: dark)
                    .frame(width: width, height: ChargeBarTrack.band)
                    .offset(y: s.trackFoot - Self.track / 2 - Self.tick - ChargeBarTrack.floor)
                    .opacity(look.glow)
            } else if plan.track {
                // Clean's track comes in with the floor glow (ChargeTransition's glowIn).
                CleanChargeTrack(level: display.level, limit: display.limit, dark: dark)
                    .frame(width: width, height: Self.track + 2 * Self.tick)
                    .offset(y: s.trackFoot - Self.track - 2 * Self.tick)
                    .opacity(look.glow)
            }
        }
        .frame(width: width, height: stageHeight, alignment: .topLeading)
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if let glow = s.glow {
                    TimelineView(.animation(paused: !running)) { context in
                        ChargeFloorGlow(centre: glow.centre, rx: glow.rx, ry: glow.ry,
                                        alpha: glow.alpha(running ? context.date.timeIntervalSinceReferenceDate : nil) * CGFloat(look.glow),
                                        dark: dark)
                    }
                    .frame(width: width, height: stageHeight + 40)
                }
                if let kind = picture, s.box > 0 {
                    let edge = screen.width > 0 ? screen.width - stageLeft : CGFloat.nan
                    let margin: CGFloat = 24
                    ChargePictureLayer(kind: kind, width: width, floor: s.floor, box: s.box, edge: edge, margin: margin,
                                       watts: display.inputWatts, running: running, dark: dark, arrival: look.arrival)
                        .frame(width: max(width, edge.isNaN ? width : edge + 40), height: stageHeight + 2 * margin)
                        .offset(y: -margin)
                        .opacity(look.images)
                        .plugInMove(scale: look.imageScale, shift: look.imageShift)
                }
            }
            .frame(width: width, height: stageHeight, alignment: .topLeading)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            stageLeft = frame.minX
            onScreen = Self.visible(frame, screen: screen)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PlugIn.space)) } action: { stageFrame = $0 }
    }

    /// The picture's pulses and the glow's breathing run while charging shows, motion is allowed (Reduce Motion rests
    /// them, as Android's animator scale of 0 does) and the stage is on screen (#760 F04, F07).
    static func runs(animates: Bool, reduceMotion: Bool, onScreen: Bool) -> Bool { animates && !reduceMotion && onScreen }

    /// Whether any of the stage's frame (screen points) is on a screen this size; unknown size: yes.
    static func visible(_ frame: CGRect, screen: CGSize) -> Bool {
        guard screen.width > 0, screen.height > 0 else { return true }
        return frame.intersects(CGRect(origin: .zero, size: screen))
    }

    // MARK: pill

    private var pill: some View {
        // The narrow ladder: the longest words that fit on one line (ChargingPillStatus.pick); VoiceOver reads the full.
        ViewThatFits(in: .horizontal) {
            ForEach(Array(display.pillRungs.enumerated()), id: \.offset) { _, words in pillLine(words).fixedSize() }
            pillLine(display.pillRungs.last ?? "").fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.pillRungs.first ?? "")
    }

    private func pillLine(_ words: String) -> some View {
        Label {
            Text(words).lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
        } icon: {
            Image(systemName: PillStyle.symbol(display.pill))
        }
        .font(VoltType.chargePill.font)
        .foregroundStyle(PillStyle.ink(display.pill, dark: scheme == .dark))
        .padding(.leading, VoltMetrics.chargePillPaddingStart).padding(.trailing, VoltMetrics.chargePillPaddingEnd)
        .padding(.vertical, VoltMetrics.chargePillPaddingVertical)
        .background(Capsule().fill(PillStyle.tint(display.pill, dark: scheme == .dark)))
    }

    // MARK: percent

    private var digits: String { display.level.map { String(Int64(($0 + 0.5).rounded(.down))) } ?? L.noReading }

    /// The percentage at a text size: the number and its "%" at 0.4 of it (DashboardScreen.java:3616), centred.
    private func percentView(_ size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(digits).font(.custom(Saira.Weight.bold.rawValue, fixedSize: size)).monospacedDigit()
            if display.level != nil { Text("%").font(.custom(Saira.Weight.bold.rawValue, fixedSize: size * 0.4)) }
        }
        .foregroundStyle(VoltPalette.text)
        .lineLimit(1)
        .fixedSize()
        .frame(height: CGFloat(PercentFont.height(size)), alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { percentWidth = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChargingText.heroCharge(display.level.map { String(Int64(($0 + 0.5).rounded(.down))) },
                                                    limit: display.limit.map { String(Int64(($0 + 0.5).rounded(.down))) }))
    }

    // MARK: tiles

    /// Clean's pair (InfoTiles with ChargingFit.PAIR_DP): side by side from a 240 pt row at any text size, so a stacked
    /// pair never takes the percentage's room; one height for both (a short "Estimating" never leaves its tile shorter).
    private var tiles: some View { tiles(live: true) }

    /// `live`: the shown pair, with the time tile's tap, long press, note and VoiceOver; the hidden measuring copy has
    /// only their faces, so nothing is ever presented from it (#760 r1 F01).
    @ViewBuilder private func tiles(live: Bool) -> some View {
        if width > 0 && (width < CGFloat(ChargingFit.PAIR_DP) || !captionsFitPaired) {
            VStack(spacing: VoltMetrics.chargeTileGap) { powerTile; timeTile(live: live) }
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(alignment: .top, spacing: VoltMetrics.chargeTileGap) { powerTile; timeTile(live: live) }
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Where the time tile sits across the hero: the right half beside the power tile, the whole width under it.
    private var timeColumn: TimeTileColumn? {
        guard width > 0 else { return nil }
        return Self.timeColumn(width: width, stacked: width < CGFloat(ChargingFit.PAIR_DP) || !captionsFitPaired)
    }

    static func timeColumn(width: CGFloat, stacked: Bool) -> TimeTileColumn {
        if stacked { return TimeTileColumn(leading: 0, width: width) }
        let tile = (width - VoltMetrics.chargeTileGap) / 2
        return TimeTileColumn(leading: width - tile, width: tile)
    }

    /// The pair stays side by side at any text size (ChargingFit.PAIR_DP) unless a caption's longest word couldn't fit
    /// a paired tile: then the pair stacks rather than break a word (#760 r1 F02; never mid-word breaks). The caption
    /// never shrinks, so its words are measured at full size, and the time tile's beside its dots (#786 P3).
    private var captionsFitPaired: Bool {
        let inner = (width - VoltMetrics.chargeTileGap) / 2 - 2 * VoltMetrics.chargeTilePaddingHorizontal
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let size = UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: VoltType.chargeTileLabel.size * VoltTextScale.factor(for: .subheadline),
                                                                         compatibleWith: traits)
        return Self.captionsFit(power: [ChargingText.chargingPowerCompact], time: display.readings.map { $0.labels[2] },
                                inner: inner, dots: display.two, size: size)
    }

    /// Whether the power tile's and the time tile's captions fit paired tiles `inner` points wide without a word breaking.
    static func captionsFit(power: [String], time: [String], inner: CGFloat, dots: Bool, size: CGFloat) -> Bool {
        wordsFit(power, width: inner, size: size) && wordsFit(time, width: inner - TimeCaptionLayout.room(dots: dots), size: size)
    }

    /// Whether every word of these captions fits `width` points in Saira at `size`.
    static func wordsFit(_ captions: [String], width: CGFloat, size: CGFloat) -> Bool {
        guard let font = UIFont(name: Saira.Weight.regular.rawValue, size: max(1, size)) else { return true }
        let words = captions.flatMap { $0.split(whereSeparator: { $0 == " " || $0 == "\u{00A0}" }) }
        return words.allSatisfy { (String($0) as NSString).size(withAttributes: [.font: font]).width <= width }
    }

    private var powerTile: some View {
        HeroTile {
            Caption(full: ChargingText.chargingPower, compact: ChargingText.chargingPowerCompact)
            Text(display.watts ?? L.noReading)
                .font(VoltType.chargeTileValue.font)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(display.watts == nil ? VoltPalette.muted : VoltPalette.ok)
                .frame(minHeight: valueMinHeight, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChargingText.chargingPower)
        .accessibilityValue(display.watts ?? L.noReading)
    }

    private var shown: Int { display.shownIndex(preferred: preferred) }

    @ViewBuilder private func timeTile(live: Bool) -> some View {
        let reading = display.readings[min(shown, display.readings.count - 1)]
        if live { liveTime(reading) } else { HeroTile { timeFaces(resting: shown, progress: 0, direction: -1, distance: 0) }.accessibilityHidden(true) }
    }

    /// One face: the reading's name (its dots' room kept, the tile draws them), then the time and its state pill.
    private func timeFace(_ index: Int) -> some View {
        let reading = display.readings[min(index, display.readings.count - 1)]
        return VStack(alignment: .leading, spacing: 4) {
            TimeCaptionRow(caption: Caption(full: reading.labels[0], short: reading.labels[1], compact: reading.labels[2]),
                           dots: display.two, current: index, dotsShown: false)
            HStack(alignment: .center, spacing: 8) {
                // A time takes its narrow rung only where the full one doesn't fit; a state steps down the same way.
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(reading.valueRungs.enumerated()), id: \.offset) { _, text in value(text, muted: reading.muted).fixedSize() }
                    value(reading.valueRungs.last ?? reading.value, muted: reading.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let tag = reading.tag {
                    Text(tag)
                        .font(VoltType.tag.font)
                        .padding(.horizontal, VoltMetrics.tagPaddingHorizontal).padding(.vertical, VoltMetrics.tagPaddingVertical)
                        .background(Capsule().fill(PillStyle.tint(.slowed, dark: scheme == .dark)))
                        .foregroundStyle(PillStyle.ink(.slowed, dark: scheme == .dark))
                }
            }
            .frame(minHeight: valueMinHeight)
        }
    }

    /// The tile's faces as the switch has them (ChargeTimeTile.render), both always measured so the tile keeps one height
    /// whichever shows, and the dots that stay still.
    private func timeFaces(resting: Int, progress: Double, direction: Int, distance: CGFloat) -> some View {
        TimeSwitchFaces(progress: progress, resting: resting, direction: direction, distance: distance, two: display.two,
                        face: { timeFace($0) })
    }

    private func liveTime(_ reading: ChargeTimeReading) -> some View {
        let spoken = ChargingText.heroTime(reading.labels[0], reading.value, tag: reading.tag, status: reading.status)
        let distance = timeFromDrag ? ChargeTimeTileMotion.travel(timeWidth) : ChargeTimeTileMotion.tapTravel(timeWidth)
        return HeroTile {
            timeFaces(resting: display.two ? timeSwitch.resting : shown, progress: display.two ? timeProgress : 0,
                      direction: timeSwitch.direction, distance: distance)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { timeWidth = $0 }
        }
        // The faces slide out to the card's rounded edge, not to its padding (setClipToOutline).
        .clipShape(RoundedRectangle(cornerRadius: VoltMetrics.chargeTileRadius, style: .continuous))
        .overlay {
            ChargeTimeTileTouchSurface(switchable: display.two, tap: tapTime, dragBegan: beginTimeDrag, dragMoved: moveTimeDrag,
                                       dragEnded: endTimeDrag, press: pressTime)
                .accessibilityHidden(true)
        }
        // Android's tooltip: a long press shows what TalkBack says for the time (owner, Dec 9 2026: Android's, not a popover).
        .androidTooltip(spoken, at: timeTooltip)
        .zIndex(1)
        .onAppear { timeSwitch.rest(shown); timeProgress = 0 }
        // A choice made elsewhere (the other Home style, VoiceOver's action, a reading coming or going) lands at rest.
        .onChange(of: shown) { _, now in if now != timeSwitch.target { settleTime(at: now) } }
        .onChange(of: display.two) { _, _ in settleTime(at: shown) }
        .onChange(of: reduceMotion) { _, _ in settleTime(at: timeSwitch.target) }
        .onChange(of: onScreen) { _, now in if !now { settleTime(at: timeSwitch.target) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint(display.two ? ChargingText.timeOther(display.readings[1 - min(shown, 1)].labels[0]) : "")
        .accessibilityAddTraits(display.two ? .isButton : [])
        // VoiceOver's double tap switches as a tap does (Android's click; the touch surface is hidden from VoiceOver, so
        // the tile carries it, #1043 r1 F04); nothing to switch, it does nothing.
        .accessibilityAction { tapTime() }
        // The Switch time action only where there are two readings to switch (Android adds it only when switchable()).
        .accessibilityActions {
            if display.two { Button(ChargingText.timeSwitch) { switchTime() } }
        }
        .accessibilityIdentifier("charging-time-tile")
        #if DEBUG
        .onAppear {
            // The render of the long-press tooltip: -voltRender charging-mid-note, and the render tests' flag.
            if RenderSetup.current?.screen == "charging-mid-note" || Self.rendersTooltip {
                DispatchQueue.main.asyncAfter(deadline: .now() + (Self.rendersTooltip ? 0.3 : 6)) {
                    timeTooltip = CGPoint(x: timeWidth / 2 + VoltMetrics.chargeTilePaddingHorizontal, y: 20)
                }
            }
        }
        #endif
    }

    #if DEBUG
    /// The render tests show the time tile's tooltip, held (ChartsGesturesRenderTests).
    static var rendersTooltip = false
    #endif

    // MARK: the time tile's switch (ChargeTimeTile)

    /// A tap: from rest it heads for the other reading, mid-switch it turns back (ChargeTimeTile.tapSwitch).
    private func tapTime() {
        guard display.two, !timeSwitch.dragging else { return }
        if timeSwitch.atRest { timeFromDrag = false }
        timeSwitch.tap(layoutDirection == .rightToLeft)
        decideTime()
    }

    /// A sideways drag takes over: a switch still moving ends where it was heading first.
    private func beginTimeDrag() {
        guard display.two else { return }
        timeRun += 1
        timeSwitch.startDrag()
        timeFromDrag = true
        jumpTime(Double(timeSwitch.progress))
    }

    private func moveTimeDrag(_ dx: CGFloat) {
        guard timeSwitch.dragging else { return }
        timeSwitch.drag(Float(dx / ChargeTimeTileMotion.travel(timeWidth)))
        jumpTime(Double(timeSwitch.progress))
    }

    /// The lift: past 40%, or flung its own way, it completes; else it returns. A cancelled drag returns.
    private func endTimeDrag(_ velocity: CGFloat?) {
        guard timeSwitch.dragging else { return }
        if let velocity {
            timeSwitch.release(ChargeTimeTileMotion.fling(velocity))
            decideTime()
        } else {
            timeSwitch.cancelDrag()
            runTime()
        }
    }

    /// After a tap or a lift: the choice is saved at once (the parent's switchTime), then the faces run to it.
    private func decideTime() {
        if timeSwitch.target != shown { switchTime() }
        runTime()
    }

    /// ChargeTimeTile.animateToGoal: Motion.CHANGE_MS for a whole switch, STANDARD; at once with Reduce Motion or off screen.
    private func runTime() {
        let from = timeProgress, to = Double(timeSwitch.goal)
        timeRun += 1
        let run = timeRun
        if reduceMotion || !onScreen { settleTime(at: timeSwitch.target); return }
        if from == to { timeSwitch.step(Float(to)); jumpTime(Double(timeSwitch.progress)); return }
        withAnimation(ChargeTimeTileMotion.animation(from: from, to: to)) { timeProgress = to } completion: {
            guard run == timeRun else { return }
            timeSwitch.step(Float(to))
            jumpTime(Double(timeSwitch.progress))
        }
    }

    /// Rests on a reading at once: no half state survives.
    private func settleTime(at reading: Int) {
        timeRun += 1
        timeSwitch.rest(reading)
        jumpTime(0)
    }

    /// The faces to `progress` without a run.
    private func jumpTime(_ progress: Double) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { timeProgress = progress }
    }

    /// The long press shows the tooltip; it goes 1.5 s after the finger lifts.
    private func pressTime(_ at: CGPoint?) {
        timeTooltipRun += 1
        if let at { timeTooltip = at; return }
        let run = timeTooltipRun
        DispatchQueue.main.asyncAfter(deadline: .now() + AndroidTooltip.hideAfter) { if run == timeTooltipRun { timeTooltip = nil } }
    }

    /// Clean's least value height (ChargingFit.VALUE_MIN_DP, times the text size as the value's font grows).
    private var valueMinHeight: CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFontMetrics(forTextStyle: .title1).scaledValue(for: CGFloat(ChargingFit.VALUE_MIN_DP) * VoltTextScale.factor(for: .title),
                                                                compatibleWith: traits)
    }

    private func value(_ text: String, muted: Bool) -> some View {
        Text(text)
            .font((muted ? VoltType.chargeTileValueMuted : VoltType.chargeTileValue).font)
            .monospacedDigit()
            .foregroundStyle(muted ? VoltPalette.muted : VoltPalette.text)
    }
}

/// The two charging tiles' card (Android's InfoCell on the raised colour).
private struct HeroTile<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(.horizontal, VoltMetrics.chargeTilePaddingHorizontal).padding(.vertical, VoltMetrics.chargeTilePaddingVertical)
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            // Android's InfoCell on the raised colour (DashboardScreen.java:2208).
            .background(RoundedRectangle(cornerRadius: VoltMetrics.chargeTileRadius, style: .continuous).fill(VoltPalette.raised))
    }
}

/// A tile's name, stepping down its ladder (full, short, compact) where the longer one doesn't fit on one line.
private struct Caption: View {
    let full: String
    var short: String? = nil
    let compact: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(full)
            if let short, short != full { line(short) }
            line(compact)
            Text(compact).fixedSize(horizontal: false, vertical: true)
        }
        .font(VoltType.chargeTileLabel.font)
        .foregroundStyle(VoltPalette.muted)
    }
    private func line(_ s: String) -> some View { Text(s).lineLimit(1).fixedSize() }
}

/// The time tile's caption row's sizes, which both the row and captionsFit use, so the caption's measured room is the
/// laid-out one.
enum TimeCaptionLayout {
    static let gap: CGFloat = 6, dotSize: CGFloat = 7, dotGap: CGFloat = 5
    /// The row's width the caption can't have: the stack's gap on both sides of its collapsed spacer, and the dots
    /// (#790 r1 P3); with one reading, the one gap before the spacer.
    static func room(dots: Bool) -> CGFloat { dots ? 2 * gap + 2 * dotSize + dotGap : gap }
}

/// The time tile's name and, with two readings, its dots at the far end.
struct TimeCaptionRow<C: View>: View {
    let caption: C
    let dots: Bool
    let current: Int
    /// False: the dots' room only (the time tile draws its dots itself, still while the faces move).
    var dotsShown = true
    var body: some View {
        HStack(alignment: .top, spacing: TimeCaptionLayout.gap) {
            caption
            Spacer(minLength: 0)
            if dots {
                if dotsShown { Dots(fills: Dots.at(current)).padding(.top, 8) } else { Dots(fills: Dots.at(current)).padding(.top, 8).hidden() }
            }
        }
    }
}

/// The time tile's place across the charging hero, for what lines up under it (the estimate tip: EstimateTipSlot's
/// anchor, the tile's start and width).
struct TimeTileColumn: Equatable {
    let leading: CGFloat
    let width: CGFloat
}

private struct TimeTileColumnKey: EnvironmentKey { static let defaultValue: TimeTileColumn? = nil }

extension EnvironmentValues {
    var timeTileColumn: TimeTileColumn? {
        get { self[TimeTileColumnKey.self] }
        set { self[TimeTileColumnKey.self] = newValue }
    }
}

/// The time tile's faces and dots (ChargeTimeTile.render and dispatchDraw), drawn from how far the switch has gone, so a
/// run animates them along ChargeTimeReadings' own curves: the resting face goes with the switch's direction and is gone
/// by 45% of the way; the other comes in from the far side after 40%; each dot fills as its reading comes.
private struct TimeSwitchFaces<Face: View>: View, Animatable {
    var progress: Double
    let resting: Int
    let direction: Int
    let distance: CGFloat
    let two: Bool
    let face: (Int) -> Face

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        typealias R = ChargeTimeReadings
        let p = Float(progress)
        let other = R.other(resting)
        let moving = p > 0
        return ZStack(alignment: .topLeading) {
            face(resting)
                .opacity(Double(R.outgoingAlpha(p)))
                .offset(x: CGFloat(R.outgoingShift(p, direction)) * distance)
                .accessibilityHidden(moving)
            if two {
                face(other)
                    .opacity(moving ? Double(R.incomingAlpha(p)) : 0)
                    .offset(x: moving ? CGFloat(R.incomingShift(p, direction)) * distance : 0)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if two {
                let fill = Double(max(0, min(1, p)))
                Dots(fills: [resting == R.LIMIT ? 1 - fill : fill, resting == R.FULL ? 1 - fill : fill]).padding(.top, 8)
            }
        }
    }
}

/// The time tile's two dots: which reading is shown.
private struct Dots: View {
    /// How much each reading's dot is filled (1 shown): the muted dot, the text colour over it by that much.
    let fills: [Double]
    static func at(_ current: Int) -> [Double] { [current == 0 ? 1 : 0, current == 1 ? 1 : 0] }
    var body: some View {
        HStack(spacing: TimeCaptionLayout.dotGap) {
            ForEach(Array(fills.enumerated()), id: \.offset) { _, fill in
                Circle().fill(VoltPalette.muted.opacity(110.0 / 255))
                    .overlay(Circle().fill(VoltPalette.text).opacity(fill))
                    .frame(width: TimeCaptionLayout.dotSize, height: TimeCaptionLayout.dotSize)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Clean's charge track (ChargeBar.asTrack drawing ChargeTrack.draw): ChargingFit.TRACK_DP thick in the raised colour,
/// TRACK_END_DP in from each end, filled in the accent to the level, with a 2 pt light tick at the limit reaching TICK_DP
/// above and below it (none at 100% or without a limit; ChargeTrackShape). The view is the track and the tick's reach.
struct CleanChargeTrack: View {
    let level: Double?
    let limit: Double?
    let dark: Bool

    var body: some View {
        Canvas { ctx, size in
            let inset = min(CGFloat(ChargingFit.TRACK_END_DP), size.width / 2)
            let w = size.width - 2 * inset, thick = CGFloat(ChargingFit.TRACK_DP), reach = CGFloat(ChargingFit.TICK_DP)
            let top = reach, r = thick / 2
            ctx.translateBy(x: inset, y: 0)
            ctx.fill(Path(roundedRect: CGRect(x: 0, y: top, width: w, height: thick), cornerRadius: r), with: .color(VoltPalette.raised))
            let end = ChargeTrackShape.fillEnd(Float(w), Float(thick), level ?? .nan)
            if !end.isNaN {
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: top, width: CGFloat(end), height: thick), cornerRadius: r), with: .color(VoltPalette.accent))
            }
            let x = ChargeTrackShape.tickAt(Float(w), limit ?? .nan)
            if !x.isNaN {
                let span = ChargeTrackShape.tickSpan(Float(top), Float(thick), Float(reach), Float(reach))
                ctx.fill(Path(CGRect(x: CGFloat(x) - 1, y: CGFloat(span[0]), width: 2, height: CGFloat(span[1] - span[0]))),
                         with: .color(Color.white.opacity(dark ? 220.0 / 255 : 1)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Widgets' stage sizes (DashboardScreen.ChargingHero's Stage, not `clean`): with a charging picture, the percentage on
/// it at ChargePictureFit.widgets' relationship and the stage the picture's floor plus WIDGETS_FOOT_DP; else the photo,
/// 196 pt tall with 20 under it, or no photo (the bar alone). The charge bar's view is 48 to 96 pt tall at the stage's
/// foot, its line 18 pt above that foot.
struct WidgetsStage {
    var height: CGFloat = 0
    var percentSize: CGFloat = 0
    var percentTop: CGFloat = 0
    var floor: CGFloat = 0
    var box: CGFloat = 0
    var shade = ChargePercentShade.NONE
    var shadeSize: CGFloat = 0
    var photoHeight: CGFloat = 0
    var glow: StageLayout.Glow?

    static let photoSide: CGFloat = 196, photoBottom: CGFloat = 20, lineFromFoot: CGFloat = 18
    /// The stage's least height with the photo (DashboardScreen's stage.setMinimumHeight(236)): the photo stands on its
    /// 20 pt above the foot, 20 pt of room over it (#828 r1).
    static let photoStage: CGFloat = 236

    /// ChargeBar.onMeasure: the stage's least height decides the bar's (48 to 96 pt).
    static func barHeight(_ stage: CGFloat) -> CGFloat { max(48, min(96, stage)) }

    static func picture(width: CGFloat, percentFull: CGFloat, growth: Float, kind: ChargePictureKind) -> WidgetsStage? {
        let fit = ChargePictureFit.widgets(Float(width), PercentFont.baselineShare(percentFull), Float(percentFull),
                                           Float(percentFull) / max(1, growth), growth, 1)
        guard fit.box > 0 else { return nil }
        var out = WidgetsStage()
        out.percentSize = CGFloat(fit.text)
        out.percentTop = CGFloat(fit.percentTop)
        out.floor = CGFloat(fit.floor).rounded()
        out.box = CGFloat(fit.box)
        out.height = out.floor + CGFloat(ChargePictureFit.WIDGETS_FOOT_DP)
        out.shade = kind.shade
        out.shadeSize = CGFloat(fit.shadeSize())
        let at = ChargePictureKind.glow(width: width, floor: out.floor, box: out.box)
        let pw = CGFloat(at.width(ChargeWireModels.UT5_MAX)), ph = CGFloat(at.height(ChargeWireModels.UT5_MAX))
        if pw > 0 {
            out.glow = StageLayout.Glow(centre: CGPoint(x: CGFloat(at.left) + pw * 0.4644, y: CGFloat(at.top) + ph * 0.9956),
                                        rx: pw * 0.4549, ry: ph * 0.2494, picture: true)
        }
        return out
    }

    static func photo(width: CGFloat, photo: Bool) -> WidgetsStage {
        var out = WidgetsStage()
        guard photo else { out.height = barHeight(0); return out }
        out.photoHeight = photoSide
        out.height = photoStage
        // A soft glow on the floor under the wheels, on the bar's line (0.42 of the width, 34 pt tall).
        if width > 0 {
            out.glow = StageLayout.Glow(centre: CGPoint(x: width / 2, y: out.height - lineFromFoot), rx: width * 0.42, ry: 34, picture: false)
        }
        return out
    }
}

/// Widgets' charge bar at rest (ChargeBar.drawLine): its floor line 3 pt thick from 6% to 94% of the width, raised grey up
/// to the limit (100 without one) with the charge in red over it, and the limit's mark (4 x 14 pt, rounded) where the
/// scooter reports one. Its drag is Clean's track's (#796) and comes with it.
struct WidgetsChargeBar: View {
    let level: Double?
    let limit: Double?

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            guard w > 0 else { return }
            let start = w * 0.06, end = w * 0.94
            let y = size.height - WidgetsStage.lineFromFoot
            func x(_ v: Double) -> CGFloat { start + (end - start) * CGFloat(max(0, min(100, v)) / 100) }
            let thick = VoltMetrics.chargeTrack
            func line(_ to: Double, _ color: Color) {
                var p = Path(); p.move(to: CGPoint(x: x(0), y: y)); p.addLine(to: CGPoint(x: x(to), y: y))
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: thick, lineCap: .round))
            }
            line(limit ?? 100, VoltPalette.raised)
            if let level, level > 0 { line(level, VoltPalette.accent) }
            if let limit {
                let mw = VoltMetrics.chargeMarkWidth, mh = VoltMetrics.chargeMarkHeight
                ctx.fill(Path(roundedRect: CGRect(x: x(limit) - mw / 2, y: y - mh / 2, width: mw, height: mh), cornerRadius: mw / 2),
                         with: .color(VoltPalette.text))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Saira Bold's metrics for the percentage (Android measures its TextView: the line's height, the baseline below the top).
enum PercentFont {
    private static func font(_ size: CGFloat) -> UIFont? { UIFont(name: Saira.Weight.bold.rawValue, size: max(1, size)) }
    /// The line's height at this size (points, rounded up as a measured view is).
    static func height(_ size: CGFloat) -> Int {
        guard let f = font(size) else { return Int(size.rounded(.up)) }
        return Int((f.ascender - f.descender).rounded(.up))
    }
    /// The baseline below the line's top.
    static func ascender(_ size: CGFloat) -> CGFloat { font(size)?.ascender ?? size * 0.8 }
    /// The digits' height above the baseline.
    static func cap(_ size: CGFloat) -> CGFloat { max(1, font(size)?.capHeight ?? size * 0.7) }
    /// The baseline below the top per point of text size (ChargingHero.baselineShare).
    static func baselineShare(_ size: CGFloat) -> Float { size > 0 ? Float(ascender(size) / size) : 0 }
}

/// Where the stage's parts go for a plan (ChargingHero.onMeasure, Clean): over a charging picture the percentage and the
/// picture are sized together (ChargePictureFit.cleanSlot) and the line moves down with the number; over the model's
/// photo the percentage sits at the stage's top; with neither the percentage and the track are centred together.
struct StageLayout {
    var percentSize: CGFloat = 0
    var percentTop: CGFloat = 0
    /// How far the line above moves down with its number (ChargePictureFit.attached).
    var drop: CGFloat = 0
    /// The track zone's foot in the stage.
    var trackFoot: CGFloat = 0
    /// The picture's floor (where the tyres stand) and reference box; 0: no picture.
    var floor: CGFloat = 0
    var box: CGFloat = 0
    var shade = ChargePercentShade.NONE
    var shadeSize: CGFloat = 0
    /// The photo's side and top; 0: no photo.
    var photoSide: CGFloat = 0
    var photoTop: CGFloat = 0
    var glow: Glow?

    /// The floor glow: a soft ellipse round `centre`, breathing while charging shows (4.4 s with a picture, 3.2 s with
    /// the photo).
    struct Glow {
        let centre: CGPoint
        let rx, ry: CGFloat
        let picture: Bool
        func alpha(_ seconds: Double?) -> CGFloat {
            guard let seconds else { return picture ? 0.85 : 1 }
            let period = picture ? 4.4 : 3.2
            let glow = 0.5 + 0.5 * cos(2 * Double.pi * seconds.truncatingRemainder(dividingBy: period) / period)
            return CGFloat(picture ? 0.81 + 0.07 * (2 * glow - 1) : 0.72 + 0.28 * glow)
        }
    }

    static func make(_ plan: ChargingFit.Plan, area: CGFloat, width: CGFloat, percentFull: CGFloat, growth: Float,
                     picture: ChargePictureKind?, photo: Bool, lineHeight: CGFloat, shortHeight: CGFloat, readingsHeight: CGFloat)
        -> StageLayout {
        var out = StageLayout()
        let stage = CGFloat(plan.stageHeight)
        out.trackFoot = stage
        let side = min(CGFloat(plan.photoHeight), width)
        if let picture, side > 0 {
            // Its tyres stand the prototype's gap above its 8 dp track, measured from the track's foot (pictureFloor).
            let floor = (stage - CGFloat(ChargingFit.TICK_DP) - CGFloat(8 + ChargeWireModels.UT5_MAX.tyreGapDp)).rounded()
            let lift = CGFloat(10)
            let fit = ChargePictureFit.cleanSlot(Int(area.rounded(.down)) - plan.kept, Int(lineHeight.rounded(.up)),
                                                 Int(shortHeight.rounded(.up)), PercentFont.height(percentFull),
                                                 Int(readingsHeight.rounded(.up)), Float(width), Float(stage - floor), Float(lift), 0,
                                                 PercentFont.baselineShare(percentFull), Float(percentFull), growth, growth, 1).fit
            let shownLift = plan.line ? lift : 0
            let drop = max(0, (CGFloat(fit.percentTop) - (0 - shownLift)).rounded())
            out.percentSize = CGFloat(fit.text)
            out.percentTop = -shownLift + drop
            out.drop = drop
            out.floor = floor
            out.box = CGFloat(fit.box)
            out.shade = picture.shade
            out.shadeSize = CGFloat(fit.shadeSize())
            // The picture's floor glow (129 x 34 dp round a point 10 dp left of the wire picture's centre, at its foot).
            let at = ChargePictureKind.glow(width: width, floor: floor, box: out.box)
            let pw = CGFloat(at.width(ChargeWireModels.UT5_MAX)), ph = CGFloat(at.height(ChargeWireModels.UT5_MAX))
            if pw > 0 {
                out.glow = Glow(centre: CGPoint(x: CGFloat(at.left) + pw * 0.4644, y: CGFloat(at.top) + ph * 0.9956),
                                rx: pw * 0.4549, ry: ph * 0.2494, picture: true)
            }
            return out
        }
        out.percentSize = percentFull * CGFloat(plan.percentScale)
        if photo && side > 0 {
            out.photoSide = side
            out.photoTop = CGFloat(plan.photoHeight) - side
            let floor = out.photoTop + side - side * 0.04
            out.glow = Glow(centre: CGPoint(x: width / 2, y: floor), rx: min(width * 0.46, side * 0.85),
                            ry: max(10, min(30, side * 0.2)), picture: false)
            return out
        }
        // No photo for this model: the percentage and the track centred together in the stage (ChargingFit.noPhotoTop).
        if !photo && plan.track && plan.percent {
            let height = PercentFont.height(out.percentSize)
            let under = ChargingFit.TRACK_DP + ChargingFit.TICK_DP + ChargingFit.PHOTO_GAP_DP
            let top = ChargingFit.noPhotoTop(plan.stageHeight, height, under)
            out.percentTop = CGFloat(top)
            if top > 0 { out.trackFoot = CGFloat(top + height + under) }
        }
        return out
    }
}

/// Over the model's photo: a soft fade of the page's colour behind the digits, stopping at their baseline (the
/// mock-up's; Stage.drawChild), so the deck and wheels under the number stay solid.
struct PercentFade: View {
    let centreX: CGFloat
    let baseline: CGFloat
    let cap: CGFloat
    let width: CGFloat
    let dark: Bool

    var body: some View {
        Canvas { ctx, size in
            let rx = max(1, width * 0.62), ry = cap * 0.7, cy = baseline - cap / 2
            let bg = dark ? UIColor(hex: 0x111211) : UIColor(hex: 0xF3F3F0)
            let alphas: [CGFloat] = dark ? [225, 160, 0] : [190, 110, 0]
            let stops = zip(alphas, [0.0, 0.55, 1.0]).map { Gradient.Stop(color: Color(bg.withAlphaComponent($0 / 255)), location: $1) }
            ctx.clip(to: Path(CGRect(x: 0, y: 0, width: size.width, height: baseline)))
            ctx.translateBy(x: centreX, y: cy)
            ctx.scaleBy(x: 1, y: ry / rx)
            ctx.fill(Path(ellipseIn: CGRect(x: -rx, y: -rx, width: 2 * rx, height: 2 * rx)),
                     with: .radialGradient(Gradient(stops: stops), center: .zero, startRadius: 0, endRadius: rx))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// ChargingPillStatus's colours: the accent tint while charging (and to the limit), red-orange hot, blue cold, amber
/// slowed for no named reason, each ink 4.5:1 or more on its tint.
enum PillStyle {
    static func symbol(_ kind: ChargingPillKind) -> String {
        switch kind {
        case .charging, .limit: return "bolt"
        case .hot: return "thermometer.high"
        case .cold: return "snowflake"
        case .slowed: return "gauge.with.dots.needle.0percent"
        }
    }

    static func ink(_ kind: ChargingPillKind, dark: Bool) -> Color {
        switch kind {
        case .charging, .limit: return VoltPalette.accentText
        case .hot: return Color(UIColor(hex: dark ? 0xFF9473 : 0xAE3A12))
        case .cold: return Color(UIColor(hex: dark ? 0x8FC2FF : 0x245C9C))
        case .slowed: return Color(UIColor(hex: dark ? 0xE8A23A : 0x8A5208))
        }
    }

    /// The tint: the base at Android's alpha (dark 34, light 24 of 255).
    static func tint(_ kind: ChargingPillKind, dark: Bool) -> Color {
        let alpha = (dark ? 34.0 : 24.0) / 255
        switch kind {
        case .charging, .limit: return VoltPalette.accent.opacity(alpha)
        case .hot: return Color(UIColor(hex: dark ? 0xF0603A : 0xD2461C)).opacity(alpha)
        case .cold: return Color(UIColor(hex: dark ? 0x8FC2FF : 0x2F6DB5)).opacity(alpha)
        case .slowed: return Color(UIColor(hex: dark ? 0xE8A23A : 0xA8650F)).opacity(alpha)
        }
    }
}
