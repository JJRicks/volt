// Ported from Volt's src/com/jjricks/volt/QuickActionLayout.java (Clean Home's four round actions: columns, circle,
// one name per row of one size, the circles' looks) and CleanHeaderFit.java (the header's name: smaller before it
// wraps, wrapped before it is cut). Widths are measured by the caller at the full size; arithmetic is in Float as
// Java's is. Parity: ios/Parity/home-v1.json ("layout", "header").

import Foundation

public enum QuickActionLayout {
    public static let circleDp = 54, minCircleDp = 44
    public static let minColumnDp = 64
    public static let gapDp = 6, sideDp = 0, nameGapDp = 6
    public static let nameSp: Float = 13.5
    public static let minScale: Float = 0.75
    static let scaleStep: Float = 0.05

    /// The name under a circle: its text (nil: the icon alone) and its size as a share of the full size.
    public struct Name: Equatable, Sendable {
        public let text: String?
        public let scale: Float
        public init(text: String?, scale: Float) { self.text = text; self.scale = scale }
        public var iconOnly: Bool { text == nil }
        public var description: String {
            guard let text else { return "icon-only" }
            return "\"" + text + "\"" + (scale < 1 ? " at " + JavaFloat.string(scale) : "")
        }
    }

    public static func columns(_ width: Float, _ count: Int) -> Int {
        if count <= 1 { return 1 }
        var columns: Int = min(4, count)
        while columns > 1 && column(width, columns) < Float(minColumnDp) { columns = columns == 4 ? 2 : columns - 1 }
        return columns
    }

    public static func column(_ width: Float, _ columns: Int) -> Float {
        (width - Float((columns - 1) * gapDp)) / Float(max(1, columns))
    }

    public static func circle(_ column: Float) -> Int {
        let fitted: Double = Double(column - Float(2 * sideDp)).rounded(.down)
        return Int(max(Double(minCircleDp), min(Double(circleDp), fitted)))
    }

    public static func room(_ column: Float) -> Float { max(0, column - Float(2 * sideDp)) }

    /// A ladder with a one-word name first, where the first name has more than one word and a later one is one word.
    public static func oneWordFirst(_ names: [String?]) -> [String?] {
        guard let first = names.first, let head = first, !oneWord(head) else { return names }
        for i in 1..<max(1, names.count) {
            guard let name = names[i], !name.isEmpty, oneWord(name) else { continue }
            var ordered: [String?] = [name]
            for (from, other) in names.enumerated() where from != i { ordered.append(other) }
            return ordered
        }
        return names
    }

    /// The first name of each ladder, joined by the language's list separator.
    public static func firstNames(_ separator: String, _ ladders: [[String?]?]) -> String {
        var names: [String] = []
        for ladder in ladders {
            guard let ladder else { continue }
            if let name = ladder.compactMap({ $0 }).first(where: { !$0.isEmpty }) { names.append(name) }
        }
        return names.joined(separator: separator)
    }

    private static func oneWord(_ name: String) -> Bool {
        let trimmed: String = JavaText.trim(name)
        return !trimmed.unicodeScalars.contains { $0.properties.isWhitespace || $0.properties.generalCategory == .spaceSeparator }
    }

    /// The share of the full size at a step down (Math.round((1 - step * .05) * 100) / 100f).
    static func scale(_ step: Int) -> Float {
        let raw: Float = (1 - Float(step) * scaleStep) * 100
        return Float(javaRound(raw)) / 100
    }

    /// Java's Math.round(float): floor(x + 0.5) as an int.
    static func javaRound(_ x: Float) -> Int { Int((x + 0.5).rounded(.down)) }

    /// The name on one line, never cut: the first whole at full size, else the largest size down to minScale at which
    /// one of them is whole, else the icon alone. width(text, scale) measures a text drawn at that share of its size.
    public static func name(_ room: Float, _ width: (String, Float) -> Float, _ names: [String?]) -> Name {
        var ladder: [String] = []
        var tried: Float = .greatestFiniteMagnitude
        for case let name? in names where !name.isEmpty {
            let wide: Float = width(name, 1)
            if wide >= tried { continue }
            tried = wide
            if wide <= room { return Name(text: name, scale: 1) }
            ladder.append(name)
        }
        var step = 1
        while 1 - Float(step) * scaleStep >= minScale - 1e-4 {
            let s: Float = scale(step)
            for name in ladder where width(name, s) <= room { return Name(text: name, scale: s) }
            step += 1
        }
        return Name(text: nil, scale: 1)
    }

    /// The four names as one row: each fitted alone, then all at the smallest size any shown name needs.
    public static func names(_ room: Float, _ width: (String, Float) -> Float, _ ladders: [[String?]?]) -> [Name] {
        var alone: [Name] = []
        var shared: Float = 1
        for ladder in ladders {
            let n: Name = name(room, width, ladder ?? [])
            alone.append(n)
            if !n.iconOnly { shared = min(shared, n.scale) }
        }
        return alone.map { own in
            guard let text = own.text, own.scale != shared, width(text, shared) <= room else { return own }
            return Name(text: text, scale: shared)
        }
    }

    public enum Look: String, Sendable { case on = "ON", off = "OFF", unknown = "UNKNOWN" }

    public struct State: Equatable, Sendable {
        public let look: Look
        public let dimmed: Bool
        public let open: Bool
        public init(look: Look, dimmed: Bool, open: Bool) { self.look = look; self.dimmed = dimmed; self.open = open }
    }

    public static func lock(_ value: Int?, live: Bool) -> State {
        guard let value, value == 0 || value == 1 else { return State(look: .unknown, dimmed: false, open: false) }
        return State(look: value == 1 ? .on : .off, dimmed: !live, open: value == 0)
    }

    public static func alerts(level: Int?, low: Int?) -> State {
        guard let level else { return State(look: .off, dimmed: true, open: false) }
        return State(look: level > 0 || low != nil ? .on : .off, dimmed: false, open: false)
    }

    public static func setting(_ value: Int?, off: Int?, live: Bool) -> State {
        guard let value else { return State(look: .off, dimmed: true, open: false) }
        let on: Bool = off.map { value != $0 } ?? true
        return State(look: on ? .on : .off, dimmed: !live, open: false)
    }

    public static func schedule(armed: Bool, live: Bool) -> State { State(look: armed ? .on : .off, dimmed: !live, open: false) }
}

public enum CleanHeaderFit {
    public static let targetDp = 48, discDp = 40
    public static let buttons = 2, buttonGapDp = 4
    public static let topDp = 8, bottomDp = 4
    public static let nameSp: Float = 23, minNameSp: Float = 16
    static let scaleStep: Float = 0.05

    public struct Name: Equatable, Sendable {
        public let lines: Int
        public let scale: Float
        public let clipped: Bool
    }

    public static func minScale() -> Float { minNameSp / nameSp }
    public static func nameRoomDp(_ row: Float, buttons: Int = CleanHeaderFit.buttons) -> Float { max(0, row - Float(buttonsDp(buttons))) }
    public static func buttonsDp(_ buttons: Int) -> Int { max(0, buttons) * targetDp + buttonGapDp }

    /// The name in room: smaller before it wraps, and wrapped before it is cut.
    public static func name(_ text: String?, _ room: Float, _ width: (String) -> Float) -> Name {
        guard let text, !JavaText.trim(text).isEmpty else { return Name(lines: 1, scale: 1, clipped: false) }
        for lines in 1...2 {
            if fits(text, room, lines, width) { return Name(lines: lines, scale: 1, clipped: false) }
            var step = 1
            while 1 - Float(step) * scaleStep >= minScale() - 1e-4 {
                let s: Float = QuickActionLayout.scale(step)
                if fits(text, room / s, lines, width) { return Name(lines: lines, scale: s, clipped: false) }
                step += 1
            }
        }
        return Name(lines: 2, scale: Float(QuickActionLayout.javaRound(minScale() * 100)) / 100, clipped: true)
    }

    public static func statusTargetDp(_ statusLineDp: Float) -> Float { Float(topDp) + max(0, statusLineDp) }
    public static func nameRowDp(_ nameDp: Float) -> Float { max(Float(targetDp), nameDp) }
    public static func heightDp(_ statusLineDp: Float, _ nameDp: Float) -> Float {
        statusTargetDp(statusLineDp) + nameRowDp(nameDp) + Float(bottomDp)
    }

    /// Whether text breaks into at most lines lines of whole words (split at runs of spaces), each within room.
    public static func fits(_ text: String, _ room: Float, _ lines: Int, _ width: (String) -> Float) -> Bool {
        let words: [String] = JavaText.trim(text).split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var used = 1
        var line = ""
        for word in words {
            if width(word) > room { return false }
            let joined: String = line.isEmpty ? word : line + " " + word
            if width(joined) <= room { line = joined; continue }
            used += 1
            if used > lines { return false }
            line = word
        }
        return true
    }
}

/// Java's Float.toString for the few values the layouts print (0.75 to 1 in 0.05 steps, and the like).
enum JavaFloat {
    static func string(_ f: Float) -> String { ChargeJava.double(Double(String(f))!) }
}
