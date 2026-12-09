// Words that never break mid-word (the owner's narrow-label rule, Android's FitLadder and TextFit): they wrap only
// between words; where even one word is wider than the room, as a long name can be at the largest accessibility sizes
// on a narrow phone, the text steps down through Dynamic Type's accessibility sizes until its widest word fits, rather
// than splitting it. VoiceOver reads the same words either way.
//
// Its ideal width is its widest word's, so it wraps only inside a container that proposes a width (a row's VStack);
// under fixedSize or an HStack's ideal measure it would draw one word per line. A side-by-side layout that must stay
// on one line uses a one-line Text instead (see DataStorageView.tier).

import SwiftUI

struct WholeWordText: View {
    let text: String
    var alignment: TextAlignment = .leading
    /// The one part of text the one-line cut may shorten (My scooters' line: the scooter's name, never its
    /// "· connected"); nil or not found: the cut falls at the text's end.
    var cuts: String? = nil
    /// A heading that must show every letter (a sheet's title: Forget's and Release's carry the scooter's name): where one
    /// word is wider than the row even at the smallest step, the text wraps inside that word, as a plain Text does,
    /// rather than being cut to one line.
    var breaksLongWords = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ViewThatFits(in: .horizontal) {
            WholeWordWrap(text: text, alignment: alignment)
            ForEach(WholeWordText.smaller(than: size), id: \.self) { step in
                WholeWordWrap(text: text, alignment: alignment).dynamicTypeSize(step)
            }
            // A single word wider than the row even so (a 48-letter scooter name): one line, cut rather than drawn past
            // the row's edge; only in `cuts` where it's given, so the words around it stay whole. A heading that
            // breaks long words wraps inside the word instead, every letter shown.
            lastResort.dynamicTypeSize(WholeWordText.smaller(than: size).last ?? size)
        }
    }

    @ViewBuilder private var lastResort: some View {
        if breaksLongWords {
            Text(text).multilineTextAlignment(alignment).fixedSize(horizontal: false, vertical: true)
        } else {
            oneLine
        }
    }

    @ViewBuilder private var oneLine: some View {
        if let parts = WholeWordText.split(text, around: cuts) {
            HStack(spacing: 0) {
                if !parts.before.isEmpty { Text(parts.before).lineLimit(1).fixedSize() }
                Text(parts.cut).lineLimit(1).truncationMode(.tail)
                if !parts.after.isEmpty { Text(parts.after).lineLimit(1).fixedSize() }
            }
            // Read as the one line it is.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
        } else {
            Text(text).lineLimit(1)
        }
    }

    /// text around the first occurrence of cut; nil when cut is nil, empty or not in text.
    static func split(_ text: String, around cut: String?) -> (before: String, cut: String, after: String)? {
        guard let cut, !cut.isEmpty, let range = text.range(of: cut) else { return nil }
        return (String(text[..<range.lowerBound]), cut, String(text[range.upperBound...]))
    }

    /// The accessibility sizes under this one, largest first, ending at the largest standard size.
    static func smaller(than size: DynamicTypeSize) -> [DynamicTypeSize] {
        guard size.isAccessibilitySize else { return [] }
        let steps: [DynamicTypeSize] = [.accessibility4, .accessibility3, .accessibility2, .accessibility1, .xxxLarge]
        return steps.filter { $0 < size }
    }

    /// The parts a line may break between: ordinary spaces (a no-break space joins, as RideRecordTile.words), and a
    /// zero-width space, a file name's own break point (Export ride data: RideExportFiles.shownName).
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == " " || $0 == "\u{200B}" }).map(String.init)
    }
}

/// WordWrapText with its widest word measured in the font, not counted in letters: Saira's "samples" is wider than
/// "Detailed", so the letter count let "sample" / "s" split. Wraps only between words; its ideal width is that word's.
struct WholeWordWrap: View {
    let text: String
    var alignment: TextAlignment = .leading

    var body: some View {
        WordWrapLayout {
            WidestWord(text: text)
            Text(text).multilineTextAlignment(alignment).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Every word of `text` laid over one another, unseen: exactly as wide as its widest word in the font it's drawn in
/// (WholeWordWrap's measure, which WordWrapText and the widgets' values share; a letter count misjudges it).
struct WidestWord: View {
    let text: String

    var body: some View {
        ZStack {
            ForEach(Array(WholeWordText.words(text).enumerated()), id: \.offset) { _, word in
                Text(word).lineLimit(1).fixedSize()
            }
        }
        .hidden()
    }
}
