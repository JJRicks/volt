// First-run setup, as Android's OnboardingScreen: after Welcome, "How would you like to set up?" (the iPhone's ways to
// an owner key: a QR code, Make a new owner key, or typing it), the key's own step, then Find your scooter (connect,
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
    case path, qr, identity, newKey, connect, done
    /// Use your NAVEE account number (iPhone only): the key from the rider's own account number (AccountNumberKey).
    case accountNumber
    /// Find it nearby's sheet as a page (renders only; My scooters opens it as a sheet).
    case find(UUID)

    /// The page id's last part (Route.setup).
    var id: String {
        switch self {
        case .path: return "path"
        case .qr: return "qr"
        case .identity: return "identity"
        case .newKey: return "new_key"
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

    @Published var path: SetupFlow.Path = .qr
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
    /// The saved scooter the connect step is connecting, once a scooter was picked.
    @Published var scooterID: UUID?
    /// The scooter this setup created (Android's KEY_CREATED): until an owner check accepts its key, a corrected key or
    /// another route reuses or releases it (SetupConnectView.reuseOrRelease).
    @Published var createdID: UUID?
    @Published var error: String?

    var made: Bool { madeKey != nil }
    /// The key comes from the account number route (the NAVEE app's own key: no made-key record, no popup).
    var fromAccount: Bool { madeKey == nil && accountKey != nil }

    /// The key the connect step adds the picked scooter with.
    var key: String? { madeKey ?? accountKey ?? SetupFlow.identity(identityText).key }

    func makeKey() { madeKey = NewOwnerKey.generate(); accountKey = nil; notice = nil }

    /// Make a new owner key again in the same setup: the key this setup made already (Android's generatedProfile).
    func useMade(_ key: String) { madeKey = key; accountKey = nil; notice = nil }

    /// A typed or scanned key replaces a made one that no scooter was offered yet.
    func useTyped() { madeKey = nil; accountKey = nil; notice = nil }

    /// The key from the account number replaces a made or typed one.
    func useAccount(_ key: String) { madeKey = nil; accountKey = key; notice = nil }

    func reset() {
        path = .qr; identityText = ""; name = ""; unownedTicked = false; parkedTicked = false
        madeKey = nil; accountKey = nil; notice = nil; scooterID = nil; createdID = nil; error = nil
    }

    #if DEBUG
    /// Renders only: a made key without the random source.
    func renderMade(_ key: String) { madeKey = key }
    #endif
}

struct SetupScreen: View {
    let step: SetupStep

    var body: some View {
        switch step {
        case .path: SetupPathView()
        case .qr: SetupQRView()
        case .identity: SetupIdentityView()
        case .newKey: SetupNewKeyView()
        case .connect: SetupConnectView()
        case .done: SetupDoneView()
        case .accountNumber: SetupAccountNumberView()
        case .find(let id): FindNearbySheet(scooterID: id, asPage: true)
        }
    }
}

// MARK: How would you like to set up?

struct SetupPathView: View {
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared

    var body: some View {
        VoltPage(title: SetupText.pathTitle) {
            ForEach(SetupFlow.paths(), id: \.self) { path in
                SetupChoiceCard(symbol: Self.symbol(path), title: Self.title(path), detail: Self.detail(path),
                                selected: session.path == path) { session.path = path }
            }
        } bottom: {
            Button(SetupText.continueLabel) {
                // Restore Volt backup: the backup screens' Restore over the app (Android's RESTORE opens BackupActivity).
                if session.path == .restore { AppSession.current?.askBackup(restore: true); return }
                router.path.append(.setup(Self.step(session.path)))
            }
                .buttonStyle(VoltPrimaryButtonStyle())
        }
        .navigationTitle("")
    }

    static func step(_ path: SetupFlow.Path) -> SetupStep {
        switch path {
        case .qr: return .qr
        case .newKey: return .newKey
        case .identity, .restore: return .identity
        }
    }

    static func symbol(_ path: SetupFlow.Path) -> String {
        switch path {
        case .qr: return "qrcode.viewfinder"
        case .newKey: return "plus"
        case .restore: return "square.and.arrow.down"
        case .identity: return "keyboard"
        }
    }

    static func title(_ path: SetupFlow.Path) -> String {
        switch path {
        case .qr: return SetupText.qrTitle
        case .newKey: return SetupText.newKeyTitle
        case .restore: return SetupText.restoreTitle
        case .identity: return SetupText.identityTitle
        }
    }

    static func detail(_ path: SetupFlow.Path) -> String? {
        switch path {
        case .qr: return SetupText.qrDetail
        case .newKey: return SetupText.newKeyDetail
        case .restore: return SetupText.restoreDetail
        case .identity: return nil
        }
    }
}

/// Android's choice card (OnboardingScreen.choiceCard): an icon square, the title and its detail, and a radio ring;
/// the chosen one tinted with a red outline.
struct SetupChoiceCard: View {
    let symbol: String
    let title: String
    let detail: String?
    let selected: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            Group {
                // The largest text sizes: the icon and the ring above the words, so the words get the card's width.
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack { VoltIconSquare(symbol: symbol); Spacer(minLength: 0); SetupRadio(on: selected) }
                        words
                    }
                } else {
                    HStack(spacing: VoltMetrics.rowIconGap) {
                        VoltIconSquare(symbol: symbol)
                        words
                        SetupRadio(on: selected)
                    }
                }
            }
            .padding(VoltMetrics.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous)
                .fill(selected ? VoltPalette.accent.opacity(0.12) : VoltPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous)
                .strokeBorder(selected ? VoltPalette.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(VoltType.body.weight(.bold).font)
                .foregroundStyle(VoltPalette.text)
            if let detail {
                Text(detail)
                    .font(VoltType.rowValue.font)
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SetupRadio: View {
    let on: Bool
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 24

    var body: some View {
        ZStack {
            Circle().strokeBorder(on ? VoltPalette.accent : VoltPalette.outline, lineWidth: 2)
            if on { Circle().fill(VoltPalette.accent).padding(side * 0.22) }
            if on { Circle().fill(VoltPalette.surface).padding(side * 0.36) }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

// MARK: Enter owner key

struct SetupIdentityView: View {
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared
    @FocusState private var focused: Bool

    var body: some View {
        let state = SetupFlow.identity(session.identityText)
        VoltPage(title: SetupText.enterTitle, subtitle: SetupText.notPassword) {
            ZStack {
                TextField("", text: $session.identityText, prompt: Text(SetupText.identityHint))
                    .focused($focused)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .foregroundStyle(.clear)
                    .tint(.clear)
                    .accessibilityLabel(SetupText.identityHint)
                    .accessibilityValue(state.display)
                SetupHexBoxes(text: state.display, invalid: state.invalid, active: focused)
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true }
                    .accessibilityHidden(true)
            }
            if let line = Self.status(state.status) {
                Text(line.text)
                    .font(VoltType.caption.font)
                    .foregroundStyle(line.ok ? VoltPalette.ok : VoltPalette.accentText)
                    .padding(.horizontal, 4)
            }
            SetupNameField(name: $session.name)
            // iPhone only: the key from the rider's own NAVEE account number.
            SetupTextLink(text: SetupText.accountTitle) { router.path.append(.setup(.accountNumber)) }
        } bottom: {
            Button(SetupText.saveContinue) {
                session.useTyped()
                session.scooterID = nil
                router.path.append(.setup(.connect))
            }
            .buttonStyle(VoltPrimaryButtonStyle())
            .disabled(state.key == nil)
        }
        .navigationTitle("")
        .onAppear { if RenderMode.isOff { focused = true } }
    }

    static func status(_ status: SetupFlow.Status) -> (text: String, ok: Bool)? {
        switch status {
        case .none: return nil
        case .backupOwner: return (SetupText.backupOwner, true)
        case .sharedUnsupported: return (SetupText.sharedUnsupported, false)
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
        }
        .padding(.top, 8)
    }
}

// MARK: Make a new owner key (option C)

struct SetupNewKeyView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared

    var body: some View {
        VoltPage(title: SetupText.newTitle, subtitle: SetupText.newBody) {
            // Android's two tick cards: the first gates Continue (NewKeyGate), the parked one never does.
            SetupTick(title: SetupText.newUnowned, detail: SetupText.newUnownedDetail, on: $session.unownedTicked)
            SetupTick(title: SetupText.parked, detail: SetupText.parkedDetail, on: $session.parkedTicked)
            Text(SetupText.newNaveeNote)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .padding(.horizontal, 4)
            SetupCopyInsteadLink { router.path.append(.setup(.qr)) }
            SetupNameField(name: $session.name)
            if let error = session.error {
                Text(error).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText)
            }
        } bottom: {
            Button(SetupText.continueLabel) {
                session.error = nil
                session.scooterID = nil
                if let made = SetupNewKeyView.earlierMadeKey(model: model, session: session) { session.useMade(made) } else { session.makeKey() }
                router.path.append(.setup(.connect))
            }
            .buttonStyle(VoltPrimaryButtonStyle())
            .disabled(!NewKeyGate.continueEnabled(storeReady: true, notInNaveeTicked: session.unownedTicked))
        }
        .navigationTitle("")
    }
}

extension SetupNewKeyView {
    /// The key this setup made for its scooter that no owner check accepted yet: made again, it is the same key.
    static func earlierMadeKey(model: AppModel, session: SetupSession) -> String? {
        guard let p = SetupConnectView.unaccepted(session.createdID, model: model) else { return nil }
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
        .buttonStyle(.plain)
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
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(on ? SetupText.ticked : SetupText.notTicked)
    }
}
