// OnboardingScreen.java's layout rules for the setup guide, in dp (= pt on the iPhone): the page scaffold and its header
// (back circle, the seven-segment progress, "n/7" or Skip/Cancel), the path cards, the hero over Welcome and the last
// page, Welcome's tiles, the connect step's title and buttons, and where the last page puts Back up Volt. Pure, so the
// iPhone's screens (App/Sources/Views/Setup) take their numbers from here and the tests pin them to the Java.

public enum SetupLayout {
    // MARK: scaffold (OnboardingScreen.scaffold)

    /// The page's widest (MAX_WIDTH_DP).
    public static let maxWidth = 560.0
    /// page.setPadding(20, 8, 20, 14).
    public static let pageSide = 20.0, pageTop = 8.0, pageBottom = 14.0
    /// content's top padding: 16 under the header, 8 without; 16 below.
    public static func contentTop(header: Bool) -> Double { header ? 16 : 8 }
    public static let contentBottom = 16.0
    /// footer's top padding.
    public static let footerTop = 4.0
    /// heading(): 32 sp on Welcome and the last page ("big"), 26 elsewhere.
    public static func headingSize(big: Bool) -> Double { big ? 32 : 26 }
    /// paragraph(): 14.5 sp muted, 12 dp above; fine(): 12 sp muted, 14 dp above.
    public static let paragraphSize = 14.5, paragraphTop = 12.0, fineSize = 12.0, fineTop = 14.0
    /// primary(): the footer's main button, 16 sp and 56 dp tall at least.
    public static let primaryText = 16.0, primaryMinHeight = 56.0
    /// link(): 14.5 sp in the accent, 48 dp tall at least, 8 dp at the sides.
    public static let linkText = 14.5, linkMinHeight = 48.0

    // MARK: header (OnboardingScreen.header, Progress)

    /// The pages of the iPhone's setup guide.
    public enum Page: Sendable, Equatable {
        case welcome, path, qr, identity, newKey, ownerFile, connect, done
        /// Setup's questions after the first (#994): "Keep using the NAVEE app with this scooter?" and "Best ways for you".
        case keep, ways
    }

    /// number(step): the progress step a page shows. PATH 0; IMPORT and IDENTITY (typed key, made key, the QR code's key
    /// and an owner file) 5; CONNECT 7. Welcome and the last page have no header.
    public static func number(_ page: Page) -> Int {
        switch page {
        case .qr, .identity, .newKey, .ownerFile: return 5
        case .connect: return 7
        case .welcome, .path, .keep, .ways, .done: return 0
        }
    }

    /// scaffold(header): every page but Welcome and the last one.
    public static func hasHeader(_ page: Page) -> Bool { page != .welcome && page != .done }

    /// What the header's end shows: Skip (first-run setup's path page), Cancel (setup run again, its path page), else
    /// the step counter ("5/7"), or nothing at step 0.
    public enum End: Equatable, Sendable { case skip, cancel, counter(Int), none }

    public static func end(_ page: Page, rerun: Bool) -> End {
        if page == .path { return rerun ? .cancel : .skip }
        let n = number(page)
        return n > 0 ? .counter(n) : .none
    }

    /// The back circle (48 dp, its icon 20), the progress bar (24 dp tall, 12 dp each side), the end's 34 dp at least,
    /// its counter 12.5 sp.
    public static let backSide = 48.0, backIcon = 20.0, barHeight = 24.0, barGap = 12.0, endMinWidth = 34.0, counterSize = 12.5

    /// Progress: seven segments; the ones before the current step full, the current one half full, the rest empty.
    public enum Segment: Equatable, Sendable { case empty, half, full }

    public static func segments(current: Int) -> [Segment] {
        (1...7).map { k in k < current ? .full : k == current ? .half : .empty }
    }

    /// Progress.onDraw: segments 5 dp tall, 4 dp apart, (width - 6 gaps) / 7 wide.
    public static let segmentHeight = 5.0, segmentGap = 4.0
    public static func segmentWidth(_ width: Double) -> Double { (width - segmentGap * 6) / 7 }

    // MARK: path cards (OnboardingScreen.option)

    /// 14 dp padding, 76 dp tall at least, 20 dp corners, a 1.5 dp outline; the icon square 46 dp with 13 dp corners and
    /// a 22 dp icon; the title 16 sp bold; the detail 12.5 sp, 4 dp below; 14 dp after the icon, 10 before the 22 dp
    /// radio; 10 dp between cards, the list 16 dp under the heading. The chip (Recommended): 11.5 sp semibold, 9 by 3 dp
    /// padding, 6 dp above the title.
    public static let optionPadding = 14.0, optionMinHeight = 76.0, optionRadius = 20.0, optionStroke = 1.5
    public static let optionSquare = 46.0, optionSquareRadius = 13.0, optionIcon = 22.0
    public static let optionTitle = 16.0, optionDetail = 12.5, optionDetailTop = 4.0
    public static let optionWordsLead = 14.0, optionWordsTrail = 10.0, optionRadio = 22.0, optionGap = 10.0, optionsTop = 16.0
    public static let chipText = 11.5, chipPaddingH = 9.0, chipPaddingV = 3.0, chipBelow = 6.0
    /// The question pages' answer cards (OnboardingScreen.answer, #994): the option card with a 20 dp chevron in the dim
    /// ink for the radio. The ways page's answer line (13 sp, its Change link 13 sp too, 4 dp under the heading) and its
    /// warning card (13 sp, 2 dp extra line spacing, 12 by 10 dp padding, radius 14, 12 dp above; the 18 dp triangle 1 dp
    /// down, 10 dp before the words; the orange at 31 of 255 dark, 26 light).
    public static let answerChevron = 20.0
    public static let waysSummaryText = 13.0, waysSummaryTop = 4.0
    public static let warningText = 13.0, warningLineSpacing = 2.0, warningPaddingH = 12.0, warningPaddingV = 10.0
    public static let warningRadius = 14.0, warningTop = 12.0, warningIcon = 18.0, warningIconTop = 1.0, warningGap = 10.0
    public static func warningFillAlpha(dark: Bool) -> Double { (dark ? 31 : 26) / 255 }

    /// The card's fill when chosen: the surface blended toward the accent (9% dark, 6% light).
    public static func optionBlend(dark: Bool) -> Double { dark ? 0.09 : 0.06 }

    /// OnboardingScreen.blend: each channel base × (1 − amount) + over × amount, rounded (Java's float Math.round).
    public static func blend(_ base: UInt32, _ over: UInt32, _ amount: Double) -> UInt32 {
        let a = Float(max(0, min(1, amount)))
        func channel(_ shift: UInt32) -> UInt32 {
            let b = Float((base >> shift) & 255), o = Float((over >> shift) & 255)
            let mixed: Float = b * (1 - a) + o * a
            return UInt32((mixed + 0.5).rounded(.down)) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }


    // MARK: hero (OnboardingScreen.Hero)

    /// Welcome's hero, and the last page's: 250 dp; a made key's last page gives up height in a short window, to at most a
    /// third of the window's height (screenHeightDp / 3, whole dp) so its note and Back up Volt stay in sight.
    public static func heroHeight(madeKey: Bool, screenHeight: Double) -> Double {
        madeKey ? min(250, (screenHeight / 3).rounded(.down)) : 250
    }

    /// 18 dp between the hero and the heading.
    public static let heroGap = 18.0

    public struct Hero: Equatable, Sendable {
        /// The floor glow: centre x, y and radius (drawn squashed to 28% tall).
        public let glowX: Double, glowY: Double, glowRadius: Double
        /// The photo's frame (nil without a photo).
        public let photo: Rect?
        /// The green badge's centre and radius (the last page only).
        public let badgeX: Double, badgeY: Double, badgeRadius: Double
    }

    public struct Rect: Equatable, Sendable {
        public let x: Double, y: Double, width: Double, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
        public var right: Double { x + width }
    }

    /// Hero.onDraw for a view of width × height and a photo of the given aspect (width / height, nil without one).
    public static func hero(width w: Double, height h: Double, photoAspect: Double?) -> Hero {
        let cx = w / 2
        let glowW = min(w * 0.36, 150), glowY = h - 30
        var imageRight = cx + 60, imageTop = 8.0
        var frame: Rect?
        if let aspect = photoAspect, aspect > 0 {
            var height = h - 12
            var width = height * aspect
            if width > w { width = w; height = width / aspect }
            let r = Rect(x: cx - width / 2, y: h - 4 - height, width: width, height: height)
            frame = r
            imageRight = r.right; imageTop = r.y
        }
        let radius = 24.0
        let bx = min(w - radius - 8, imageRight - radius * 0.6), by = imageTop + radius + 18
        return Hero(glowX: cx, glowY: glowY, glowRadius: glowW, photo: frame, badgeX: bx, badgeY: by, badgeRadius: radius)
    }

    /// The glow's centre alpha (of 255): 150 dark, 95 light; the badge's ring around it 6 dp, its check 3.2 dp.
    public static func glowAlpha(dark: Bool) -> Double { dark ? 150 : 95 }
    public static let badgeRing = 6.0, badgeCheck = 3.2

    // MARK: Welcome's tiles (OnboardingScreen.features)

    /// Four tiles 8 dp apart, 16 dp under the heading: 4 by 12/10 dp padding, 16 dp corners, a 22 dp icon in the accent,
    /// the label 12.5 sp muted on one line, 6 dp under the icon.
    public static let tileGap = 8.0, tilesTop = 16.0, tilePaddingH = 4.0, tilePaddingTop = 12.0, tilePaddingBottom = 10.0
    public static let tileRadius = 16.0, tileIcon = 22.0, tileLabel = 12.5, tileLabelTop = 6.0
    /// The tiles' icons and their catalog keys, in Android's order.
    public static let tiles: [(icon: String, key: String, short: String)] = [
        ("lock", "onboarding_welcome_tile_lock", "onboarding_welcome_tile_lock_short"),
        ("tune", "onboarding_welcome_tile_settings", "onboarding_welcome_tile_settings_short"),
        ("battery", "onboarding_welcome_tile_battery", "onboarding_welcome_tile_battery_short"),
        ("rides", "onboarding_welcome_tile_rides", "onboarding_welcome_tile_rides_short")]
    /// Welcome's footer: Restore Volt backup 8 dp under Get started.
    public static let restoreTop = 8.0

    // MARK: connect step (connectScooter's updater)

    /// The heading: "Connecting to <name>" once a connection is under way (progress 1 or more) for a scooter, else
    /// "Find your scooter".
    public static func connectRetitled(progress: Int, hasScooter: Bool) -> Bool { progress >= 1 && hasScooter }

    public struct ConnectFooter: Equatable, Sendable {
        /// The main button, and whether it says Try again (after an attempt) rather than Connect.
        public let connect: Bool, tryAgain: Bool
        /// Cancel while a connection is trying; Set up another way only after a scooter refused a key Volt made, or
        /// once an attempt stopped while setup's typed key is tied to a scooter that may hold it (#989 F06).
        public let cancel: Bool, otherWay: Bool
        /// After a refused account number's key (#994 F07), while that key isn't tied to a scooter: Set up another way
        /// back to the ways with the account number still chosen, so a corrected number replaces the refused key. Never
        /// beside the link above.
        public var numberWay = false
    }

    public static func connectFooter(busy: Bool, tried: Bool, refusedMadeKey: Bool, tiedTypedKey: Bool = false,
                                     refusedAccountKey: Bool = false) -> ConnectFooter {
        let otherWay = !busy && (refusedMadeKey || tiedTypedKey)
        var footer = ConnectFooter(connect: !busy, tryAgain: tried, cancel: busy, otherWay: otherWay)
        footer.numberWay = !busy && refusedAccountKey && !tiedTypedKey && !otherWay
        return footer
    }

    /// The checklist card: 20 dp corners, 16 by 4 dp padding, 18 dp under the heading; rows 56 dp at least, 10 dp above
    /// and below, the dot 22 dp, the label 15 sp, 14 dp after the dot. The status line 12 sp muted, 14 dp below.
    public static let checklistTop = 18.0, checklistPaddingH = 16.0, checklistPaddingV = 4.0, checklistRowMin = 56.0
    public static let checklistRowPadding = 10.0, checklistDot = 22.0, checklistLabel = 15.0, checklistLabelLead = 14.0
    public static let statusSize = 12.0, statusTop = 14.0

    // MARK: last page (OnboardingScreen.done)

    /// Where Back up Volt goes: pinned in the footer, under the made key's note, above Go to Home (a made key exists
    /// only on this phone); in the page for any other set-up scooter; nowhere without one.
    public enum BackupPlace: Equatable, Sendable { case footer, content, none }

    public static func backupPlace(madeKey: Bool, configured: Bool) -> BackupPlace {
        madeKey ? .footer : configured ? .content : .none
    }

    /// Back up Volt: 54 dp tall at least, 10 dp below, the group 18 dp under the paragraph; the made key's note 13 sp,
    /// 6 dp above and 12 below.
    public static let backupMinHeight = 54.0, backupBelow = 10.0, backupGroupTop = 18.0
    public static let madeNoteSize = 13.0, madeNoteTop = 6.0, madeNoteBelow = 12.0

    // MARK: the made-key popup (KeyPrompt)

    /// Its title: 21 sp bold.
    public static let keyTitleSize = 21.0
}
