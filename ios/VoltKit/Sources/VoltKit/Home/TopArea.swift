// Clean Home's top area (TopArea.java, line for line) and the parked battery card's fit inside it
// (DashboardScreen.OverviewCard's onMeasure, fit, grow and spread with `fill`): one height for every moment, the card's
// content growing with the card from the 344 dp phone, the photo growing into the spare height, and the rest spread
// over the card's gaps. Points on the iPhone stand for Android's dp.

import Foundation

/// The height of Clean Home's top area (TopArea.java): one value for the parked card, the charging view and the recording
/// moment, so the Lock bar and the quick actions never move between them. On a phone it follows the window's width
/// (304 of 344 dp), within 40.5% of the window's height and what the header, Lock bar and quick actions leave.
public enum TopArea {
    public static let PHONE_WIDTH_SHARE: Float = 304 / 344
    public static let WIDE_SHARE: Float = 0.42
    public static let PHONE_HEIGHT_CAP: Float = 0.405
    public static let PHONE_SLACK_DP = 40
    public static let MIN_DP = 224, PHONE_MAX_DP = 380, WIDE_MAX_DP = 460
    public static let MAX_TEXT_GROWTH: Float = 1.3
    public static let RESERVE_DP = 292, RESERVE_TEXT_DP = 120
    public static let FLOOR_DP = 208
    /// The parked card's gaps never reach this (dp): under 40, so none reads as a band.
    public static let PARKED_GAP_MAX_DP = 39

    /// Java's Math.round(float): the nearest whole number, halves up.
    public static func round(_ x: Float) -> Int { Int((x + 0.5).rounded(.down)) }

    /// TopArea.heightDp: the area's height for a window `screenWidthDp` by `screenHeightDp` (the whole window, system
    /// bars included, as Android 15's Configuration gives it to an app targeting 35 or later), with the app's and the
    /// system's text scale together; `aboveDp` is taken by something shown over the area (Find it nearby).
    public static func heightDp(screenWidthDp: Int, screenHeightDp: Int, wide: Bool, textScale: Float, aboveDp: Int = 0) -> Int {
        let growth: Float = textScale.isNaN ? 1 : max(1, min(MAX_TEXT_GROWTH, textScale))
        let minimum = round(Float(MIN_DP) * growth)
        let maximum = wide ? WIDE_MAX_DP : PHONE_MAX_DP
        let height = max(0, screenHeightDp)
        let share: Int
        if wide {
            share = round(Float(height) * WIDE_SHARE)
        } else {
            let byWidth = round(Float(max(0, screenWidthDp)) * PHONE_WIDTH_SHARE)
            let byHeight = round(Float(height) * PHONE_HEIGHT_CAP)
            let byRoom = height - reserveDp(wide: false, textScale: textScale) - PHONE_SLACK_DP - max(0, aboveDp)
            share = min(byWidth, min(byHeight, byRoom))
        }
        let wanted = max(minimum, min(maximum, share))
        return max(FLOOR_DP, min(wanted, height - reserveDp(wide: wide, textScale: textScale)))
    }

    /// TopArea.reserveDp: what the window keeps for the header, the Lock bar and the quick actions (dp).
    public static func reserveDp(wide: Bool, textScale: Float) -> Int {
        let scale: Float = textScale.isNaN ? 1 : max(1, min(2, textScale))
        return round(Float(RESERVE_DP) + Float(RESERVE_TEXT_DP) * (scale - 1))
    }

    /// TopArea.tabletopDp: within the pane above a hinge, never under the floor.
    public static func tabletopDp(areaDp: Int, paneRoomDp: Int) -> Int { min(areaDp, max(FLOOR_DP, paneRoomDp)) }

    /// TopArea.parkedGrowthCutsLine: the range line at the grown size is wider than the room beside the photo.
    public static func parkedGrowthCutsLine(contentDp: Float, photoDp: Float, grownWordsDp: Float) -> Bool {
        let room: Float = contentDp - (photoDp > 0 ? photoDp + Float(ParkedCardFit.photoGapDp) : 0)
        return grownWordsDp > room + 0.5
    }

    /// TopArea.parkedGrowthDropsPhoto: the grown sizes leave no room for the photo the 344 dp sizes keep.
    public static func parkedGrowthDropsPhoto(contentDp: Float, cardDp: Float, textScale: Float, textGrowth: Float, wordsDp: Float) -> Bool {
        if !(textGrowth > 1) { return false }
        if ParkedCardFit.photoSideDp(contentDp: contentDp, cardDp: cardDp, textScale: textScale, textGrowth: textGrowth, wordsDp: wordsDp) > 0 {
            return false
        }
        let atBase: Float = wordsDp / ParkedCardFit.smallGrowth(textGrowth)
        return ParkedCardFit.photoSideDp(contentDp: contentDp, cardDp: cardDp, textScale: textScale, textGrowth: 1, wordsDp: atBase) > 0
    }

    /// TopArea.parkedGaps(int): the spare height above the top row, over the bar and over the readings (39/39/22 of it).
    public static func parkedGaps(_ extra: Int) -> [Int] {
        let e = max(0, extra)
        let above = round(Float(e) * 0.39), under = round(Float(e) * 0.22)
        return [above, e - above - under, under]
    }

    /// TopArea.parkedGaps(int, int, int): the same with no gap past `most`, counting the `around` the bar keeps above
    /// and below itself; what a gap can't take goes above the top row, then to the others, then under the readings.
    public static func parkedGaps(_ extra: Int, most: Int, around: Int) -> [Int] {
        let three = parkedGaps(extra)
        var gaps = [three[0], three[1], three[2], 0]
        let max0 = max(0, most), max12 = max(0, most - max(0, around))
        let limit = [max0, max12, max12, max0]
        var over = 0
        for i in 0..<3 where gaps[i] > limit[i] {
            over += gaps[i] - limit[i]
            gaps[i] = limit[i]
        }
        var i = 0
        while i < 4 && over > 0 {
            let room = min(over, limit[i] - gaps[i])
            gaps[i] += room
            over -= room
            i += 1
        }
        gaps[0] += over / 2
        gaps[3] += over - over / 2
        return gaps
    }
}

/// The parked battery card's sizes in its top area (DashboardScreen.OverviewCard with `fill`, Clean Home): how much its
/// content grows, the photo's side, and, once the lines are measured, the photo's height and the four gaps.
public struct ParkedCardLayout: Equatable {
    /// The growth the content is drawn at: the percentage times this, the label, range line and readings times `small`.
    public let growth: Float
    /// TopArea.parkedSmallGrowth(growth).
    public let small: Float
    /// The photo's side (dp), 0 with no photo.
    public let side: Int
    /// The bar's room above and below it: 12 dp grown with the content (OverviewCard.around).
    public let around: Int

    /// The percentage's largest size (FittedValue.grow: Math.round(maximumSp * growth)).
    public func heroSize(_ base: Float) -> Float { Float(TopArea.round(base * max(1, growth))) }

    /// OverviewCard.onMeasure's choice. `areaDp`: TopArea's height (the card is that less its 12 dp padding above and
    /// below); `contentDp`: the card's content width; `words(g)`: the range line's width at growth g (0 with none);
    /// `linesFitGrown`: the lines measured at the grown sizes fit the card (no range line or row of readings would give
    /// way). The grown sizes give way to the 344 dp ones (growth 1) when they'd cost a line, drop the photo the 344 dp
    /// sizes keep, or cut the range line.
    public static func fit(areaDp: Int, contentDp: Float, textScale: Float, photoAllowed: Bool, rangeWanted: Bool,
                           linesFitGrown: Bool, words: (Float) -> Float) -> ParkedCardLayout {
        // OverviewCard: the budget less nothing (the card's 12 dp padding is outside it); none yet: the 344 dp card's.
        let card: Float = areaDp > 0 ? Float(areaDp - 24) : ParkedCardFit.baseHeightDp
        let grown = areaDp > 0 ? ParkedCardFit.textGrowth(contentDp: contentDp, cardDp: card, textScale: textScale) : 1
        let at = layout(growth: grown, card: card, contentDp: contentDp, textScale: textScale, photoAllowed: photoAllowed,
                        rangeWanted: rangeWanted, words: words)
        if grown > 1 {
            let wordsGrown: Float = rangeWanted ? words(grown) : 0
            let drops = photoAllowed && TopArea.parkedGrowthDropsPhoto(contentDp: contentDp, cardDp: card, textScale: textScale,
                                                                       textGrowth: grown, wordsDp: wordsGrown)
            let cuts = rangeWanted && TopArea.parkedGrowthCutsLine(contentDp: contentDp, photoDp: Float(at.side), grownWordsDp: wordsGrown)
            if !linesFitGrown || drops || cuts {
                return layout(growth: 1, card: card, contentDp: contentDp, textScale: textScale, photoAllowed: photoAllowed,
                              rangeWanted: rangeWanted, words: words)
            }
        }
        return at
    }

    private static func layout(growth: Float, card: Float, contentDp: Float, textScale: Float, photoAllowed: Bool, rangeWanted: Bool,
                               words: (Float) -> Float) -> ParkedCardLayout {
        let measured: Float = rangeWanted ? words(growth) : 0
        let side = photoAllowed ? ParkedCardFit.photoSideDp(contentDp: contentDp, cardDp: card, textScale: textScale,
                                                            textGrowth: growth, wordsDp: measured) : 0
        return ParkedCardLayout(growth: growth, small: ParkedCardFit.smallGrowth(growth), side: side,
                                around: TopArea.round(12 * growth))
    }

    /// OverviewCard.spread: the photo's height and the four gaps (above the top row, over the bar, over the readings,
    /// under them) for a card `budgetDp` tall whose top row (the words) is `rowDp` and whose bar and readings take
    /// `barDp` and `readingsDp` (the readings 0 with none). The photo grows into the spare height first, up to its side
    /// (TopArea.parkedPhotoHeight); the gaps share what's left (TopArea.parkedGaps, none past 39 dp).
    public func spread(budgetDp: Int, rowDp: Int, barDp: Int, readingsDp: Int) -> (photoHeight: Int, gaps: [Int]) {
        // With no readings their box is gone, and so is its margin over them.
        let below: Int = readingsDp > 0 ? 2 * around + barDp + readingsDp : around + barDp
        let lines = max(0, rowDp) + below
        let photo = side > 0 ? ParkedCardFit.photoHeight(row: rowDp, spare: budgetDp - lines, side: side) : 0
        let top = max(max(0, rowDp), photo)
        let gaps = TopArea.parkedGaps(budgetDp - (top + below), most: TopArea.PARKED_GAP_MAX_DP, around: around)
        return (photo, gaps)
    }
}
