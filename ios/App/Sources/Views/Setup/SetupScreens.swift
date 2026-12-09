// First-run setup, as Android's OnboardingScreen: after Welcome, setup's questions one page at a time (2.0.8, #994:
// SetupQuestions.swift) and "Best ways for you", the key's own step, then Find your scooter (connect,
// with Android's four-row checklist) and You're connected. The decisions are VoltKit's SetupFlow, NewOwnerKey and
// NewKeyGate; the made-key popup is MadeKeyPopup.swift. Android's Home style step belongs to the Widgets Home lane:
// its slot stays empty here, as Android's does when that step isn't offered.
//
// Android's step order differs from the iPhone's Add a scooter (scan first): setup keeps Android's (key first, then
// the scan), holding the key in memory until a scooter is picked.

import SwiftUI
import VoltKit

/// A setup page (Route.setup).
enum SetupStep: Hashable {
    /// The first question, "Already have a key or a backup?" (Android's PATH step keeps its place: Get started and Run
    /// setup again open it), then "Keep using the NAVEE app with this scooter?" and "Best ways for you" (#994).
    case path, keep, ways
    case qr, identity, newKey, ownerFile, connect, done
    /// Use your NAVEE account number (iPhone only): the key from the rider's own account number (AccountNumberKey).
    case accountNumber
    /// Find it nearby's sheet as a page (renders only; My scooters opens it as a sheet).
    case find(UUID)

    /// Every page SetupArea registers by its step: all but Find it nearby's, which carries its scooter's id.
    static let pages: [SetupStep] = [.path, .keep, .ways, .qr, .identity, .newKey, .ownerFile, .connect, .done, .accountNumber]

    /// The page id's last part (Route.setup).
    var id: String {
        switch self {
        case .path: return "path"
        case .keep: return "keep"
        case .ways: return "ways"
        case .qr: return "qr"
        case .identity: return "identity"
        case .newKey: return "new_key"
        case .ownerFile: return "owner_file"
        case .connect: return "connect"
        case .done: return "done"
        case .accountNumber: return "account_number"
        case .find: return "find"
        }
    }
}

/// What setup has gathered so far, kept across its pages (and a rebuilt page stack). One setup runs at a time.
final class SetupSession: ObservableObject {
    static let shared = SetupSession()

    /// The way chosen on "Best ways for you" (Android's KEY_PATH): the ranking's first when the page opens, then the tap.
    /// Until something sets it (`pathSet`), the report says way "unknown", as Android's unset KEY_PATH does.
    @Published var path: SetupFlow.Path = .account { didSet { pathSet = true } }
    /// A way was set this setup (the ways page, a way's own link, Welcome's owner-file link); false after reset, and for
    /// Add a scooter's QR card, which skips the questions (review F04).
    private(set) var pathSet = false
    /// The connection report's setup section for the setup SetupBack last ended (Cancel, Skip, Go to Home), for each
    /// scooter it was for: the Couldn't-connect offer comes only once setup's pages are gone (CompatRootSheet), after
    /// the session's reset (review F01). Kept in memory until another setup opens. A scooter let go of on the way keeps
    /// the section it had then (keepReport, #1037 r1 F02).
    var endedReport: [UUID: DiagnosticsMap]?
    /// The answers (Android keeps them as tick flags in setup's progress; the iPhone's setup progress is this session):
    /// "Already have a key or a backup?" (SetupWays.HAVE_YES / HAVE_NO) and "Keep using the NAVEE app with this
    /// scooter?" (NAVEE_KEEP, NAVEE_VOLT_ONLY, NAVEE_NOT_SURE); nil before an answer. An answer changes only the
    /// questions and which way starts chosen: never a key, a profile or a record.
    @Published var have: String?
    @Published var navee: String?
    /// A scooter refused a key this setup made (it has an owner): kept until setup ends, so the ways stop recommending a
    /// new key (SetupWays.rank, review F06).
    @Published var newKeyRefused = false
    /// The refusal line Connect last showed (SetupWays.SHOWN_*), for the connection report; nil before any.
    var refusalShown: String?
    /// The identity step's text: typed, pasted, or a QR code's text.
    @Published var identityText = ""
    @Published var name = ""
    /// Make a new owner key: its two ticks, and the key once Continue made it (never logged, never shown before the
    /// scooter accepted it).
    @Published var unownedTicked = false
    @Published var parkedTicked = false
    @Published private(set) var madeKey: String?
    /// The key made from the rider's account number (Use your NAVEE account number). The number itself is never kept:
    /// only this key, in memory until the connect step saves it (as a typed key is).
    @Published private(set) var accountKey: String?
    /// The connect step's note once a scooter was picked ("Volt already has this key for …").
    @Published var notice: String?
    /// The saved scooter the connect step is connecting, once a scooter was picked. A let-go scooter picked again is
    /// tried on the way chosen now: its kept report goes (letGo).
    @Published var scooterID: UUID? { didSet { if let id = scooterID { letGo[id] = nil } } }
    /// The scooter this setup created (Android's KEY_CREATED): until an owner check accepts its key, a corrected key or
    /// another route reuses or releases it (SetupConnectView.reuseOrRelease).
    @Published var createdID: UUID?
    /// The scooters "Set up another way" let go of (keepReport), each with setup's report as it was then: the setup that
    /// ends still reports its attempts on them (endWithReport), so a later Couldn't connect report doesn't say they
    /// weren't made during setup (#1016 r2), and names the way they were tried with, not the one chosen after (#1037 r1
    /// F02). Until a later pick tries one again (scooterID).
    private(set) var letGo: [UUID: DiagnosticsMap] = [:]
    @Published var error: String?
    /// Setup run again from My scooters' Add a scooter or Settings' checklist (Android's restart: KEY_RERUN): the path
    /// page says Cancel instead of Skip, and Cancel returns to `returnPath`.
    @Published var rerun = false
    /// The Home style picked on the last step (Android's KEY_HOME_STYLE in setup's own preferences): held until setup
    /// ends, forgotten when a run starts (reset), kept across the page being rebuilt.
    @Published var homeStylePick: String?
    var returnPath: [Route] = []
    /// Import an owner setup file: the picked file once it holds a key (its text in memory only), and whether the last
    /// pick wasn't an owner file (onboarding_import_not_owner_file).
    @Published var ownerFile: SetupOwnerFile?
    /// The last picked file's refusal (SetupOwnerFile.Refusal), shown in red until a file is taken.
    @Published var ownerFileRefusal: SetupOwnerFile.Refusal?
    var ownerFileFailed: Bool { ownerFileRefusal != nil }
    /// A saved scooter picked for a key update (SetupConnectView.keyUpdate): Try again offers the new key again.
    var keyUpdatePick: ScanSighting?
    /// The restored scooter (no key) this setup's made key went to (SetupConnectView.madeForKeyless): Back then Continue
    /// gives the same key (earlierMadeKey), and picking it again connects it again.
    var madeKeylessID: UUID?
    /// That profile's role before the made key (its own, kept from the restore): back when the made key goes back.
    var madeKeylessPriorRole = 0
    /// The role a key update's attempt went with: Try again repeats it.
    var keyUpdateRole: Int?

    var made: Bool { madeKey != nil }
    /// The key comes from the account number route (the NAVEE app's own key: no made-key record, no popup).
    var fromAccount: Bool { madeKey == nil && accountKey != nil }

    /// The key the connect step adds the picked scooter with.
    var key: String? { madeKey ?? accountKey ?? SetupFlow.identity(identityText).key }

    /// The key's role: a made key is the owner's; typed or pasted text says (a shared rider's backup is role 1).
    /// The account number's key is the account's own: the owner's (#773).
    var role: Int { madeKey != nil || accountKey != nil ? 0 : SetupFlow.identity(identityText).role }
    /// The role the rider gave with the key: a backup line's (owner or shared rider), else none (a bare key is the
    /// owner's, and the saved key typed again keeps its role: AppModel.add).
    var givenRole: Int? {
        guard madeKey == nil else { return nil }
        if accountKey != nil { return 0 }
        let identity = SetupFlow.identity(identityText)
        return identity.status == .backupOwner || identity.status == .backupShared ? identity.role : nil
    }

    func makeKey() { madeKey = NewOwnerKey.generate(); accountKey = nil; notice = nil }

    /// Make a new owner key again in the same setup: the key this setup made already (Android's generatedProfile).
    func useMade(_ key: String) { madeKey = key; accountKey = nil; notice = nil }

    /// A typed or scanned key replaces a made one that no scooter was offered yet.
    func useTyped() { madeKey = nil; accountKey = nil; notice = nil }

    /// The key from the account number replaces a made or typed one.
    func useAccount(_ key: String) { madeKey = nil; accountKey = key; notice = nil }

    func reset() {
        path = .account; have = nil; navee = nil; newKeyRefused = false; refusalShown = nil; identityText = ""; name = ""; unownedTicked = false; parkedTicked = false
        madeKey = nil; accountKey = nil; notice = nil; scooterID = nil; createdID = nil; error = nil; rerun = false; returnPath = []
        ownerFile = nil; ownerFileRefusal = nil; keyUpdatePick = nil; madeKeylessID = nil; madeKeylessPriorRole = 0; keyUpdateRole = nil
        homeStylePick = nil
        pathSet = false; endedReport = nil; letGo = [:]
    }

    /// Before setup lets go of its scooters ("Set up another way"): they stay this setup's for the report it ends with,
    /// as it reads now (the way they were tried with, the refusal they gave), not as the next way will make it.
    func keepReport() {
        let now = setupReport()
        for id in [scooterID, createdID].compactMap({ $0 }) { letGo[id] = now }
    }

    /// The report section of the setup about to end, kept over the reset (SetupBack.leave, finish): for its scooters now,
    /// and for the ones it let go of on the way as kept then (keepReport), unless a later pick tried them again.
    func endWithReport() {
        var ended = letGo
        let now = setupReport()
        for id in [scooterID, createdID].compactMap({ $0 }) where ended[id] == nil { ended[id] = now }
        reset()
        endedReport = ended.isEmpty ? nil : ended
    }

    /// Opens the guide on its first question: from Welcome (first run, its stack replaced), or again over the page it was
    /// opened from (OnboardingScreen.restart), `then` a step after it (Welcome's owner-file link: Android's import sits
    /// behind the ways page, whose Back with no answer goes to the first question).
    static func open(router: Router, rerun: Bool, then next: SetupStep? = nil, path: SetupFlow.Path? = nil) {
        let session = SetupSession.shared
        let from = rerun ? router.path : []
        session.reset()
        session.rerun = rerun
        session.returnPath = from
        if let path { session.path = path }
        var stack = from + [Route.setup(.path)]
        if let next { stack += [.setup(.ways), .setup(next)] }
        router.path = stack
    }

    #if DEBUG
    /// Renders only: a made key without the random source.
    func renderMade(_ key: String) { madeKey = key }
    #endif
}

struct SetupScreen: View {
    let step: SetupStep

    #if DEBUG
    /// Tests only: each setup page's id as it appears (SetupPagesReachTests: a page reached through the app's navigation
    /// is drawn, not the registry's empty view).
    nonisolated(unsafe) static var appeared: [String] = []
    #endif

    var body: some View {
        page
        #if DEBUG
            .onAppear { SetupScreen.appeared.append(step.id) }
        #endif
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .path: SetupHaveView()
        case .keep: SetupKeepView()
        case .ways: SetupWaysView()
        case .qr: SetupQRView()
        case .identity: SetupIdentityView()
        case .newKey: SetupNewKeyView()
        case .ownerFile: SetupOwnerFileView()
        case .connect: SetupConnectView()
        case .done: SetupDoneView()
        case .accountNumber: SetupAccountNumberView()
        case .find(let id): FindNearbySheet(scooterID: id, asPage: true)
        }
    }
}

/// A path card's icon: Android's line icon, or an SF Symbol for the iPhone's own route.
enum SetupCardIcon {
    case line(String), symbol(String)
}

/// Android's path card (OnboardingScreen.option): the 46 dp icon square, the chip (Recommended) over the 16 sp title and
/// its 12.5 sp detail, and the radio ring; chosen, a fill blended toward the accent and a 1.5 dp accent outline.
struct SetupChoiceCard: View {
    let icon: SetupCardIcon
    let title: String
    let detail: String?
    var chip: String? = nil
    let selected: Bool
    /// An answer card (setup's questions, #994): a chevron instead of the radio ring, one tap answers and moves on;
    /// `selected` is the answer given before, outlined as a chosen way is.
    var chevron = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            Group {
                // The largest text sizes: the square and the ring above the words, so the words get the card's width.
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack { square; Spacer(minLength: 0); end }
                        words
                    }
                } else {
                    HStack(spacing: 0) {
                        square
                        words
                            .padding(.leading, SetupLayout.optionWordsLead)
                            .padding(.trailing, SetupLayout.optionWordsTrail)
                        end
                    }
                }
            }
            .padding(SetupLayout.optionPadding)
            .frame(maxWidth: .infinity, minHeight: SetupLayout.optionMinHeight, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: SetupLayout.optionRadius, style: .continuous)
                .fill(selected ? SetupColors.chosen : VoltPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: SetupLayout.optionRadius, style: .continuous)
                .strokeBorder(selected ? VoltPalette.accent : VoltPalette.surface, lineWidth: SetupLayout.optionStroke))
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow(radius: SetupLayout.optionRadius))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var end: some View {
        if chevron {
            VoltLineIcon(key: "chevron", size: SetupLayout.answerChevron)
                .foregroundStyle(SetupColors.dim)
                .frame(width: SetupLayout.answerChevron, height: SetupLayout.answerChevron)
                .accessibilityHidden(true)
        } else {
            SetupRadio(on: selected)
        }
    }

    private var square: some View {
        SetupIconSquare(icon: icon, side: SetupLayout.optionSquare, glyph: SetupLayout.optionIcon, radius: SetupLayout.optionSquareRadius)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let chip {
                Text(chip)
                    .font(VoltTypeSpec(.semibold, CGFloat(SetupLayout.chipText), .caption).font)
                    // One word: never broken mid-word at the largest sizes on a 320 pt phone; a little smaller instead.
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(VoltPalette.accentText)
                    .padding(.horizontal, SetupLayout.chipPaddingH).padding(.vertical, SetupLayout.chipPaddingV)
                    .background(Capsule().fill(SetupColors.chip))
                    .padding(.bottom, SetupLayout.chipBelow)
            }
            Text(title)
                .font(VoltTypeSpec(.bold, CGFloat(SetupLayout.optionTitle), .body).font)
                .foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail)
                    .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.optionDetail), .subheadline).font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, SetupLayout.optionDetailTop)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An icon on a rounded square: the page colour in dark mode, the raised one in light (option's square, MoreScreen's
/// RowIcon), the glyph in the accent.
struct SetupIconSquare: View {
    let icon: SetupCardIcon
    let side: CGFloat
    let glyph: CGFloat
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            switch icon {
            case .line(let key): VoltLineIcon(key: key, size: glyph)
            case .symbol(let name): Image(systemName: name).font(.system(size: glyph * 0.8))
            }
        }
        .foregroundStyle(VoltPalette.accent)
        .frame(width: side, height: side)
        .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised))
        .accessibilityHidden(true)
    }
}

/// Android's Radio: a ring 2 dp wide in the outline colour, 6 dp wide in the accent when chosen.
struct SetupRadio: View {
    let on: Bool

    var body: some View {
        Circle()
            .strokeBorder(on ? VoltPalette.accent : VoltPalette.outline, lineWidth: on ? 6 : 2)
            .frame(width: SetupLayout.optionRadio, height: SetupLayout.optionRadio)
            .accessibilityHidden(true)
    }
}

/// The setup guide's own colours from Ui's: the chosen card's blend, the chip's tint (the accent at 40 of 255 dark,
/// 30 light).
enum SetupColors {
    static let chosen = Color(UIColor { trait in
        let dark = trait.userInterfaceStyle == .dark
        let surface = dark ? VoltPalette.surfaceHex.dark : VoltPalette.surfaceHex.light
        return UIColor(hex: SetupLayout.blend(surface, dark ? accentDark : accentLight, SetupLayout.optionBlend(dark: dark)))
    })
    /// importFile's success card: the surface blended toward Ui's ok (10% dark, 8% light).
    static let found = Color(UIColor { trait in
        let dark = trait.userInterfaceStyle == .dark
        let surface = dark ? VoltPalette.surfaceHex.dark : VoltPalette.surfaceHex.light
        return UIColor(hex: SetupLayout.blend(surface, dark ? 0x5FCB7E : 0x1E8A47, dark ? 0.10 : 0.08))
    })
    static let chip = Color(UIColor { trait in
        let dark = trait.userInterfaceStyle == .dark
        return UIColor(hex: dark ? accentDark : accentLight).withAlphaComponent((dark ? 40 : 30) / 255)
    })
    /// Ui.dim (the answer card's chevron) and Ui.orange; the ways page's warning card: the orange at 31 of 255 dark and
    /// 26 light, its ink the orange dark and #8A5000 light (OnboardingScreen.warning).
    static let dim = Color(UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? 0x878982 : 0x7A7C76) })
    static let warnInk = Color(UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? 0xE8A23A : 0x8A5000) })
    static let warnFill = Color(UIColor { trait in
        let dark = trait.userInterfaceStyle == .dark
        return UIColor(hex: dark ? 0xE8A23A : 0xA8650F).withAlphaComponent(SetupLayout.warningFillAlpha(dark: dark))
    })
    /// Ui's accent (VoltPalette.accent's two values).
    static let accentLight: UInt32 = 0xD3252A, accentDark: UInt32 = 0xE32B2F
}

// MARK: Enter owner key

struct SetupIdentityView: View {
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared
    @State private var focused = false
    /// The last keystroke was a refused character that isn't hex (SetupKeyField): the boxes keep what was typed.
    @State private var hexRefused = false

    var body: some View {
        let state = SetupFlow.identity(session.identityText)
        SetupPage(page: .identity, title: SetupText.enterTitle, subtitle: SetupText.notPassword) {
            ZStack {
                SetupKeyField(text: $session.identityText, focused: $focused, hexRefused: $hexRefused,
                              label: SetupText.identityHint, value: state.display)
                SetupHexBoxes(text: state.display, invalid: state.invalid || hexRefused, active: focused)
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true }
                    .accessibilityHidden(true)
            }
            .padding(.top, 18)
            if let line = Self.status(hexRefused ? .hexOnly : state.status) {
                Text(line.text)
                    .font(VoltType.caption.font)
                    .foregroundStyle(line.ok ? VoltPalette.ok : VoltPalette.accentText)
                    .padding(.top, 8)
            }
            SetupNameField(name: $session.name)
        } bottom: {
            Button(SetupText.saveContinue) {
                session.useTyped()
                session.scooterID = nil
                router.path.append(.setup(.connect))
            }
            .buttonStyle(SetupPrimaryButtonStyle())
            .disabled(state.key == nil)
        }
        .onAppear {
            #if DEBUG
            if SetupRenders.keyRefused { hexRefused = true }
            #endif
            if RenderMode.isOff { focused = true }
        }
    }

    static func status(_ status: SetupFlow.Status) -> (text: String, ok: Bool)? {
        switch status {
        case .none: return nil
        case .backupOwner: return (SetupText.backupOwner, true)
        case .backupShared: return (SetupText.backupShared, true)
        case .hexOnly: return (SetupText.hexOnly, false)
        }
    }
}

/// Android's HexBoxes: six boxes of two characters (three and three at the largest text sizes).
struct SetupHexBoxes: View {
    let text: String
    let invalid: Bool
    let active: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let digits = Array(text.prefix(12))
        let rows = typeSize.isAccessibilitySize ? [0..<3, 3..<6] : [0..<6]
        VStack(spacing: 10) {
            ForEach(rows, id: \.lowerBound) { range in
                HStack(spacing: 8) {
                    ForEach(range, id: \.self) { i in box(i, digits) }
                }
            }
        }
    }

    private func box(_ i: Int, _ digits: [Character]) -> some View {
        let pair = String(digits.dropFirst(i * 2).prefix(2))
        let current = active && digits.count / 2 == i && digits.count < 12
        let edge: Color = invalid ? VoltPalette.accent : current ? VoltPalette.accent : VoltPalette.outline
        return Text(pair.isEmpty ? " " : pair)
            .font(VoltTypeSpec(.semibold, 24, .title2).font)
            .monospaced()
            .foregroundStyle(VoltPalette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(edge, lineWidth: current || invalid ? 2 : 1))
    }
}

/// "Name your scooter" (nameInput): optional; empty keeps the model's name.
struct SetupNameField: View {
    /// nameInput's LengthFilter(60), as Android's setup and Edit scooter (a rename from Home allows 48).
    static let limit = 60
    @Binding var name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(SetupText.nameLabel)
                .font(VoltType.rowValue.font)
                .foregroundStyle(VoltPalette.muted)
            TextField(SetupText.nameHint, text: $name, prompt: Text(SetupText.nameHint).foregroundStyle(VoltPalette.muted))
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.text)
                .textInputAutocapitalization(.words)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(minHeight: 52)
                .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                    .strokeBorder(VoltPalette.outline, lineWidth: 1.5))
                .onChange(of: name) { old, new in
                    let kept = WidgetOptions.lengthFiltered(old: old, new: new, limit: SetupNameField.limit)
                    if kept != new { name = kept }
                }
        }
        // nameInput: the label 20 dp under what's above.
        .padding(.top, 20)
    }
}

// MARK: Make a new owner key (option C)

struct SetupNewKeyView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared

    var body: some View {
        SetupPage(page: .newKey, title: SetupText.newTitle, subtitle: SetupText.newBody) {
            // Android's two tick cards: the first gates Continue (NewKeyGate), the parked one never does.
            VStack(spacing: 10) {
                SetupTick(title: SetupText.newUnowned, detail: SetupText.newUnownedDetail, on: $session.unownedTicked)
                SetupTick(title: SetupText.parked, detail: SetupText.parkedDetail, on: $session.parkedTicked)
            }
            .padding(.top, 16)
            SetupFine(text: SetupText.newNaveeNote).padding(.top, 6 - SetupLayout.fineTop + 10)
            SetupCopyInsteadLink { SetupNewKeyView.copyInstead(router: router, session: session) }.padding(.top, 6)
            SetupNameField(name: $session.name)
            if let error = session.error {
                Text(error).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText).padding(.top, 10)
            }
        } bottom: {
            Button(SetupText.continueLabel) {
                session.error = nil
                session.scooterID = nil
                if let made = SetupNewKeyView.earlierMadeKey(model: model, session: session) { session.useMade(made) } else { session.makeKey() }
                router.path.append(.setup(.connect))
            }
            .buttonStyle(SetupPrimaryButtonStyle())
            .disabled(!NewKeyGate.continueEnabled(storeReady: true, notInNaveeTicked: session.unownedTicked))
        }
    }
}

extension SetupNewKeyView {
    /// copyKeyInstead(): the iPhone's way to copy the NAVEE app's key (the account number, Android's WEBADB slot),
    /// chosen, with the ways behind it, so its Back returns to the ways with that route selected.
    static func copyInstead(router: Router, session: SetupSession) {
        session.path = .account
        router.path = session.returnPath + session.questionStack + [.setup(.accountNumber)]
    }

    /// The key this setup made for its scooter that no owner check accepted yet: made again, it is the same key.
    static func earlierMadeKey(model: AppModel, session: SetupSession) -> String? {
        guard let p = SetupConnectView.unaccepted(session.createdID, model: model)
                ?? session.madeKeylessID.flatMap({ model.store.scooter($0) }) else { return nil }
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(model.settings)))
        guard records.get(NewOwnerKey.key(p.id.uuidString)) != nil else { return nil }
        return model.keys.keyText(for: p.id)
    }
}

/// "Already in the NAVEE app? Copy its key instead" (the short form where the long one wraps): the copy-its-key route,
/// on the iPhone the QR code.
struct SetupCopyInsteadLink: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                Text(SetupText.copyInstead).lineLimit(1)
                Text(SetupText.copyInsteadShort).lineLimit(1)
                Text(SetupText.copyInsteadShort)
            }
            .font(VoltType.body.font)
            .foregroundStyle(VoltPalette.accentText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(SetupText.copyInstead)
    }
}

/// Android's tick row: a check box, the title and its detail.
struct SetupTick: View {
    let title: String
    let detail: String
    @Binding var on: Bool

    var body: some View {
        Button { on.toggle() } label: {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .voltSymbol(24)
                    .foregroundStyle(on ? VoltPalette.accent : VoltPalette.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                    Text(detail).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(VoltMetrics.cardPadding)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow(radius: VoltMetrics.cardRadius))
        .accessibilityElement(children: .combine)
        .accessibilityValue(on ? SetupText.ticked : SetupText.notTicked)
    }
}
