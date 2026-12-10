// My scooters (Settings › My scooters, HubPages.SETTINGS_SCOOTERS), as Android's (MoreScreen's scooter list): "Add a
// scooter" first, then a card per saved scooter (ScooterCards.swift: the photo and name, the Current pill and status on
// the current card, the model, "Last connected …", and Connect / Disconnect / Cancel on the current card or "Use this
// scooter" on the others, both in place); then Connection & recording's "Telemetry refresh", "Connect automatically"
// and "Stay connected in background".

import SwiftUI
import UniformTypeIdentifiers
import VoltKit

struct ScootersView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @State private var forgetting: ScooterRow?
    /// Release this scooter (Views/Security/ReleaseViews.swift), and the words for how a release ended or why it can't start.
    @State private var releasing: ScooterRow?
    /// Find at a new address (Views/Setup/FindNearbySheet.swift).
    @State private var finding: FindTarget?
    /// Edit scooter (Views/EditScooterSheet.swift), and what it asked for once it closed.
    @State private var editing: FindTarget?
    @State private var afterEdit: (id: UUID, next: EditScooterNext)?
    /// Edit scooter › Which model is it? / Change model.
    @State private var choosingModel: FindTarget?
    /// Set it aside's confirm (MoreScreen.setAsideUnreadable) is up.
    @State private var confirmingSetAside = false

    /// MoreScreen.addScooter: refused while the scooter can't change (a recording); a simulation ends and the connection
    /// closes, then setup's guide opens on its path page over this one (Cancel comes back here). Refused while the list
    /// is held, before the connection closes (#1004 r1 F03): nothing could be saved.
    private func addScooter() {
        if model.refuseScooterChange() { return }
        if let why = model.heldRefusal() { model.rides.notify(why); return }
        if model.connection?.isSimulated == true { model.exitSimulation() }
        model.disconnect()
        SetupSession.open(router: router, rerun: true)
    }

    /// FindNearby.offerRow: a saved scooter with an address and a serial; never while simulating.
    private func findAction(_ id: UUID) -> (() -> Void)? {
        guard let s = model.saved.first(where: { $0.id == id }), model.connection?.isSimulated != true,
              FindNearby.offerRow(savedMac: s.hardwareAddress, savedSerial: s.serial) else { return nil }
        return { finding = FindTarget(id: id) }
    }

    /// MoreScreen's Release tap: releaseReady first (connected to this scooter, parked, nothing waiting), else its words.
    private func startRelease(_ row: ScooterRow) {
        // MoreScreen.releaseReady: a refusal is a toast (host.toast), as the outcome is.
        if let why = model.releaseRefusal(row.id) { model.rides.notify(why); return }
        releasing = row
    }

    /// Edit scooter closed after one of its buttons: the next sheet opens over My scooters (Android opens it as the
    /// dialog goes).
    private func editClosed() {
        guard let pending = afterEdit else { return }
        afterEdit = nil
        let id = pending.id, next = pending.next
        guard let row = model.rows().first(where: { $0.id == id }) else { return }
        switch next {
        case .model: choosingModel = FindTarget(id: id)
        case .release: startRelease(row)
        case .forget: forgetting = row
        case .find: if let find = findAction(id) { find() }
        }
    }

    var body: some View {
        VoltPage(title: L.scooters) {
            // My scooters needs the scooter's service on Android: with Bluetooth refused, the card that asks for it.
            BluetoothAllowCard(hub: model.bluetooth)
            // Android's addScooter: setup's guide again from its path page (OnboardingScreen.restart), Cancel back here.
            Button { addScooter() } label: {
                // Ui.secondaryButton (MoreScreen.java:914): the 14 sp semibold label centred, an icon square at the start.
                VoltCard(padding: VoltMetrics.cardPadding - 2, outlined: true) {
                    HStack(spacing: VoltMetrics.rowIconGap) {
                        VoltIconSquare(symbol: "plus")
                        Text(L.addScooter)
                            .font(VoltType.button.font)
                            .foregroundStyle(VoltPalette.text)
                            .frame(maxWidth: .infinity)
                        // Balances the icon so the words sit in the middle, as on Android.
                        Color.clear.frame(width: 1, height: 1)
                    }
                }
            }
            .buttonStyle(.voltTile())

            // Saved scooter data Volt can't read (SavedScooterStore.held, design A): the notice and Set it aside, between
            // Add a scooter and the cards, as Android's heldNotice.
            if model.store.held { HeldNotice { if !model.refuseScooterChange() { confirmingSetAside = true } } }

            let rows = model.rows()
            if rows.isEmpty {
                Text(L.emptyScooters)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.vertical, 8)
            }
            let unavailable = model.scooterChangeUnavailable() != nil
            // "Last connected …" ages while the page is open, as Android's page refreshes every second (automaticRefresh).
            if !rows.isEmpty { TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    ForEach(rows) { row in
                        if let state = model.cardState(row.id, now: context.date) {
                            ScooterCard(row: row, state: state, photo: model.store.scooter(row.id).flatMap(ScooterCard.photo),
                                        blocked: unavailable,
                                        connect: { model.connectScooterInPlace(row.id) },
                                        use: { model.useScooter(row.id) },
                                        edit: { editing = FindTarget(id: row.id) },
                                        notify: { model.rides.notify($0) })
                        }
                    }
                }
            } }

            // Connection & recording (moved here from App preferences on Android): Telemetry refresh with its value,
            // Connect automatically, then Stay connected in background with Android's sub-line; MoreScreen.row's size
            // and icon tiles (clock, bluetooth, bluetooth).
            SettingsLabel(text: L.connectionSection)
            SettingsGroup {
                SettingsActionRow(title: L.telemetryRefresh, value: ConnectionSettings.refreshValue(model.refreshMs), style: .more,
                                  icon: "clock", identifier: "telemetry-refresh") { router.settingsSheet = .telemetryRefresh }
                Divider().overlay(VoltPalette.outline).padding(.leading, 18)
                SettingsToggleRow(title: L.autoConnect, style: .more, icon: "bluetooth",
                                  isOn: Binding(get: { model.autoConnect }, set: { model.autoConnect = $0 }))
                Divider().overlay(VoltPalette.outline).padding(.leading, 18)
                SettingsToggleRow(title: L.backgroundConnection, subtitle: L.backgroundConnectionSub, style: .more, icon: "bluetooth",
                                  isOn: Binding(get: { model.backgroundConnection }, set: { model.backgroundConnection = $0 }))
            }
        }
        .navigationTitle("")
        // MoreScreen.setAsideUnreadable's confirm: the title is the button's words, then Cancel and Set it aside.
        .alert(TextCatalog.string("more_scooters_unreadable_set_aside"), isPresented: $confirmingSetAside) {
            Button(L.cancel, role: .cancel) {}
            Button(TextCatalog.string("more_scooters_unreadable_set_aside")) { model.setAsideUnreadable() }
        } message: {
            Text(TextCatalog.string("more_scooters_unreadable_confirm_body"))
        }
        #if DEBUG
        .renderAsk("scooters-set-aside", after: 2) { confirmingSetAside = true }
        // Renders only (-voltScroll bottom): the Connection & recording rows in sight.
        .defaultScrollAnchor(UserDefaults.standard.string(forKey: "voltScroll") == "bottom" ? .bottom : nil)
        .onAppear {
            // Renders only (-voltSecuritySheet release): Release's sheet for the first scooter.
            if SecurityRenderScenes.sheet() == "release", let row = model.rows().first {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { releasing = row }
            }
        }
        .onReceive(router.$renderForget) { id in
            guard let id, let row = model.rows().first(where: { $0.id == id }) else { return }
            forgetting = row
        }
        .onReceive(router.$renderEdit) { target in
            guard let target else { return }
            if target.model { choosingModel = FindTarget(id: target.id) } else { editing = FindTarget(id: target.id) }
        }
        #endif
        .sheet(item: $finding, onDismiss: { if model.connection?.findPick != nil { router.path = [] } }) { target in
            FindNearbySheet(scooterID: target.id).environmentObject(model).environmentObject(model.bluetooth)
        }
        .sheet(item: $editing, onDismiss: editClosed) { target in
            EditScooterSheet(id: target.id, opened: EditScooterSheet.openingName(model.store.scooter(target.id)),
                             release: model.releaseOffered(target.id), find: findAction(target.id) != nil) { next in
                afterEdit = (target.id, next)
            }
            .environmentObject(model)
        }
        .sheet(item: $choosingModel) { target in
            OwnerModelSheet(id: target.id).environmentObject(model)
        }
        .sheet(item: $releasing) { row in
            // MoreScreen.releaseEnded: Released, Refused or Not sent as a toast (Volt's message line), not a dialog, held
            // while a sheet is up (AppModel.announceRelease); a release sent but not confirmed says nothing here.
            ReleaseSheet(row: row) { outcome in model.announceRelease(outcome) }
            .environmentObject(model)
        }
        .sheet(item: $forgetting) { row in
            ForgetSheet(row: row)
            // The sheet covers the window's overlay: "Stop the recording first" shows on the sheet itself.
            .overlay(alignment: .bottom) { RideOverlay() }
            .environmentObject(model)
        }
    }
}

/// MoreScreen.telemetryRate: "Rides always 2 s", then 2, 5 or 10 seconds; a choice is saved at once (the dialog stays
/// open), Done closes it.
struct TelemetryRefreshSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let selection = Binding(get: { ConnectionSettings.refreshChoice(model.refreshMs) },
                                set: { model.refreshMs = ConnectionSettings.refreshChoicesMs[$0] })
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L.telemetryRefreshRides).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    TelemetryRefreshChoices(selection: selection)
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.top, 8)
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(L.telemetryRefresh)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The three choices side by side in Volt's type (Android's SegmentedSelector), or, when they don't fit at the text size
/// drawn (Volt's own Text size and the iPhone's together), one under another: never a word cut or squeezed.
struct TelemetryRefreshChoices: View {
    @Binding var selection: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            RefreshSegments(selection: $selection)
            RefreshChoiceList(selection: $selection)
        }
        .accessibilityIdentifier("telemetry-refresh-choice")
    }
}

private struct RefreshSegments: View {
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(L.telemetryRefreshChoices.enumerated()), id: \.offset) { index, words in
                Button { selection = index } label: {
                    Text(words)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.text)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(Capsule().fill(index == selection ? VoltPalette.raised : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.voltPill)
                .accessibilityAddTraits(index == selection ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(VoltPalette.surface))
        .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
    }
}

/// Telemetry refresh's choices one under another, the chosen one ticked.
private struct RefreshChoiceList: View {
    @Binding var selection: Int

    var body: some View {
        VoltCard(padding: 0, clips: true) {
            VStack(spacing: 0) {
                ForEach(Array(L.telemetryRefreshChoices.enumerated()), id: \.offset) { index, words in
                    if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.leading, VoltMetrics.cardPadding) }
                    Button { selection = index } label: {
                        HStack {
                            Text(words)
                                .font(VoltType.rowTitle.font)
                                .foregroundStyle(VoltPalette.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if index == selection {
                                Image(systemName: "checkmark").foregroundStyle(VoltPalette.accentText).accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, VoltMetrics.cardPadding)
                        .padding(.vertical, VoltMetrics.rowPaddingVertical)
                        .frame(minHeight: VoltMetrics.rowMinHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.voltRow)
                    .accessibilityAddTraits(index == selection ? .isSelected : [])
                }
            }
        }
    }
}

struct ScooterCard: View {
    /// What comes and goes on a scooter card through Motion.reveal: the state line, Last connected, Connect or Use.
    static func reveals(_ state: ScooterCardState) -> [Bool] { [state.stateLine, state.lastConnected != nil, state.current] }

    let row: ScooterRow
    let state: ScooterCardState
    /// The model's photo (ScooterPhotos.show), nil for the 28 dp scooter glyph.
    let photo: UIImage?
    /// A recording (or the ride library starting) blocks a change: the buttons dim but still say why when tapped.
    var blocked = false
    let connect: () -> Void
    let use: () -> Void
    /// The pencil: Edit scooter (name, model, Release, Forget, Find at a new address).
    let edit: () -> Void
    /// A short message (Android's toast): Copy's "Account number copied."
    var notify: (String) -> Void = { _ in }
    /// The rider tapped Show on this card's account number; a card built again starts hidden, and leaving the active
    /// state (the app switcher, another app, the screen locking) hides it first, so the switcher's snapshot keeps no
    /// picture of it (MoreScreen.accountPause). No screenshot blocking (owner's rule).
    @State private var accountShown = ScooterCard.startsShown
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    /// Renders only (-voltRender scooters-account-shown): the account number's digits showing.
    nonisolated(unsafe) static var renderAccountShown = false
    static var startsShown: Bool { renderAccountShown }
    #else
    static var startsShown: Bool { false }
    #endif
    @ScaledMetric(relativeTo: .title3) private var pictureWidth: CGFloat = VoltMetrics.scooterPictureWidth
    @ScaledMetric(relativeTo: .title3) private var pictureHeight: CGFloat = VoltMetrics.scooterPictureHeight
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The saved scooter's photo (its saved model, as Android's item.savedDescriptor()).
    static func photo(_ s: SavedScooter) -> UIImage? {
        ParkedPhoto.image(for: s.descriptor)
    }

    var body: some View {
        // MoreScreen.ScooterCard (:986-1022): 16 dp inside (14 at the foot), the picture and name, the Current pill and
        // status 8 dp under them, the model 8 dp under that, "Last connected" 5 dp under it, the button 12 dp under it.
        VoltCard(padding: VoltMetrics.scooterCardPadding, outlined: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: VoltMetrics.scooterPictureGap) {
                    // At the accessibility sizes the name takes the picture's room, so it never breaks inside a word.
                    if !typeSize.isAccessibilitySize { picture }
                    Text(row.title)
                        .font(VoltType.scooterName.font)
                        .foregroundStyle(VoltPalette.text)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, VoltMetrics.scooterMenu)
                }
                if state.stateLine {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { pill; status }
                        VStack(alignment: .leading, spacing: 6) { pill; status }
                    }
                    .padding(.top, 8)
                    .voltRevealed()
                }
                Text(state.model)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.top, 8)
                if let last = state.lastConnected {
                    Text(last)
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                        .padding(.top, 5)
                        .accessibilityIdentifier("scooter-last-connected")
                        .voltRevealed()
                }
                if let number = state.account {
                    ScooterAccountRow(number: number, shown: accountShown, scooter: row.title,
                                      toggle: { accountShown.toggle() }, copy: { copyAccount(number) })
                        .padding(.top, 10)
                }
                Group {
                    if state.current {
                        Button(state.action, action: connect)
                            .buttonStyle(VoltPrimaryButtonStyle())
                            .accessibilityLabel(TextCatalog.string("more_scooters_action_named", state.action, row.title))
                            .accessibilityIdentifier("scooter-connect")
                            .voltRevealed()
                    } else {
                        Button(TextCatalog.string("more_scooters_use"), action: use)
                            .buttonStyle(VoltSecondaryButtonStyle())
                            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                                .strokeBorder(VoltPalette.outline, lineWidth: 1))
                            .accessibilityLabel(TextCatalog.string("more_scooters_use_named", row.title))
                            .accessibilityIdentifier("scooter-use")
                            .voltRevealed()
                    }
                }
                .opacity(blocked ? 0.5 : 1)
                .padding(.top, 12)
            }
            // MoreScreen.refreshProfiles (:3526-3573): the Current pill and state line, Last connected, and Connect / Use
            // fade in and out while the card glides (D5).
            .voltReveals(ScooterCard.reveals(state))
            .onChange(of: scenePhase) { _, phase in if phase != .active { accountShown = false } }
            .onChange(of: state.account) { _, number in if number == nil { accountShown = false } }
            .overlay(alignment: .topTrailing) {
                Button(action: edit) {
                    // Android's pencil button (MoreScreen.java:1000-1004): an 18 dp glyph on a raised 48 dp square, 14 dp corners.
                    Image(systemName: "pencil")
                        .voltSymbol(18, weight: .semibold)
                        .foregroundStyle(VoltPalette.muted)
                        .frame(width: VoltMetrics.scooterMenu, height: VoltMetrics.scooterMenu)
                        .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.voltRow)
                // MoreScreen :3356: "Edit <name>", its tooltip "Edit scooter".
                .accessibilityLabel(TextCatalog.string("more_scooters_edit_named", row.title))
                .accessibilityIdentifier("scooter-edit")
            }
        }
    }

    /// MoreScreen.copyAccount: only while the digits show. This device only and gone after two minutes, as the owner
    /// key's Copy (iOS has no sensitive-clip flag like Android 13's), then Android's own confirmation.
    private func copyAccount(_ number: AccountNumber.Shown) {
        guard accountShown else { return }
        UIPasteboard.general.setItems([[UTType.plainText.identifier: number.digits]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
        notify(TextCatalog.string("more_scooters_account_copied"))
    }

    /// The 52 × 58 dp picture: the model's photo fitted inside, else the 28 dp scooter glyph centred.
    @ViewBuilder private var picture: some View {
        Group {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFit()
            } else {
                VoltLineIcon(key: "scooter", size: 28, fallback: "scooter").foregroundStyle(VoltPalette.muted)
            }
        }
        .frame(width: pictureWidth, height: pictureHeight)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var pill: some View {
        if state.current { VoltPill(text: L.currentScooter) }
    }

    private var status: some View {
        Text(state.status)
            .font(VoltType.caption.font)
            .foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// My scooters' NAVEE account number (MoreScreen.ScooterCard's account row): its caption, then eight dots (the same
/// for every number, so they say nothing of its length) or the digits, with Show / Hide and, while the digits show,
/// Copy. The dots aren't read aloud: the caption and Show say it all.
struct ScooterAccountRow: View {
    let number: AccountNumber.Shown
    let shown: Bool
    /// The scooter's name, so VoiceOver tells two cards' buttons apart ("Show Home UT5 MAX").
    let scooter: String
    let toggle: () -> Void
    let copy: () -> Void

    /// Eight bullets (U+2022).
    static let mask = String(repeating: "\u{2022}", count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(TextCatalog.string("more_scooters_account_number"))
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
            // One line of digits, never broken; Show/Hide and Copy beside them while they fit, else below (Android #991).
            AccountLine(gap: 8) {
                value
                let label = TextCatalog.string(shown ? "more_scooters_account_hide" : "more_scooters_account_show")
                chip(label, action: toggle)
                    .accessibilityLabel(TextCatalog.string("more_scooters_action_named", label, scooter))
                    .accessibilityIdentifier("account_show")
                if shown {
                    let copyWord = TextCatalog.string("onboarding_helper_copy")
                    chip(copyWord, action: copy)
                        .accessibilityLabel(TextCatalog.string("more_scooters_action_named", copyWord, scooter))
                        .accessibilityIdentifier("account_copy")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account_row")
    }

    /// 16 sp semibold, left to right whatever the language; letter-spaced a little more as dots.
    @ViewBuilder private var value: some View {
        let font = VoltTypeSpec(.semibold, 16, .body).font
        if shown {
            Text(verbatim: number.digits)
                .font(font).tracking(16 * 0.04)
                .foregroundStyle(VoltPalette.text)
                .environment(\.layoutDirection, .leftToRight)
                .lineLimit(1)
                .accessibilityIdentifier("account_value")
        } else {
            Text(verbatim: ScooterAccountRow.mask)
                .font(font).tracking(16 * 0.12)
                .foregroundStyle(VoltPalette.text)
                .lineLimit(1)
                .accessibilityHidden(true)
                .accessibilityIdentifier("account_value")
        }
    }

    /// Ui.chip: 12.5 sp, 14 pt either side, on the raised fill, a 48 pt tall target.
    private func chip(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(VoltTypeSpec(.regular, 12.5, .footnote).font)
                .foregroundStyle(VoltPalette.text)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 14).padding(.vertical, 6)
                .frame(minWidth: 48, minHeight: 36)
                .background(Capsule().fill(VoltPalette.raised))
                .frame(minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltPill)
    }
}

/// MoreScreen.AccountLine (Android #991): the account line's first view (the digits or the dots) on one line at its own
/// width, never broken, and the rest (Show/Hide, Copy) at the line's end while everything fits beside it
/// (AccountNumber.buttonsBelow), else on the line below, at its start, 4 pt under it. Digits wider than the line on
/// their own (only past the largest text sizes) keep the line's width and stay one line.
struct AccountLine: Layout {
    let gap: CGFloat

    private struct Measured { let value: CGSize; let shown: CGFloat; let buttons: [CGSize]; let below: Bool
        var tall: CGFloat { buttons.map(\.height).max() ?? 0 }
        var row: CGFloat { buttons.map(\.width).reduce(0, +) }
    }

    private func measure(_ width: CGFloat?, _ subviews: Subviews) -> Measured {
        let value = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        let buttons: [CGSize] = subviews.dropFirst().map { $0.sizeThatFits(.unspecified) }
        let limit = width ?? .infinity
        var below = false
        if !buttons.isEmpty, limit.isFinite {
            let widths: [Int] = buttons.map { Int($0.width.rounded(.up)) }
            below = AccountNumber.buttonsBelow(width: Int(limit.rounded(.down)), value: Int(value.width.rounded(.up)), buttons: widths, gap: Int(gap))
        }
        return Measured(value: value, shown: min(value.width, limit), buttons: buttons, below: below)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let m = measure(proposal.width, subviews)
        let between: CGFloat = gap * CGFloat(max(0, m.buttons.count - 1))
        let beside: CGFloat = m.buttons.isEmpty ? m.shown : m.shown + gap + m.row + between
        let stacked: CGFloat = max(m.shown, m.row + between)
        let height: CGFloat = m.below ? m.value.height + 4 + m.tall : max(m.value.height, m.tall)
        return CGSize(width: proposal.width ?? (m.below ? stacked : beside), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let value = subviews.first else { return }
        let m = measure(bounds.width, subviews)
        let lineTall: CGFloat = max(m.tall, m.value.height)
        let valueTop: CGFloat = m.below ? bounds.minY : bounds.minY + (lineTall - m.value.height) / 2
        value.place(at: CGPoint(x: bounds.minX, y: valueTop), proposal: ProposedViewSize(width: m.shown, height: m.value.height))
        let top: CGFloat = m.below ? bounds.minY + m.value.height + 4 : bounds.minY
        let rowTall: CGFloat = m.below ? m.tall : lineTall
        var x: CGFloat = m.below ? bounds.minX : bounds.maxX - m.row - gap * CGFloat(max(0, m.buttons.count - 1))
        for (i, button) in subviews.dropFirst().enumerated() {
            let size = m.buttons[i]
            button.place(at: CGPoint(x: x, y: top + (rowTall - size.height) / 2), proposal: ProposedViewSize(size))
            x += size.width + gap
        }
    }
}

/// Shows an owner key about to be replaced (masked, with reveal and Copy) and holds the action until the owner confirms
/// they've saved it (ForgetGate): an Add that would replace a key still waiting for its owner check. (Forget asks
/// Android's question instead: ForgetSheet.)
struct KeySaveSheet: View {
    let title: String
    let subtitle: String
    let saveTitle: String
    let saveBody: String
    let actionTitle: String
    /// Every key the action would delete or replace (saved, and a pending new one), each shown before the owner
    /// confirms. Empty: no key (then the action needs no confirmation).
    let keys: [(key: String, pending: Bool)]
    /// Runs the action; returns false if refused.
    let act: (_ confirmedSaved: Bool) -> Bool
    /// Shown inside the sheet when the action fails once the owner confirmed (Add's Keychain save); nil shows nothing.
    var failure: String? = nil

    /// Add with another key while one is waiting for the owner check: the scooter may already be tied to that one.
    static func replacePending(_ pending: String, add: @escaping (Bool) -> Bool) -> KeySaveSheet {
        KeySaveSheet(title: L.replacePendingTitle, subtitle: L.replacePendingMessage, saveTitle: L.forgetSaveKeyTitle,
                     saveBody: L.replacePendingSaveBody, actionTitle: L.saveAndContinue, keys: [(pending, true)], act: add,
                     failure: L.saveFailed)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var revealed = false
    @State private var confirmed = false
    @State private var copied: String?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            VoltPage(title: title, subtitle: subtitle) {
                if !keys.isEmpty {
                    VoltCard(outlined: true) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(saveTitle)
                                .font(VoltType.body.weight(.bold).font)
                                .foregroundStyle(VoltPalette.text)
                            Text(saveBody)
                                .font(VoltType.rowValue.font)
                                .foregroundStyle(VoltPalette.muted)
                            ForEach(keys, id: \.key) { item in keyBlock(item.key, pending: item.pending) }
                            Button { revealed.toggle() } label: {
                                Label(revealed ? L.hideKey : L.showKey, systemImage: revealed ? "eye.slash" : "eye")
                            }
                            .font(VoltType.body.weight(.semibold).font)
                            .foregroundStyle(VoltPalette.accentText)
                            Toggle(isOn: $confirmed) {
                                Text(keys.count > 1 ? L.savedKeysConfirm : L.savedKeyConfirm)
                                    .font(VoltType.body.weight(.semibold).font)
                                    .foregroundStyle(VoltPalette.text)
                            }
                            .tint(VoltPalette.accent)
                        }
                    }
                }
            } bottom: {
                VStack(spacing: 10) {
                    if failed, let failure {
                        Text(failure)
                            .font(VoltType.body.weight(.semibold).font)
                            .foregroundStyle(VoltPalette.accentText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(actionTitle) {
                        if act(confirmed) { dismiss() } else { failed = confirmed || keys.isEmpty }
                    }
                        .buttonStyle(VoltPrimaryButtonStyle())
                        .disabled(!ForgetGate.mayForget(hasKey: !keys.isEmpty, ownerConfirmedSaved: confirmed))
                    Button(L.cancel) { dismiss() }
                        .font(VoltType.body.weight(.semibold).font)
                        .foregroundStyle(VoltPalette.accentText)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func keyBlock(_ key: String, pending: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(pending ? L.pendingKeyLabel : L.savedKeyLabel)
                .font(VoltType.rowValue.font)
                .foregroundStyle(VoltPalette.muted)
            Text(revealed ? KeySaveSheet.grouped(key) : "•••• •••• ••••")
                .font(VoltTypeSpec(.semibold, 26, .title2).font)
                .monospaced()
                .foregroundStyle(VoltPalette.text)
                .textSelection(.enabled)
                .accessibilityLabel(pending ? L.pendingKeyLabel : L.savedKeyLabel)
                .accessibilityValue(revealed ? KeySaveSheet.grouped(key) : L.keyBoxAccessibility(12))
            Button {
                // This device only, and gone after two minutes: the key shouldn't linger on the pasteboard or sync.
                UIPasteboard.general.setItems([[UTType.plainText.identifier: key]],
                                              options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                copied = key
            } label: {
                Label(copied == key ? L.copied : L.copyKey, systemImage: copied == key ? "checkmark" : "doc.on.doc")
            }
            .font(VoltType.body.weight(.semibold).font)
            .foregroundStyle(VoltPalette.accentText)
        }
        .padding(.vertical, 4)
    }

    /// "860012345678" → "8600 1234 5678".
    static func grouped(_ key: String) -> String {
        stride(from: 0, to: key.count, by: 4).map { i -> String in
            let start = key.index(key.startIndex, offsetBy: i)
            return String(key[start..<key.index(start, offsetBy: min(4, key.count - i))])
        }.joined(separator: " ")
    }
}

/// The scooter Find at a new address is open for.
struct FindTarget: Identifiable { let id: UUID }

/// My scooters' notice for saved scooter data Volt can't read (Android's heldNotice): the 12 sp caption, then a
/// full-width secondary button, Set it aside.
private struct HeldNotice: View {
    let setAside: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(TextCatalog.string("more_scooters_unreadable_notice"))
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
                .padding(.bottom, 8)
                .accessibilityIdentifier("scooters-held")
            Button(TextCatalog.string("more_scooters_unreadable_set_aside"), action: setAside)
                .buttonStyle(VoltSecondaryButtonStyle())
                .overlay(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                    .strokeBorder(VoltPalette.outline, lineWidth: 1))
                .accessibilityIdentifier("scooters-set-aside")
                .padding(.bottom, 18 - VoltMetrics.cardGap)
        }
    }
}
