// Android's What's new decision (HomeStyle.showWhatsNew, whatsNewUpdateDue, whatsNewBackgroundNotice, whatsNewShows,
// whatsNewSettled, whatsNewSections, offerSwitch, whatsNewAnswered). The one-time sheet is the update's: an installation
// the seed found updated from a Volt without Clean Home (origin "update") that never answered it, carrying the Clean
// offer, the background-recording notice and the version's changelog; or a restore's background-recording notice alone.
// The iPhone has no earlier Volt to update from (every installation's origin is "install"), Clean only and no
// background-recording switch yet, so today `due` is true only for a restore's notice, and the sheet waits for that
// switch (home-followups-STATE.md).

public enum WhatsNewRules {
    public static let shownKey = "home_whats_new_shown", restoredNoticeKey = "home_whats_new_restored_notice", originKey = "home_style_origin"
    public static let originInstall = "install", originUpdate = "update"
    public static let noticeDone = "done"
    public static let sectionNotice = "notice", sectionOffer = "offer", sectionNotes = "notes"

    /// The update's sheet (offer, notice, notes) is still due: an updated installation that never answered it.
    public static func updateDue(origin: String?, shown: Bool) -> Bool { origin == originUpdate && !shown }

    /// Whether the sheet shows now: due by the update or a restore's notice, on Home, resumed, with neither setup nor
    /// riding mode open.
    public static func shows(origin: String?, shown: Bool, restoredNotice: Bool, onboardingShowing: Bool, riding: Bool,
                             onHome: Bool, resumed: Bool) -> Bool {
        (updateDue(origin: origin, shown: shown) || restoredNotice) && !onboardingShowing && !riding && onHome && resumed
    }

    /// The background-recording notice: Record rides automatically on, and a restore made it due, or an updated
    /// installation that hasn't closed 1.13.2's notice.
    public static func backgroundNotice(origin: String?, autoRecordOn: Bool, legacyNotice: String?, restoredNotice: Bool) -> Bool {
        if !autoRecordOn { return false }
        if restoredNotice { return true }
        return origin == originUpdate && legacyNotice != noticeDone
    }

    /// The Clean offer: no style chosen and Home not already Clean.
    public static func offerSwitch(chosen: Bool, storedStyleIsClean: Bool) -> Bool { !chosen && !storedStyleIsClean }

    public static func hasContent(offer: Bool, backgroundNotice: Bool, hasNotes: Bool) -> Bool { offer || backgroundNotice || hasNotes }

    /// An owner who chose a style sees the sheet only for the notice.
    public static func showsSheet(chosen: Bool, offer: Bool, backgroundNotice: Bool, hasNotes: Bool) -> Bool {
        chosen ? backgroundNotice : hasContent(offer: offer, backgroundNotice: backgroundNotice, hasNotes: hasNotes)
    }

    /// Nothing to show and nothing to decide later: recorded as answered without showing.
    public static func settled(chosen: Bool, backgroundNotice: Bool) -> Bool { chosen && !backgroundNotice }

    /// The notice first (either offer button closes the sheet), then the offer, then the notes.
    public static func sections(offer: Bool, backgroundNotice: Bool, hasNotes: Bool) -> [String] {
        (backgroundNotice ? [sectionNotice] : []) + (offer ? [sectionOffer] : []) + (hasNotes ? [sectionNotes] : [])
    }

    /// The person closed it or acted in it: it counts as shown.
    public static func answered(byPerson: Bool, acted: Bool) -> Bool { byPerson || acted }
}
