// Android's sizes in one place. Every Volt screen reads its type and spacing from here (work/ios-port/scale/AUDIT.md).
//
// One iOS point = one Android dp/sp: at Dynamic Type "Large" (iOS's default) the iPhone matches Android at font scale
// 1.0 and Volt's own text size (`text_scale`) 1. Each font stays relative to a text style, so it still grows with
// Dynamic Type from Android's size. Android's file and line are given beside each value (src/com/jjricks/volt/); port
// a new screen with Android's numbers by adding them here, not by guessing new ones.

import SwiftUI
import VoltKit

/// One of Android's `ui.text(…, sp, …)` sizes: Saira at that size, growing with Dynamic Type like `style`.
struct VoltTypeSpec: Equatable {
    let weight: Saira.Weight
    let size: CGFloat
    let style: Font.TextStyle

    init(_ weight: Saira.Weight, _ size: CGFloat, _ style: Font.TextStyle) {
        self.weight = weight
        self.size = size
        self.style = style
    }

    /// Times Volt's own text size (Settings › Text size, VoltTextScale), then Dynamic Type through `style`.
    var font: Font { Saira.font(weight, size * VoltTextScale.factor(for: style), relativeTo: style) }
    /// The same role in another weight (Android's `setTypeface` on a shared size).
    func weight(_ other: Saira.Weight) -> VoltTypeSpec { VoltTypeSpec(other, size, style) }
}

/// Android's text sizes by role (Ui.java's text(), caption(), button(), sectionLabel(), and each screen's own).
enum VoltType {
    // Shared building blocks (Ui.java).
    /// A page's title (MainActivity.java:1966).
    static let pageTitle = VoltTypeSpec(.bold, 24, .largeTitle)
    /// A page header's back link ("‹ Home": MainActivity.backLink, :2029, 13.5 sp medium).
    static let backLink = VoltTypeSpec(.medium, 13.5, .subheadline)
    /// Body text and a row's name (Ui.settingRow, Ui.java:668).
    static let body = VoltTypeSpec(.regular, 15, .body)
    /// A row's name in Controls (Ui.toggleRow's 15 sp heading, Ui.java:588).
    static let rowTitle = VoltTypeSpec(.medium, 15, .body)
    /// A row's value beside its name ("Low", "2 s": Ui.java:670).
    static let rowValue = VoltTypeSpec(.regular, 14, .subheadline)
    /// Battery & charging's charge limit value (ControlsScreen.emphasizeLimit: the row value, semibold).
    static let limitValue = VoltTypeSpec(.semibold, 14, .subheadline)
    /// Ui.caption (Ui.java:215): muted detail lines, notes, status lines.
    static let caption = VoltTypeSpec(.regular, 12, .footnote)
    /// Ui.sectionLabel (Ui.java:290): small capitals, tracked (VoltType.sectionTracking).
    static let sectionLabel = VoltTypeSpec(.semibold, 11, .caption)
    static let sectionTracking: CGFloat = 0.08 * 11
    /// Ui.button's label (Ui.java:254-255).
    static let button = VoltTypeSpec(.semibold, 14, .headline)
    /// A small rounded label ("Current": MoreScreen.java:1008).
    static let pill = VoltTypeSpec(.bold, 11, .caption)
    /// Ui.experimentalTag (Ui.java:301).
    static let tag = VoltTypeSpec(.semibold, 11, .caption)
    /// The red Simulation · Exit banner (MainActivity.java:814).
    static let banner = VoltTypeSpec(.bold, 12, .headline)
    /// Battery & charging's charge invite card: its title (14 sp semibold) and second line (12.5 sp caption)
    /// (MainActivity.chargeInviteBanner).
    static let inviteTitle = VoltTypeSpec(.semibold, 14, .subheadline)
    static let inviteBody = VoltTypeSpec(.regular, 12.5, .footnote)

    // Home (DashboardScreen.java).
    /// The status line above the name (DashboardScreen.java:687).
    static let homeStatus = VoltTypeSpec(.regular, 12.5, .subheadline)
    /// The scooter's name (DashboardScreen.java:701).
    static let homeName = VoltTypeSpec(.bold, 23, .largeTitle)
    /// A card's caption ("Battery": DashboardScreen.java:5115).
    static let cardCaption = VoltTypeSpec(.regular, 13, .subheadline)
    /// The battery card's percentage, at its largest (FittedValue 24…58, DashboardScreen.java:5119).
    static let heroPercent = VoltTypeSpec(.bold, 58, .largeTitle)
    /// The "%" after it: 0.42 of the number (DashboardScreen.java:5422).
    static let heroPercentSign = VoltTypeSpec(.bold, (58 * 0.42).rounded(), .title)
    /// "about 24 mi left" (DashboardScreen.java:5121).
    static let rangeLine = VoltTypeSpec(.regular, 15, .title3)
    /// A reading's name (Odometer, Voltage: DashboardScreen.java:5175, :5495).
    static let readingLabel = VoltTypeSpec(.regular, 12.5, .subheadline)
    /// The battery card's readings (FittedValue 13…20, DashboardScreen.java:5180).
    static let readingValue = VoltTypeSpec(.bold, 20, .title)
    /// A reading tile's value (FittedValue 12…19, DashboardScreen.java:5502).
    static let tileValue = VoltTypeSpec(.bold, 19, .title2)
    /// A reading's unit, drawn small: Android's 0.52 of the value (DashboardScreen.java:1496), never below iOS's
    /// smallest text style (11, caption2), so no unit turns tiny.
    static func unit(of value: VoltTypeSpec) -> VoltTypeSpec {
        VoltTypeSpec(.semibold, max(11, (value.size * 0.52).rounded()), .caption)
    }
    /// With both units, the metric reading on its own line under the imperial one: the battery card's and a tile's,
    /// in the same proportion to their values as before (20 of 28, 18 of 24).
    static let secondaryReading = VoltTypeSpec(.bold, 14, .title3)
    static let secondaryTileReading = VoltTypeSpec(.bold, 14, .title3)
    /// A word in place of a number in a reading tile (Charging, Not charging).
    static let tileWord = VoltTypeSpec(.semibold, 15, .body)
    /// The lock bar's state word (MainActivity.java:2443; 13 sp is its narrow fallback, here minimumScaleFactor).
    static let lockWord = VoltTypeSpec(.semibold, 15, .title3)
    /// The lock row while there is no live state (MainActivity.java:1552).
    static let lockOffline = VoltTypeSpec(.bold, 14, .title3)
    /// A heading line in a card ("Connecting…", a stopped reason): Ui.toggleRow's 15 sp heading (Ui.java:588).
    static let cardHeading = VoltTypeSpec(.semibold, 15, .headline)

    // Charging (ChargingFit.java, DashboardScreen.java).
    /// The charging status pill (ChargingFit.LINE_SP, ChargingFit.java:77).
    static let chargePill = VoltTypeSpec(.semibold, 12.5, .subheadline)
    /// The charging percentage (ChargingFit.PERCENT_SP, ChargingFit.java:70).
    static let chargePercent = VoltTypeSpec(.bold, 60, .largeTitle)
    /// Its "%": 0.4 of the number (DashboardScreen.java:3616).
    static let chargePercentSign = VoltTypeSpec(.bold, 24, .title)
    /// A charging tile's name (DashboardCaption, DashboardCaption.java:30).
    static let chargeTileLabel = VoltTypeSpec(.regular, 12, .subheadline)
    /// The live ride card's elapsed clock (RidesScreen.java:199).
    static let rideElapsed = VoltTypeSpec(.bold, 30, .title)
    /// A charging tile's value: Clean's cap (ChargingFit.VALUE_SP, DashboardScreen.java:3125-3128).
    static let chargeTileValue = VoltTypeSpec(.bold, 21, .title)
    /// A charging tile's value while it waits ("Measuring…"): the same step down as before (22 of 30).
    static let chargeTileValueMuted = VoltTypeSpec(.bold, 15.4, .title)

    // Controls (MainActivity.TopSpeedCard).
    /// "Maximum speed · Sport" (MainActivity.java:4845).
    static let speedTitle = VoltTypeSpec(.medium, 12.5, .headline)
    /// The current maximum (MainActivity.java:4847).
    static let speedNumber = VoltTypeSpec(.bold, 42, .largeTitle)
    /// Its unit (MainActivity.java:4848).
    static let speedUnit = VoltTypeSpec(.regular, 14, .title3)
    /// A speed choice's number (MainActivity.java:4854).
    static let speedChoice = VoltTypeSpec(.bold, 16, .title3)

    // My scooters (MoreScreen.ScooterCard).
    /// A scooter's name (MoreScreen.java:996).
    static let scooterName = VoltTypeSpec(.bold, 19, .title3)
}

/// Android's spacing in dp (Ui.java's card(), button(), and each screen's own).
enum VoltMetrics {
    /// The page's side margin (measured 18 dp on Home, Controls and My scooters at 344 dp).
    static let pageSide: CGFloat = 18
    /// Between cards (Ui.card's bottom margin, Ui.java:251; Home's tiles, DashboardScreen.java:5547).
    static let cardGap: CGFloat = 10
    /// A card's corners (Ui.card, Ui.java:249).
    static let cardRadius: CGFloat = 20
    /// A card's inside (Ui.card, Ui.java:248).
    static let cardPadding: CGFloat = 14
    /// My scooters' cards (MoreScreen.java:988).
    static let scooterCardPadding: CGFloat = 16

    /// A reading tile (DashboardScreen.ReadingTiles): corners, inside, icon, gap.
    static let tileRadius: CGFloat = 20 // DashboardScreen.java:5489
    static let tilePaddingVertical: CGFloat = 12 // :5538
    static let tilePaddingHorizontal: CGFloat = 14 // :5582
    static let tileIcon: CGFloat = 18 // :5493
    static let tileIconGap: CGFloat = 6 // :5537

    /// The battery bar (DashboardScreen.java:5143-5144).
    static let batteryBar: CGFloat = 8
    static let batteryBarAbove: CGFloat = 12

    /// The lock bar: its height is the knob's largest diameter, the knob sits 5 dp in (MainActivity.java:1546, :2410).
    static let lockBarHeight: CGFloat = 58
    static let lockKnobInset: CGFloat = 5
    /// The text lane beside the knob (MainActivity.java:2421, :2508).
    static let lockLane: CGFloat = 18

    /// Ui.button (Ui.java:256-262): 48 dp tall at least, 14 dp corners.
    static let buttonMinHeight: CGFloat = 48
    static let buttonRadius: CGFloat = 14
    static let buttonPaddingHorizontal: CGFloat = 18
    static let buttonPaddingVertical: CGFloat = 12
    /// iOS's smallest tap target; Android's 48 dp is above it, so nothing tappable goes below this.
    static let minTap: CGFloat = 44

    /// Ui.iconSquare beside a row's name (measured 33 dp in Controls: Ui.decorate's 30 dp icon box, Ui.java:360).
    static let rowIcon: CGFloat = 32
    static let rowIconRadius: CGFloat = 10 // Ui.java:333
    /// A settings row (Ui.settingRow, Ui.java:666-667): 56 dp at least, 10 dp above and below.
    static let rowMinHeight: CGFloat = 56
    static let rowPaddingVertical: CGFloat = 10
    /// A row of Settings' index (MoreScreen.indexRow, SettingsRows.MIN_HEIGHT_DP and PAD_DP): 48 dp at least, 8 dp above
    /// and below, shorter than the other settings rows.
    static let indexRowMinHeight = CGFloat(SettingsRows.minHeightDp)
    static let indexRowPaddingVertical = CGFloat(SettingsRows.padDp)
    /// The rows outside Settings' index (MoreScreen.row): 58 dp at least, 9 dp above and below, a 34 dp icon tile.
    static let moreRowMinHeight: CGFloat = 58
    static let moreRowPaddingVertical: CGFloat = 9
    static let moreRowIcon: CGFloat = 34
    /// Between a row's icon and its name (Ui.decorate, Ui.java:363).
    static let rowIconGap: CGFloat = 12
    /// Ui.groupCard (Ui.java:307-310): a card of rows, 12 dp at the sides, 2 dp above and below.
    static let groupCardPaddingHorizontal: CGFloat = 12
    static let groupCardPaddingVertical: CGFloat = 2

    /// Small rounded labels ("Current": MoreScreen.java:1009) and tags (Ui.experimentalTag, Ui.java:303-304).
    static let pillPaddingHorizontal: CGFloat = 8
    static let pillPaddingVertical: CGFloat = 4
    static let tagPaddingHorizontal: CGFloat = 7
    static let tagPaddingVertical: CGFloat = 2
    static let tagRadius: CGFloat = 6

    /// The charging view (ChargingFit.java, DashboardScreen.InfoCell).
    /// The Widgets hero's charge bar at rest: 3 dp (DashboardScreen.java:3098), its limit mark 4 x 14 dp (ChargeBar.java:306).
    static let chargeTrack: CGFloat = 3
    static let chargeMarkWidth: CGFloat = 4
    static let chargeMarkHeight: CGFloat = 14
    static let chargePillPaddingStart: CGFloat = 10 // ChargingFit.java:78
    static let chargePillPaddingEnd: CGFloat = 12
    static let chargePillPaddingVertical: CGFloat = 4
    static let chargeTileRadius: CGFloat = 14 // DashboardScreen.java:2208
    static let chargeTilePaddingHorizontal: CGFloat = 12 // :2207
    static let chargeTilePaddingVertical: CGFloat = 10
    /// The space between Clean's two charging tiles (InfoTiles: 8 dp).
    static let chargeTileGap: CGFloat = 8

    /// The Controls speed card (MainActivity.TopSpeedCard, MainActivity.java:4842-4856).
    static let speedCardPaddingHorizontal: CGFloat = 16
    static let speedCardPaddingTop: CGFloat = 14
    static let speedCardPaddingBottom: CGFloat = 16
    static let speedChoiceMinHeight: CGFloat = 60
    static let speedChoiceGap: CGFloat = 7
    static let speedChoiceRadius: CGFloat = 12

    /// My scooters' picture (MoreScreen.java:994) and the gap to the name (:997).
    static let scooterPictureWidth: CGFloat = 52
    static let scooterPictureHeight: CGFloat = 58
    static let scooterPictureGap: CGFloat = 10
    /// The edit/menu button's target (MoreScreen.java:1004).
    static let scooterMenu: CGFloat = 48
}

/// An SF Symbol at a size in points (Android's icon dp) that grows with Dynamic Type like `style`.
struct VoltSymbolSize: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(_ size: CGFloat, relativeTo style: Font.TextStyle, weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}

extension View {
    /// Android's `icon(key, dp, …)`: a symbol `size` points tall at the default text size.
    func voltSymbol(_ size: CGFloat, relativeTo style: Font.TextStyle = .body, weight: Font.Weight = .regular) -> some View {
        modifier(VoltSymbolSize(size, relativeTo: style, weight: weight))
    }
}

extension VoltTypeSpec {
    /// The UIKit font this role draws with at a Dynamic Type size (Volt's text size included, VoltTextScale.drawnSize),
    /// for measuring text before laying it out (RideTotalsView's ladder measures the real strings at each rung).
    func uiFont(_ size: DynamicTypeSize) -> UIFont {
        let points: CGFloat = VoltTextScale.drawnSize(self, at: size)
        return UIFont(name: weight.rawValue, size: points) ?? .systemFont(ofSize: points)
    }
}
