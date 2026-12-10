// Setup's questions (2.0.8, #994, the owner's variant A: one question a page), as Android's OnboardingScreen asks them:
// "Already have a key or a backup?" (the path page's place: Get started and Run setup again open it, with Skip or
// Cancel in its header), then "Keep using the NAVEE app with this scooter?", then "Best ways for you": the ranked ways
// (VoltKit's SetupWays, the iPhone's build), the first chosen and marked Recommended, the warning card above a new key,
// and every other way under "Other ways". Continue starts the chosen route as the old list's Continue did.
//
// The iPhone asks no checklist ("What do you have?"): none of its ways needs a computer or a cable (SetupWays.asksKit).
// The iPhone has no wide setup layout, so Android's step list beside the questions isn't drawn.
//
// An answer changes only the questions and which way starts chosen: never a key, a profile or a record. Keys still go
// only through the routes' own pages (the typed key's Save, the account number's Save, Make a new owner key), unchanged.

import SwiftUI
import VoltKit

extension SetupSession {
    /// The ways for the answers given so far (the iPhone's build; it asks no ticks and runs on any iOS).
    var ranking: SetupWays.Ranking {
        SetupWays.rank(.IPHONE, have: have, navee: navee, computer: false, cable: false, android11: true, newKeyRefused: newKeyRefused)
    }

    /// The question pages behind the ways page, for these answers: Back walks them, Change returns to the first.
    var questionStack: [Route] {
        SetupWays.asked(.IPHONE, have: have, navee: navee).map { q -> Route in
            switch q {
            case .have: return .setup(.path)
            case .navee, .kit: return .setup(.keep)
            }
        } + [.setup(.ways)]
    }

    /// showWays(): to the ways page with the best way for these answers chosen, its questions behind it. Coming back to
    /// it (Back) keeps the way the rider picked.
    func showWays(router: Router) {
        if let first = SetupFlow.Path(rawValue: ranking.first) { path = first }
        router.path = returnPath + questionStack
    }

    /// answerHave(): one tap answers and moves on, to the NAVEE question without a key, else to the ways.
    func answerHave(_ answer: String, router: Router) {
        have = answer
        if SetupWays.asksNavee(answer) { router.path.append(.setup(.keep)) } else { showWays(router: router) }
    }

    /// answerNavee(): the ways (the iPhone asks no checklist).
    func answerNavee(_ answer: String, router: Router) {
        navee = answer
        showWays(router: router)
    }

    /// Change: back to the first question, the answers kept (outlined there).
    func changeAnswers(router: Router) { router.path = returnPath + [.setup(.path)] }

    /// The refusal Connect showed (OnboardingScreen.refusalShown): which line the connection report names, and a made key
    /// refused (the scooter has an owner) keeps a new key from being recommended for the rest of this setup.
    func recordRefusal(_ word: String?) {
        guard let word else { return }
        refusalShown = word
        if word == SetupWays.SHOWN_NEW_KEY_REFUSED { newKeyRefused = true }
    }

    /// The connection report's view of setup (OnboardingScreen.setupReport): only while setup is under way and this is
    /// its scooter; else "recorded" false. Fixed words only (SetupWays.report).
    /// A setup SetupBack just ended reports what it had (endedReport) until another setup opens. A scooter "Set up
    /// another way" let go of reports the way it was tried with (keepReport), until a later pick tries it again.
    func report(for id: UUID) -> DiagnosticsMap {
        if let kept = letGo[id] { return kept }
        guard id == scooterID || id == createdID else {
            if let ended = endedReport?[id] { return ended }
            return SetupWays.report(way: nil, keepsNavee: nil, shown: nil)
        }
        return setupReport()
    }

    /// This setup's view for its scooters: the way, the NAVEE answer and the refusal shown (any of its scooters alike).
    func setupReport() -> DiagnosticsMap {
        let hasKey = have == SetupWays.HAVE_YES
        return SetupWays.report(way: SetupWays.way(pathSet ? path.rawValue : nil),
                                keepsNavee: SetupWays.keepsNavee(hasKey ? SetupWays.HAVE_YES : SetupWays.HAVE_NO, navee),
                                shown: refusalShown ?? SetupWays.SHOWN_NONE)
    }
}

// MARK: Already have a key or a backup?

struct SetupHaveView: View {
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared

    var body: some View {
        SetupPage(page: .path, title: SetupText.haveTitle, subtitle: SetupText.haveBody) {
            VStack(spacing: SetupLayout.optionGap) {
                SetupChoiceCard(icon: .line("lock"), title: SetupText.haveYes, detail: SetupText.haveYesDetail,
                                selected: session.have == SetupWays.HAVE_YES, chevron: true) { session.answerHave(SetupWays.HAVE_YES, router: router) }
                    .accessibilityIdentifier("setup_have_yes")
                SetupChoiceCard(icon: .line("plus"), title: SetupText.haveNo, detail: SetupText.haveNoDetail,
                                selected: session.have == SetupWays.HAVE_NO, chevron: true) { session.answerHave(SetupWays.HAVE_NO, router: router) }
                    .accessibilityIdentifier("setup_have_no")
            }
            .padding(.top, SetupLayout.optionsTop)
        }
    }
}

// MARK: Keep using the NAVEE app with this scooter?

struct SetupKeepView: View {
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared

    var body: some View {
        let unsure = session.navee == SetupWays.NAVEE_NOT_SURE
        SetupPage(page: .keep, title: SetupText.naveeTitle, subtitle: SetupText.naveeBody) {
            VStack(spacing: SetupLayout.optionGap) {
                SetupChoiceCard(icon: .line("screen"), title: SetupText.naveeKeep, detail: SetupText.naveeKeepDetail,
                                selected: session.navee == SetupWays.NAVEE_KEEP, chevron: true) { answer(SetupWays.NAVEE_KEEP) }
                    .accessibilityIdentifier("setup_navee_keep")
                SetupChoiceCard(icon: .line("plus"), title: SetupText.naveeVoltOnly, detail: SetupText.naveeVoltOnlyDetail,
                                selected: session.navee == SetupWays.NAVEE_VOLT_ONLY, chevron: true) { answer(SetupWays.NAVEE_VOLT_ONLY) }
                    .accessibilityIdentifier("setup_navee_volt_only")
            }
            .padding(.top, SetupLayout.optionsTop)
        } bottom: {
            // "Not sure? Keep it for now": the answer given before is outlined, as the cards are (review F04).
            SetupLink(title: SetupText.naveeNotSure) { answer(SetupWays.NAVEE_NOT_SURE) }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(unsure ? SetupColors.chosen : .clear))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(unsure ? VoltPalette.accent : .clear, lineWidth: SetupLayout.optionStroke))
                .accessibilityAddTraits(unsure ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("setup_navee_not_sure")
        }
    }

    private func answer(_ navee: String) { session.answerNavee(navee, router: router) }
}

// MARK: Best ways for you

struct SetupWaysView: View {
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared

    var body: some View {
        let ways = session.ranking
        SetupPage(page: .ways, title: SetupText.waysTitle) {
            SetupWaysSummary(text: Self.summary(session)) { session.changeAnswers(router: router) }
                .padding(.top, SetupLayout.waysSummaryTop)
            if ways.removeFromNaveeFirst {
                SetupWarningCard(text: SetupText.removeFirst).padding(.top, SetupLayout.warningTop)
            }
            VStack(spacing: SetupLayout.optionGap) {
                ForEach(Array(ways.best.enumerated()), id: \.element.route) { n, way in card(way, recommended: n == 0) }
                if !ways.other.isEmpty {
                    VoltSectionLabel(text: SetupText.waysOther)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("setup_other_ways")
                    ForEach(ways.other, id: \.route) { way in card(way, recommended: false) }
                }
            }
            .padding(.top, SetupLayout.optionsTop)
        } bottom: {
            Button(SetupText.continueLabel) { Self.continueWay(session: session, router: router) }
                .buttonStyle(SetupPrimaryButtonStyle())
        }
    }

    private func card(_ way: SetupWays.Way, recommended: Bool) -> some View {
        let route = SetupFlow.Path(rawValue: way.route) ?? .account
        return SetupChoiceCard(icon: Self.icon(route), title: Self.title(route), detail: Self.detail(route, way.detail),
                               chip: recommended ? SetupText.recommended : nil, selected: session.path == route) { session.path = route }
            .accessibilityIdentifier(SetupWays.tag(way.route))
    }

    /// waysSummary(): the answers in one line (nil before any answer).
    static func summary(_ session: SetupSession) -> String? {
        switch SetupWays.summary(.IPHONE, have: session.have, navee: session.navee, computer: false, cable: false) {
        case .key?: return SetupText.summaryKey
        case .voltOnly?: return SetupText.summaryVoltOnly
        case .kit?: return SetupText.summaryKit
        case .phone?: return SetupText.summaryPhone
        case .keep?: return SetupText.summaryKeep
        case nil: return nil
        }
    }

    /// continueWay(): the chosen route's first page, as "How would you like to set up?" started them. Restore Volt backup
    /// is the backup screens' Restore over the app (Android's RESTORE opens BackupActivity).
    static func continueWay(session: SetupSession, router: Router) {
        switch session.path {
        case .restore: AppSession.current?.askBackup(restore: true)
        case .qr: router.path.append(.setup(.qr))
        case .newKey: router.path.append(.setup(.newKey))
        case .ownerFile: router.path.append(.setup(.ownerFile))
        case .identity: router.path.append(.setup(.identity))
        case .account: router.path.append(.setup(.accountNumber))
        }
    }

    /// wayCard's icons (Ui.drawSymbol keys); the QR code, an iPhone route, has an SF Symbol (IOS-ANDROID-DIFFERENCES).
    static func icon(_ route: SetupFlow.Path) -> SetupCardIcon {
        switch route {
        case .qr: return .symbol("qrcode.viewfinder")
        case .newKey: return .line("plus")
        case .restore, .ownerFile: return .line("download")
        case .identity: return .line("lock")
        case .account: return .line("edit")
        }
    }

    static func title(_ route: SetupFlow.Path) -> String {
        switch route {
        case .qr: return SetupText.qrTitle
        case .newKey: return SetupText.newKeyTitle
        case .restore: return SetupText.restoreTitle
        case .ownerFile: return SetupText.ownerFileTitle
        case .identity: return SetupText.identityTitle
        case .account: return SetupText.accountTitle
        }
    }

    /// The line under a way: its own (USUAL), or what it needs or keeps for these answers.
    static func detail(_ route: SetupFlow.Path, _ detail: SetupWays.Detail) -> String? {
        switch detail {
        case .NEEDS_COMPUTER_CABLE: return SetupText.needsKit
        case .ONLY_WITHOUT_NAVEE: return SetupText.onlyWithoutNavee
        case .KEEPS_NAVEE: return SetupText.keepsNavee
        case .ON_THIS_IPHONE: return SetupText.accountOnThisIPhone
        case .NEEDS_ANDROID_11, .USUAL: break
        }
        switch route {
        case .qr: return SetupText.qrDetail
        case .newKey: return SetupText.newKeyDetail
        case .restore: return SetupText.restoreDetail
        case .ownerFile: return SetupText.ownerFileDetail
        case .identity: return nil
        case .account: return SetupText.accountDetail
        }
    }
}

/// The answers' line above the ways (13 sp muted), with Change (13 sp, in the accent) back to the first question.
struct SetupWaysSummary: View {
    let text: String?
    let change: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // The largest text sizes: Change under the answers, so neither is squeezed into a narrow column.
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) { summary; link }
        } else {
            HStack(alignment: .center, spacing: 8) {
                if text != nil { summary } else { Spacer(minLength: 0) }
                link
            }
        }
    }

    @ViewBuilder private var summary: some View {
        if let text {
            Text(text)
                .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.waysSummaryText), .footnote).font)
                .foregroundStyle(VoltPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var link: some View {
            Button(action: change) {
                Text(SetupText.waysChange)
                    .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.waysSummaryText), .footnote).font)
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(minHeight: SetupLayout.linkMinHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
            .accessibilityIdentifier("setup_ways_change")
    }
}

/// The ways page's warning card (OnboardingScreen.warning): the triangle and the line on a light orange fill.
struct SetupWarningCard: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: SetupLayout.warningGap) {
            VoltLineIcon(key: "warn", size: SetupLayout.warningIcon)
                .foregroundStyle(SetupColors.warnInk)
                .frame(width: SetupLayout.warningIcon, height: SetupLayout.warningIcon)
                .padding(.top, SetupLayout.warningIconTop)
                .accessibilityHidden(true)
            Text(text)
                .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.warningText), .footnote).font)
                .lineSpacing(SetupLayout.warningLineSpacing)
                .foregroundStyle(VoltPalette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, SetupLayout.warningPaddingH)
        .padding(.vertical, SetupLayout.warningPaddingV)
        .background(RoundedRectangle(cornerRadius: SetupLayout.warningRadius, style: .continuous).fill(SetupColors.warnFill))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("setup_remove_from_navee")
    }
}
