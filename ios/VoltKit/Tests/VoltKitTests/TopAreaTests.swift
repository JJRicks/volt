import XCTest
@testable import VoltKit

/// TopArea (tests/TopAreaTest.java's cases, one for one, beyond the parked photo's in HomeHeaderPartsTests) and the
/// parked card's fit in it (DashboardScreen.OverviewCard with `fill`): the sizes Clean Home's battery card takes on the
/// owner's two phones and the simulators the renders use.
final class TopAreaTests: XCTestCase {
    private func h(_ w: Int, _ hgt: Int, _ wide: Bool = false, _ text: Float = 1, above: Int = 0) -> Int {
        TopArea.heightDp(screenWidthDp: w, screenHeightDp: hgt, wide: wide, textScale: text, aboveDp: above)
    }

    func testPhoneAreaFollowsWidth() {
        XCTAssertEqual(h(344, 882), 304, "344x882 cover screen: the Layout Plan's proportion")
        XCTAssertEqual(h(360, 800), 318)
        XCTAssertEqual(h(393, 852), 345, "40.5% of the height, a little under the width's 347")
        XCTAssertEqual(h(412, 901), 364)
        XCTAssertEqual(h(412, 915), 364)
        XCTAssertEqual(h(430, 932), 377)
        let tall = [(344, 882), (360, 800), (393, 852), (412, 901), (412, 915), (430, 932)], area = [304, 318, 345, 364, 364, 377]
        for (i, size) in tall.enumerated() {
            for text: Float in [1, 1.4] {
                XCTAssertEqual(h(size.0, size.1, false, text), area[i], "\(size) at \(text)x")
                XCTAssertGreaterThanOrEqual(size.1 - area[i], TopArea.reserveDp(wide: false, textScale: text) + TopArea.PHONE_SLACK_DP)
            }
        }
    }

    func testShortWindows() {
        XCTAssertEqual(h(411, 731), 296)
        XCTAssertGreaterThanOrEqual(731 - h(411, 731) - TopArea.reserveDp(wide: false, textScale: 1), 40)
        XCTAssertEqual(h(411, 731, false, 1.4), 296)
        XCTAssertEqual(h(360, 640), 259)
        XCTAssertEqual(h(412, 640), 259)
        XCTAssertEqual(h(360, 640, false, 1.4), 291, "the grown minimum")
        XCTAssertEqual(h(344, 560), 227)
        XCTAssertEqual(h(411, 731, false, 1, above: 116), 283, "a three-line Find it nearby card over the area")
        for size in [(411, 731), (360, 640), (344, 560), (412, 901), (344, 882)] {
            for above in [0, 60, 116, 160] {
                for text: Float in [1, 1.4] {
                    let area = h(size.0, size.1, false, text, above: above)
                    let reserve = TopArea.reserveDp(wide: false, textScale: text)
                    let least = max(TopArea.FLOOR_DP, min(TopArea.round(Float(TopArea.MIN_DP) * min(1.3, text)), size.1 - reserve))
                    XCTAssertTrue(area == least || size.1 - above - area - reserve >= TopArea.PHONE_SLACK_DP, "\(size) \(above) \(text)")
                    XCTAssertLessThanOrEqual(area, h(size.0, size.1, false, text), "the card never makes the area taller")
                }
            }
        }
        XCTAssertEqual(h(412, 901, false, 1, above: 116), 364)
        XCTAssertEqual(h(344, 882, false, 1, above: 116), 304)
        XCTAssertEqual(h(360, 640, false, 1, above: 160), 224, "never below the minimum")
        XCTAssertEqual(TopArea.tabletopDp(areaDp: 364, paneRoomDp: 310), 310)
        XCTAssertEqual(TopArea.tabletopDp(areaDp: 304, paneRoomDp: 400), 304)
        XCTAssertEqual(TopArea.tabletopDp(areaDp: 364, paneRoomDp: 150), TopArea.FLOOR_DP)
        XCTAssertEqual(TopArea.tabletopDp(areaDp: 200, paneRoomDp: 150), 200)
    }

    func testTextAndWideWindows() {
        XCTAssertEqual(h(344, 882, false, 1.4), 304)
        XCTAssertEqual(h(300, 915, false, 1.4), 291)
        XCTAssertEqual(h(260, 1100, false, 1.15), 258)
        XCTAssertEqual(h(250, 700), 224)
        XCTAssertEqual(h(300, 700, false, 0.85), 265, "small text never shrinks the share")
        XCTAssertEqual(h(840, 900, true), 378)
        XCTAssertEqual(h(800, 360, true), TopArea.FLOOR_DP)
        XCTAssertEqual(h(600, 2000), 380, "phone maximum")
        XCTAssertEqual(h(1200, 2000, true), 460, "wide maximum")
        XCTAssertEqual(h(0, 0), TopArea.FLOOR_DP)
        XCTAssertEqual(h(-5, -5, false, .nan), TopArea.FLOOR_DP)
        XCTAssertEqual(h(725, 604, true), 254)
        XCTAssertGreaterThanOrEqual(604 - h(725, 604, true), TopArea.reserveDp(wide: true, textScale: 1))
        let short14 = h(725, 604, false, 1.4)
        XCTAssertEqual(short14, 264, "what the window leaves")
        XCTAssertEqual(short14, 604 - TopArea.reserveDp(wide: false, textScale: 1.4))
        for scale: Float in [1, 1.4, 2] {
            XCTAssertEqual(TopArea.reserveDp(wide: true, textScale: scale), TopArea.reserveDp(wide: false, textScale: scale))
        }
        XCTAssertEqual(TopArea.reserveDp(wide: false, textScale: 1), 292)
        XCTAssertEqual(TopArea.reserveDp(wide: false, textScale: 1.4), 340)
        XCTAssertEqual(h(344, 882, false, 1.4), 304)
        XCTAssertEqual(h(412, 915, false, 1.4), 364)
        XCTAssertEqual(h(344, 500, false, 1.4), TopArea.FLOOR_DP)
        // Within the clamp, and never smaller on a taller or wider window.
        for hgt in stride(from: 300, through: 1400, by: 7) {
            for w in stride(from: 240, through: 1000, by: 37) {
                for scale: Float in [0.8, 1, 1.3, 2] {
                    for wide in [false, true] {
                        let v = h(w, hgt, wide, scale)
                        XCTAssertTrue(v >= TopArea.FLOOR_DP && v <= (wide ? TopArea.WIDE_MAX_DP : TopArea.PHONE_MAX_DP))
                        XCTAssertGreaterThanOrEqual(h(w, hgt + 7, wide, scale), v)
                        XCTAssertGreaterThanOrEqual(h(w + 37, hgt, wide, scale), v)
                    }
                }
            }
        }
    }

    func testGaps() {
        for extra in [0, 1, 7, 60, 76, 90, 95] {
            let g = TopArea.parkedGaps(extra)
            XCTAssertEqual(g.count, 3)
            XCTAssertEqual(g.reduce(0, +), extra)
            XCTAssertTrue(g.allSatisfy { $0 >= 0 } && g.max()! < 44)
        }
        for extra in 0...126 {
            let g = TopArea.parkedGaps(extra, most: TopArea.PARKED_GAP_MAX_DP, around: 15)
            XCTAssertEqual(g.count, 4)
            XCTAssertEqual(g.reduce(0, +), extra)
            XCTAssertTrue(g.allSatisfy { $0 >= 0 })
            XCTAssertTrue(g[0] < 40 && g[1] + 15 < 40 && g[2] + 15 < 40 && g[3] < 40, "\(extra): \(g)")
        }
        let at344 = TopArea.parkedGaps(53, most: 39, around: 12), weights = TopArea.parkedGaps(53)
        XCTAssertEqual(Array(at344.prefix(3)), weights)
        XCTAssertEqual(at344[3], 0)
        let g412 = TopArea.parkedGaps(72, most: 39, around: 15)
        XCTAssertEqual(g412[1], 24)
        XCTAssertEqual(g412[0], 32)
        XCTAssertEqual(g412[3], 0)
        XCTAssertEqual(TopArea.parkedGaps(113, most: 39, around: 15), [39, 24, 24, 26], "a sparse card: the rest under the readings")
        let beyond = TopArea.parkedGaps(200, most: 39, around: 15)
        XCTAssertEqual(beyond[0], 39 + 37)
        XCTAssertEqual(beyond[3], 39 + 37)
        let mock = TopArea.parkedGaps(93)
        XCTAssertTrue(abs(mock[0] - 36) <= 1 && abs(mock[1] - 37) <= 1 && abs(mock[2] - 20) <= 1, "\(mock)")
        XCTAssertLessThanOrEqual(TopArea.parkedGaps(TopArea.round(84 * 3))[2], 56)
        XCTAssertEqual(Array(TopArea.parkedGaps(-3).prefix(2)), [0, 0])
    }

    /// TopAreaTest's phones: the percentage, the photo and the gaps at 1x and 1.4x, from the 344 dp phone's line heights.
    func testPhonesGrowTheCard() {
        let phones = [(344, 882), (360, 800), (393, 852), (412, 901), (412, 915), (430, 932)]
        let percent10 = [58, 61, 66, 70, 70, 73], photo10 = [144, 151, 165, 174, 174, 181], photo14 = [102, 118, 151, 170, 170, 181]
        for (i, p) in phones.enumerated() {
            let content = Float(p.0 - 64), card = Float(h(p.0, p.1) - 24)
            XCTAssertEqual(card, Float(h(p.0, p.1, false, 1.4) - 24))
            let growth = ParkedCardFit.growth(contentDp: content, cardDp: card)
            let text = ParkedCardFit.textGrowth(contentDp: content, cardDp: card, textScale: 1)
            XCTAssertEqual(growth, text)
            XCTAssertEqual(growth, min(content / 280, card / 280), accuracy: 1e-4)
            XCTAssertEqual(ParkedCardFit.textGrowth(contentDp: content, cardDp: card, textScale: 1.4), 1)
            XCTAssertEqual(TopArea.round(58 * text), percent10[i])
            let side = ParkedCardFit.photoSideDp(contentDp: content, cardDp: card, textScale: 1, textGrowth: text, wordsDp: 0)
            let side14 = ParkedCardFit.photoSideDp(contentDp: content, cardDp: card, textScale: 1.4, textGrowth: 1, wordsDp: 0)
            XCTAssertEqual(side, photo10[i])
            XCTAssertEqual(side14, photo14[i])
            let small = ParkedCardFit.smallGrowth(text), around = TopArea.round(12 * text)
            let row: Float = max(Float(side), 20.3 * small + 91 * text + 23.7 * small)
            let spare = TopArea.round(card - (row + 8 + Float(2 * around) + 51 * small))
            let gaps = TopArea.parkedGaps(spare, most: TopArea.PARKED_GAP_MAX_DP, around: around)
            XCTAssertGreaterThanOrEqual(spare, 0)
            XCTAssertEqual(gaps.reduce(0, +), spare)
            XCTAssertTrue(gaps[0] < 40 && gaps[1] + around < 40 && gaps[2] + around < 40 && gaps[3] < 40, "\(p): \(gaps)")
        }
        XCTAssertEqual(ParkedCardFit.growth(contentDp: 532, cardDp: Float(h(725, 604, true) - 24)), 1)
        XCTAssertEqual(ParkedCardFit.growth(contentDp: 532, cardDp: Float(h(725, 604, false, 1.4) - 24)), 1)
        XCTAssertEqual(ParkedCardFit.growth(contentDp: 411 - 64, cardDp: Float(h(411, 731) - 24)), 1, "16:9: no growth")
    }

    func testLongLinesGiveWay() {
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 280, cardDp: 280, textScale: 1, textGrowth: 1, wordsDp: 120.3), 144)
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 280, cardDp: 280, textScale: 1, textGrowth: 1, wordsDp: 131), 280 - 10 - 131)
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 280, cardDp: 280, textScale: 1.4, textGrowth: 1, wordsDp: 168.4), 101)
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 280, cardDp: 280, textScale: 1.4, textGrowth: 1, wordsDp: 210), 0)
        let g = ParkedCardFit.textGrowth(contentDp: 348, cardDp: 340, textScale: 1)
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 348, cardDp: 340, textScale: 1, textGrowth: g, wordsDp: 120.3 * ParkedCardFit.smallGrowth(g)), 174)
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 348, cardDp: 340, textScale: 1.4, textGrowth: 1, wordsDp: 168.4), 169)
        let long412: Float = 260 * ParkedCardFit.smallGrowth(g)
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 348, cardDp: 340, textScale: 1, textGrowth: g, wordsDp: long412), 0)
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 348, cardDp: 340, textScale: 1, textGrowth: 1, wordsDp: 260), 78)
        XCTAssertTrue(TopArea.parkedGrowthDropsPhoto(contentDp: 348, cardDp: 340, textScale: 1, textGrowth: g, wordsDp: long412))
        XCTAssertFalse(TopArea.parkedGrowthDropsPhoto(contentDp: 348, cardDp: 340, textScale: 1, textGrowth: g, wordsDp: 120.3 * ParkedCardFit.smallGrowth(g)))
        XCTAssertFalse(TopArea.parkedGrowthDropsPhoto(contentDp: 348, cardDp: 340, textScale: 1, textGrowth: g, wordsDp: 340 * ParkedCardFit.smallGrowth(g)))
        XCTAssertFalse(TopArea.parkedGrowthDropsPhoto(contentDp: 280, cardDp: 280, textScale: 1, textGrowth: 1, wordsDp: 260))
        // #501 finding 1: a model with no photo, Italian, dual units, 1.2x text at 375x812: the grown line would be cut.
        let card375 = Float(h(375, 812, false, 1.2) - 24)
        let text375 = ParkedCardFit.textGrowth(contentDp: 311, cardDp: card375, textScale: 1.2), italian: Float = 16.836 * 18
        XCTAssertGreaterThan(text375, 1)
        XCTAssertFalse(TopArea.parkedGrowthCutsLine(contentDp: 311, photoDp: 0, grownWordsDp: italian))
        XCTAssertTrue(TopArea.parkedGrowthCutsLine(contentDp: 311, photoDp: 0, grownWordsDp: italian * ParkedCardFit.smallGrowth(text375)))
        XCTAssertFalse(TopArea.parkedGrowthCutsLine(contentDp: 348, photoDp: 174, grownWordsDp: 120.3 * ParkedCardFit.smallGrowth(1.21)))
        XCTAssertTrue(TopArea.parkedGrowthCutsLine(contentDp: 348, photoDp: 174, grownWordsDp: 170))
        XCTAssertEqual(ParkedCardFit.photoHeight(row: 100, spare: 80, side: 144), 144)
        XCTAssertEqual(ParkedCardFit.photoHeight(row: 100, spare: 20, side: 144), 120)
        XCTAssertEqual(ParkedCardFit.photoHeight(row: 100, spare: 0, side: 144), 100)
        XCTAssertEqual(ParkedCardFit.photoHeight(row: 100, spare: -5, side: 144), 100)
        XCTAssertEqual(ParkedCardFit.photoHeight(row: 150, spare: 50, side: 144), 150)
    }

    // MARK: the card on the owner's phones and the render simulators

    /// "about 13 mi left" in Saira Regular, about 8.7 em: its width at 15 pt times the growth's small part.
    private func words(_ g: Float) -> Float { 130 * ParkedCardFit.smallGrowth(g) }

    private func fit(_ w: Int, _ hgt: Int, text: Float = 1, photo: Bool = true, range: Bool = true, linesFit: Bool = true,
                     words: ((Float) -> Float)? = nil) -> (area: Int, fit: ParkedCardLayout) {
        let area = h(w, hgt, false, text)
        let f = ParkedCardLayout.fit(areaDp: area, contentDp: Float(w - 64), textScale: text, photoAllowed: photo, rangeWanted: range,
                                     linesFitGrown: linesFit, words: words ?? self.words)
        return (area, f)
    }

    /// The owner's Android phone (443 x 970 dp: 1080 px at 2.4375 px per dp, read off his screenshot: Home's 18 dp side
    /// is 44 px, the card's 14 dp inset 34 px, the Lock bar's 54 dp 132 px, the card's 380 dp 926 px) and his iPhone 14
    /// (390 x 844 pt), as the Java gives them (tests/TopAreaTest.java's model; CardTable in home-card-STATE.md).
    func testOwnersPhones() {
        let android = fit(443, 970)
        XCTAssertEqual(android.area, 380, "the phone maximum")
        XCTAssertEqual(android.fit.growth, min(379 / 280, 356 / 280), accuracy: 1e-6)
        XCTAssertEqual(android.fit.heroSize(58), 74)
        XCTAssertEqual(android.fit.side, 183)
        XCTAssertEqual(android.fit.around, 15)
        let iphone = fit(390, 844)
        XCTAssertEqual(iphone.area, 342, "40.5% of 844, under the width's 345")
        XCTAssertEqual(iphone.fit.growth, min(326 / 280, 318 / 280), accuracy: 1e-6)
        XCTAssertEqual(iphone.fit.heroSize(58), 66)
        XCTAssertEqual(iphone.fit.side, 163)
        XCTAssertEqual(iphone.fit.around, 14)
    }

    func testRenderSimulators() {
        let se = fit(375, 667), i16 = fit(393, 852), max16 = fit(440, 956)
        XCTAssertEqual(se.area, 270)
        XCTAssertEqual(se.fit.growth, 1, "a card no taller than the 344 dp phone's doesn't grow")
        XCTAssertEqual(se.fit.side, 144)
        XCTAssertEqual(i16.area, 345)
        XCTAssertEqual(i16.fit.heroSize(58), 66)
        XCTAssertEqual(i16.fit.side, 165)
        XCTAssertEqual(max16.area, 380)
        XCTAssertEqual(max16.fit.heroSize(58), 74)
        XCTAssertEqual(max16.fit.side, 183)
    }

    /// OverviewCard.spread on the owner's iPhone: the photo grows to its side where the lines leave the room, and the
    /// gaps share exactly what's left, none of them a band.
    func testSpread() {
        let f = fit(390, 844).fit
        // TopAreaTest's line model at this growth: row 150, bar 8, readings 54.
        let s = f.spread(budgetDp: 318, rowDp: 150, barDp: 8, readingsDp: 54)
        XCTAssertEqual(s.photoHeight, 163, "the photo's full side")
        XCTAssertEqual(s.gaps.reduce(0, +), 318 - (163 + 8 + 2 * 14 + 54))
        XCTAssertTrue(s.gaps[0] < 40 && s.gaps[1] + 14 < 40 && s.gaps[2] + 14 < 40 && s.gaps[3] < 40, "\(s.gaps)")
        // A tight card: the photo takes what the lines leave and no more, and no gap goes negative.
        let tight = f.spread(budgetDp: 230, rowDp: 150, barDp: 8, readingsDp: 54)
        XCTAssertEqual(tight.photoHeight, 150, "the words' height")
        XCTAssertEqual(tight.gaps, [0, 0, 0, 0])
        let some = f.spread(budgetDp: 250, rowDp: 150, barDp: 8, readingsDp: 54)
        XCTAssertEqual(some.photoHeight, 150 + 10, "grown by the spare, under its side")
        XCTAssertEqual(some.gaps, [0, 0, 0, 0])
        // No photo (a model without one): everything spare goes to the gaps.
        let bare = fit(390, 844, photo: false).fit
        XCTAssertEqual(bare.side, 0)
        let b = bare.spread(budgetDp: 318, rowDp: 150, barDp: 8, readingsDp: 54)
        XCTAssertEqual(b.photoHeight, 0)
        XCTAssertEqual(b.gaps.reduce(0, +), 318 - (150 + 8 + 28 + 54))
        // No readings: their box and its margin are gone.
        let r = f.spread(budgetDp: 318, rowDp: 150, barDp: 8, readingsDp: 0)
        XCTAssertEqual(r.gaps.reduce(0, +), 318 - (163 + 8 + 14))
    }

    /// The grown sizes give way to the 344 dp ones where they'd cost something (OverviewCard.onMeasure).
    func testGrowthGivesWay() {
        XCTAssertEqual(fit(390, 844, linesFit: false).fit.growth, 1, "a line would give way: the 344 dp sizes")
        XCTAssertEqual(fit(390, 844, linesFit: false).fit.side, 163, "the photo still by the card (parkedGrowth), the words at 1x")
        // A range line that the grown sizes would cut on a model with no photo: the 344 dp sizes.
        let long = fit(390, 844, photo: false, words: { 310 * ParkedCardFit.smallGrowth($0) })
        XCTAssertEqual(long.fit.growth, 1)
        // A line long enough that the grown sizes leave no photo while 1x keeps one.
        let drops = fit(390, 844, words: { 238 * ParkedCardFit.smallGrowth($0) })
        XCTAssertEqual(drops.fit.growth, 1)
        XCTAssertEqual(drops.fit.side, 326 - 10 - 238)
        // Large text: the text keeps its size; the photo still grows with the card, beside words at their room.
        let large = fit(390, 844, text: 1.4)
        XCTAssertEqual(large.fit.growth, 1)
        XCTAssertEqual(large.fit.side, 148, "326 - 10 - 120 x 1.4: the words' room")
        // No range line and no photo: nothing can be cut.
        XCTAssertGreaterThan(fit(390, 844, photo: false, range: false).fit.growth, 1)
        // Not measured yet (no area): the 344 dp card's sizes.
        let none = ParkedCardLayout.fit(areaDp: 0, contentDp: 326, textScale: 1, photoAllowed: true, rangeWanted: true, linesFitGrown: true, words: words)
        XCTAssertEqual(none.growth, 1)
    }
}
