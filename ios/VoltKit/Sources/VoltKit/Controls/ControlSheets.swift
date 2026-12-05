// The rules behind the Controls rows' sheets (MainActivity.showChoice / ChoiceSheet and editFeature's slider sheet) and
// the words a refused tap says. Pure: the screens hold one of these per open sheet and give it the row as the
// connection publishes it. Nothing here sends anything; every change still goes through ScooterConnection.change.

/// TextFit.java: whether a label is too wide for a layout's compact form. English keeps the character count these layouts
/// always used; every other language measures (more than `ems` times the text size).
public enum TextFit {
    public static func over(length: Int, chars: Int, ems: Double, width: Double, textSize: Double, legacy: Bool) -> Bool {
        legacy ? length > chars : width > ems * textSize
    }
}

public enum ChoiceSheetRule {
    /// ChoiceSheet's segmented selector: 2 to 5 choices, never Range estimate's, and no label over 18 characters (9.2 em
    /// at 15 pt outside English); otherwise a radio list. `over` answers TextFit for one label.
    public static func compact(key: String, labels: [String], over: (String) -> Bool) -> Bool {
        guard labels.count >= 2, labels.count <= 5, key != "range_algorithm" else { return false }
        return !labels.contains(where: over)
    }

    /// The English rule (TextFit with Fmt.legacy()): more than 18 characters.
    public static func compact(key: String, labels: [String]) -> Bool {
        compact(key: key, labels: labels) { TextFit.over(length: $0.count, chars: 18, ems: 9.2, width: 0, textSize: 15, legacy: true) }
    }

    /// Whether a choice can be tapped. A compact control's choices (Android's SegmentedSelector) take a tap only on a fresh
    /// readback: enabled, a current value, not a last-known one. That holds however they're drawn, the segmented
    /// control or, from the accessibility sizes on, its rows (#934 r1 F03). A radio list follows `enabled` alone.
    public static func choosable(compact: Bool, enabled: Bool, current: Int?, lastKnown: Bool) -> Bool {
        compact ? enabled && current != nil && !lastKnown : enabled
    }

    /// How a sheet greys choices that can't be taken now, once (#943 F01). A compact control fades as a whole to 0.5, its
    /// rows (the accessibility sizes' stand-in for the segmented control) drawn in their own ink inside that one fade,
    /// as the greyed segmented control is; a radio list mutes each row's words and dot instead, with no fade.
    public struct Greying: Equatable, Sendable {
        /// The whole set of choices at half strength.
        public let faded: Bool
        /// Each row's words and dot in the muted colour.
        public let mutedRows: Bool
        public init(faded: Bool, mutedRows: Bool) { self.faded = faded; self.mutedRows = mutedRows }
    }

    public static func greying(compact: Bool, choosable: Bool) -> Greying {
        Greying(faded: compact && !choosable, mutedRows: !compact && !choosable)
    }
}

extension ControlPanel {
    /// What a tap that the gate refused says (BleController.refused's notice): another change waiting says "Wait for the
    /// current change to finish."; any other refusal keeps the gate's words. nil when the change went (or was already set).
    public static func tapWords(_ request: ChangeRequest) -> String? {
        switch request {
        case .sent, .alreadySet: return nil
        case .refused(.busy, _): return ControlsText.waitCurrentChange
        case .refused(_, let words), .invalid(let words): return words
        }
    }
}

/// MainActivity.ChoiceSheet: the sheet stays open until the scooter confirms the chosen value by readback, then closes;
/// a change that doesn't hold says Rejected or Not confirmed in red; a refused one says why.
public struct ChoiceSheetState: Equatable, Sendable {
    public enum Choice: Equatable, Sendable {
        /// Already the scooter's value: the sheet closes, nothing is sent.
        case close
        /// Send it (after the official app's caution where it asks).
        case send(Int)
        /// A change is already out from this sheet.
        case ignore
    }

    public private(set) var target: Int?
    public private(set) var sent = false
    public private(set) var failure: String?
    /// The chosen value was confirmed: the sheet closes.
    public private(set) var done = false

    public init() {}

    /// A tap on a choice (ChoiceSheet.choose).
    public func choose(_ value: Int, row: ControlPanel.Row) -> Choice {
        if sent { return .ignore }
        if let current = row.current, current == value { return .close }
        return .send(value)
    }

    /// The change for `value` was tried (after any caution): sent, or refused in these words.
    public mutating func tried(_ value: Int, _ request: ChangeRequest) {
        if sent { return }
        failure = nil
        switch request {
        case .sent: target = value; sent = true
        case .alreadySet: done = true
        case .refused, .invalid: failure = ControlPanel.tapWords(request)
        }
    }

    /// ChoiceSheet.refresh: once the sent change stops waiting, the readback decides: the chosen value closes the sheet,
    /// anything else is a failure in the row's chip words (Rejected, else Not confirmed), or the gate's words for a
    /// change it cancelled before sending.
    public mutating func refresh(_ row: ControlPanel.Row) {
        if sent && !row.pending {
            sent = false
            if let target, row.current == target { done = true; return }
            // A change the gate cancelled while it waited says why (#755 review: the row's words, not a bare Not confirmed).
            failure = row.dropped ?? (row.chip == ControlsText.chipRejected ? ControlsText.chipRejected : ControlsText.chipNotConfirmed)
            target = nil
        }
    }

    /// The value the sheet marks: the chosen one while it waits, else the scooter's.
    public func shown(_ row: ControlPanel.Row) -> Int? { sent && row.pending ? target : row.current }
    /// The choices take a tap: connected, no change waiting anywhere, and none sent from here.
    public func enabled(_ row: ControlPanel.Row, live: Bool, busy: Bool) -> Bool { live && !busy && !sent }
    /// The waiting line (a spinner and "Confirming…"): this sheet's change has waited a second (PendingControl).
    public func waitLine(_ row: ControlPanel.Row) -> Bool { sent && row.pending && row.waiting }
    /// The status line under the choices: the failure (red), else "Not connected" while the link is down.
    public func status(_ row: ControlPanel.Row, live: Bool) -> (text: String, failure: Bool)? {
        if let failure { return (failure, true) }
        if !live && !(sent && row.pending) { return (ControlsText.editNotConnected, false) }
        return nil
    }
}

/// editFeature's slider sheet: the value at 28 pt, a slider over the row's offered values, the two range ends under it,
/// an error line, Cancel and Apply. Apply sends the chosen value; if the scooter's value changed underneath since the
/// sheet opened, it reloads to the readback first (a brief check) and sends nothing.
public struct SliderSheetState: Equatable, Sendable {
    /// The value the sheet opened on (and reloads to), and the one chosen.
    public private(set) var base: Int
    public var selected: Int
    public private(set) var error: String?
    /// Times the slider reloaded to a new readback (the Apply button's check follows it).
    public private(set) var reloads = 0

    public init(current: Int) { base = current; selected = current }

    public enum Apply: Equatable, Sendable { case send(Int), reloaded, notConnected }

    /// Apply: Not connected without a live value; a changed readback reloads; else the chosen value goes.
    public mutating func apply(live: Bool, latest: Int?) -> Apply {
        guard live, let latest else { error = ControlsText.editNotConnected; return .notConnected }
        if latest != base { base = latest; selected = latest; error = nil; reloads += 1; return .reloaded }
        return .send(selected)
    }

    /// The change was tried: sent closes the sheet (true); a refusal stays, in red.
    public mutating func tried(_ request: ChangeRequest) -> Bool {
        if let words = ControlPanel.tapWords(request) { error = words; return false }
        return true
    }

    /// The slider's positions: the row's offered values (exactly the gate's domain), and the chosen one's index.
    public static func index(of value: Int, in values: [Int]) -> Int {
        if let i = values.firstIndex(of: value) { return i }
        // A value between steps: the nearest offered one at or below it, else the first.
        return values.lastIndex { $0 <= value } ?? 0
    }
}
