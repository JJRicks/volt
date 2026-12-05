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
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ViewThatFits(in: .horizontal) {
            WholeWordWrap(text: text, alignment: alignment)
            ForEach(WholeWordText.smaller(than: size), id: \.self) { step in
                WholeWordWrap(text: text, alignment: alignment).dynamicTypeSize(step)
            }
            // A single word wider than the row even so (a 48-letter scooter name): one line, cut at its end, rather
            // than drawn past the row's edge.
            Text(text).lineLimit(1).dynamicTypeSize(WholeWordText.smaller(than: size).last ?? size)
        }
    }

    /// The accessibility sizes under this one, largest first, ending at the largest standard size.
    static func smaller(than size: DynamicTypeSize) -> [DynamicTypeSize] {
        guard size.isAccessibilitySize else { return [] }
        let steps: [DynamicTypeSize] = [.accessibility4, .accessibility3, .accessibility2, .accessibility1, .xxxLarge]
        return steps.filter { $0 < size }
    }

    /// The parts a line may break between: ordinary spaces only (a no-break space joins, as RideRecordTile.words).
    static func words(_ text: String) -> [String] {
        text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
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
