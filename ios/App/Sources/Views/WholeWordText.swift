// Words that never break mid-word (the owner's narrow-label rule, Android's FitLadder and TextFit): they wrap only
// between words (WordWrapText); where even one word is wider than the room, as a long name can be at the largest
// accessibility sizes on a narrow phone, the text steps down through Dynamic Type's accessibility sizes until its
// longest word fits, rather than splitting it. VoiceOver reads the same words either way.

import SwiftUI

struct WholeWordText: View {
    let text: String
    var alignment: TextAlignment = .leading
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ViewThatFits(in: .horizontal) {
            WordWrapText(text: text, alignment: alignment)
            ForEach(WholeWordText.smaller(than: size), id: \.self) { step in
                WordWrapText(text: text, alignment: alignment).dynamicTypeSize(step)
            }
        }
    }

    /// The accessibility sizes under this one, largest first, ending at the largest standard size (the last is used
    /// whatever its fit, as ViewThatFits does).
    static func smaller(than size: DynamicTypeSize) -> [DynamicTypeSize] {
        guard size.isAccessibilitySize else { return [] }
        let steps: [DynamicTypeSize] = [.accessibility4, .accessibility3, .accessibility2, .accessibility1, .xxxLarge]
        return steps.filter { $0 < size }
    }
}
