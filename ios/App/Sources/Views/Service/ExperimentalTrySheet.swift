// One control's try sheet (Android's MoreScreen.LabSheet): the orange caution card (untested on this model, and where
// the official app offers it instead), Now and Last try, the refusal note, what Volt is doing while a try runs, "Did
// you see it change?" with Yes / No / Skip, the unfinished try's words, then the value radio rows (or a slider for a
// range: the UT5 MAX speed caps), the per-value caution, why it can't be sent now, Try and Set back, the sheet's note
// and its English source line. Drawn from ExperimentalPage.sheet; Try and Set back go through the connection
// (ControlPanel.tryValue / setBack and the gate). Closing the sheet while it asks counts as Skip.
import SwiftUI
import VoltKit

/// The sheet over a connection it follows, or (disconnected) over the saved scooter alone, where nothing can be sent.
struct ExperimentalTrySheet: View {
    let key: String
    let connection: ScooterConnection?
    var review: () -> Void = {}
    var body: some View {
        if let connection { ObservedTrySheet(key: key, connection: connection, review: review) }
        else { ExperimentalTrySheetContent(key: key, connection: nil, review: review) }
    }
}

private struct ObservedTrySheet: View {
    let key: String
    @ObservedObject var connection: ScooterConnection
    let review: () -> Void
    var body: some View { ExperimentalTrySheetContent(key: key, connection: connection, review: review) }
}

private struct ExperimentalTrySheetContent: View {
    let key: String
    let connection: ScooterConnection?
    /// The unfinished try's Review (MoreScreen.reviewTry): the sheet closes and the review opens.
    var review: () -> Void = {}
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    /// The owner's pick (nil: the sheet's default, the first value other than the current one).
    @State private var picked: Int?
    /// Why a Try or Set back didn't start (the session's notice), shown until the next tap.
    @State private var refusal: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let inputs = experimentalInputs(connection, model: model, units: units)
        if let sheet = ExperimentalPage.sheet(inputs, key, selected: picked) {
            ControlSheetFrame(title: sheet.title) {
                caution(sheet)
                facts(sheet)
                if sheet.refusedNote { caption(TextCatalog.string("more_lab_refused_note")).padding(.top, 10).accessibilityIdentifier("lab-refused") }
                if sheet.acceptedNote { caption(TextCatalog.string("more_lab_accepted_ride_note")).padding(.top, 10).accessibilityIdentifier("lab-accepted") }
                if let progress = sheet.progress {
                    Text(progress).font(VoltTypeSpec(.regular, 14, .body).font).foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 12)
                        .accessibilityIdentifier("lab-progress")
                }
                if let question = sheet.question { observe(question) }
                if sheet.unfinished {
                    Text(TextCatalog.string("more_lab_unfinished_text")).font(VoltTypeSpec(.regular, 14, .body).font)
                        .foregroundStyle(VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4).padding(.top, 12).accessibilityIdentifier("lab-unfinished")
                    Button(TextCatalog.string("more_lab_review")) { review() }
                        .buttonStyle(VoltPrimaryButtonStyle()).padding(.top, 4).accessibilityIdentifier("lab-review")
                }
                if sheet.controls { controls(sheet) }
                caption(TextCatalog.string("more_lab_sheet_note")).padding(.top, 8)
                if let source = sheet.source {
                    Text(source).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 6)
                }
            }
            .onDisappear {
                // Leaving the question unanswered counts as Skip, so the try doesn't hold every other change.
                if let connection, let t = connection.session?.test, !t.terminal, t.keeps, t.feature == key, t.phase == .observe { connection.testEffect(nil) }
            }
        } else {
            // The control isn't an Experimental try now (the model or the rules changed): the sheet closes.
            Color.clear.onAppear { dismiss() }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }

    private func caution(_ sheet: ExperimentalPage.Sheet) -> some View {
        // At the accessibility sizes the icon sits above the words, so they get the card's whole width.
        let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return stack {
            Image(systemName: "flask").font(.system(size: 18, weight: .semibold)).foregroundStyle(RideColors.orange)
                .frame(width: 22, height: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(sheet.cautionTitle).font(VoltTypeSpec(.bold, 15, .headline).font).foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(sheet.why).font(VoltTypeSpec(.regular, 13.5, .subheadline).font).foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(RideColors.orange.opacity(scheme == .dark ? 26.0 / 255 : 18.0 / 255)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(RideColors.orange.opacity(scheme == .dark ? 80.0 / 255 : 70.0 / 255), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .padding(.top, 6)
    }

    private func facts(_ sheet: ExperimentalPage.Sheet) -> some View {
        SettingsGroup {
            fact(TextCatalog.string("more_lab_now_label")) {
                Text(sheet.now).font(VoltTypeSpec(.bold, 15, .body).font).foregroundStyle(VoltPalette.text)
            }
            Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.leading, VoltMetrics.groupCardPaddingHorizontal)
            lastTry(sheet.status)
                .accessibilityValue(sheet.status.spoken)
        }
        .padding(.top, 12)
    }

    /// MoreScreen.LabSheet.fact: the name, then the value at the line's end. Where the two don't fit one line (the
    /// largest sizes) the value goes under the name, so neither breaks a word and the value is never pushed out.
    private func fact<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        let shown = value()
        return ViewThatFits(in: .horizontal) {
            HStack {
                factName(label).lineLimit(1).fixedSize()
                Spacer(minLength: 12)
                shown.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                WholeWordText(text: label).font(VoltTypeSpec(.regular, 14, .body).font).foregroundStyle(VoltPalette.muted)
                shown
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 8)
        .frame(minHeight: 50)
        .accessibilityElement(children: .combine)
    }

    private func factName(_ label: String) -> some View {
        Text(label).font(VoltTypeSpec(.regular, 14, .body).font).foregroundStyle(VoltPalette.muted)
    }

    /// Last try: its pill's rungs on the name's line, longest first (LadderPill); where none fits there, the full
    /// words under the name. The sheet always says it: the empty last rung is the list row's, not the sheet's (G09).
    private func lastTry(_ status: ExperimentalPage.Status) -> some View {
        let label = TextCatalog.string("more_lab_last_try")
        let said = status.rungs.filter { !$0.isEmpty }
        // No words at all: the name alone on its line.
        let rungs = said.isEmpty ? [""] : said
        return ViewThatFits(in: .horizontal) {
            ForEach(Array(rungs.enumerated()), id: \.offset) { _, words in
                HStack {
                    factName(label).lineLimit(1).fixedSize()
                    Spacer(minLength: 12)
                    if !words.isEmpty { ExperimentalStatusPill(status: status, only: words) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                WholeWordText(text: label).font(VoltTypeSpec(.regular, 14, .body).font).foregroundStyle(VoltPalette.muted)
                ExperimentalStatusPill(status: status, whole: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 8)
        .frame(minHeight: 50)
        .accessibilityElement(children: .combine)
    }

    private func observe(_ question: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VoltSectionLabel(text: TextCatalog.string("more_lab_your_answer")).padding(.top, VoltMetrics.cardGap)
            VoltCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(question).font(VoltTypeSpec(.bold, 16, .headline).font).foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("lab-question")
                    Text(TextCatalog.string("more_lab_look_hint")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(TextCatalog.string("more_yes")) { connection?.testEffect(true) }
                        .buttonStyle(VoltPrimaryButtonStyle()).accessibilityIdentifier("lab-observe-yes")
                    HStack(spacing: 12) {
                        Button(TextCatalog.string("more_no")) { connection?.testEffect(false) }
                            .buttonStyle(VoltSecondaryButtonStyle()).accessibilityIdentifier("lab-observe-no")
                        Button(TextCatalog.string("more_skip")) { connection?.testEffect(nil) }
                            .buttonStyle(VoltSecondaryButtonStyle()).accessibilityIdentifier("lab-observe-skip")
                    }
                }
            }
        }
    }

    @ViewBuilder private func controls(_ sheet: ExperimentalPage.Sheet) -> some View {
        VoltSectionLabel(text: TextCatalog.string(sheet.sliding ? "more_lab_choose_limit" : "more_lab_choose_value")).padding(.top, VoltMetrics.cardGap)
        if sheet.sliding { slider(sheet) } else { options(sheet) }
        if let caution = sheet.caution {
            Text(caution).font(VoltTypeSpec(.regular, 13.5, .subheadline).font).foregroundStyle(RideColors.orange)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 8)
                .accessibilityIdentifier("lab-caution")
        }
        if let why = refusal ?? sheet.reason {
            Text(why).font(VoltTypeSpec(.regular, 13.5, .subheadline).font).foregroundStyle(ControlColors.danger)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 4)
                .accessibilityIdentifier("lab-reason")
        }
        VStack(spacing: 10) {
            if sheet.goShown {
                Button(sheet.goTitle) { send(sheet) }
                    .buttonStyle(VoltPrimaryButtonStyle()).disabled(!sheet.goEnabled).accessibilityIdentifier("lab-try-button")
            }
            if sheet.backShown {
                Button(sheet.backTitle) { setBack() }
                    .buttonStyle(VoltSecondaryButtonStyle()).disabled(!sheet.backEnabled).accessibilityIdentifier("lab-back-button")
            }
        }
        .padding(.top, 12)
    }

    private func options(_ sheet: ExperimentalPage.Sheet) -> some View {
        SettingsGroup {
            ForEach(Array(sheet.options.enumerated()), id: \.element.value) { index, option in
                if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.leading, VoltMetrics.groupCardPaddingHorizontal) }
                Button { picked = option.value; refusal = nil } label: {
                    HStack(spacing: 10) {
                        Text(option.label).font(VoltTypeSpec(.regular, 16, .body).font).foregroundStyle(VoltPalette.text)
                            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        if option.isNow {
                            Text(TextCatalog.string("more_lab_now_label")).font(VoltTypeSpec(.regular, 12, .caption).font).foregroundStyle(VoltPalette.muted)
                        }
                        ExperimentalRadio(checked: option.selected).padding(.leading, 4)
                    }
                    .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal).padding(.vertical, 10)
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.voltRow)
                .accessibilityLabel(option.label)
                // The current value's "Now" is said too, after its selected state (#887 r1 F04).
                .accessibilityValue([option.selected ? ControlsText.selected : ControlsText.notSelected,
                                     option.isNow ? TextCatalog.string("more_lab_now_label") : nil].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(option.selected ? .isSelected : [])
                .accessibilityIdentifier("lab-option-\(option.value)")
            }
        }
    }

    private func slider(_ sheet: ExperimentalPage.Sheet) -> some View {
        let range = sheet.range
        let at = sheet.selected.flatMap { range.firstIndex(of: $0) } ?? 0
        return VoltCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(sheet.sliderText).font(VoltTypeSpec(.bold, 16, .headline).font).foregroundStyle(VoltPalette.text)
                    .accessibilityHidden(true)
                // The slider moves over the allowed values only (Off or 8–32 km/h for a speed limit), never between them.
                Slider(value: Binding(get: { Double(at) }, set: { n in
                    let i = Int(n.rounded())
                    if range.indices.contains(i) { picked = range[i]; refusal = nil }
                }), in: 0...Double(Swift.max(1, range.count - 1)), step: 1)
                .tint(VoltPalette.accent)
                .frame(minHeight: 48)
                .accessibilityLabel(sheet.title)
                .accessibilityValue(sheet.sliderText)
                .accessibilityIdentifier("lab-slider")
            }
        }
    }

    private func send(_ sheet: ExperimentalPage.Sheet) {
        guard let value = sheet.selected else { return }
        // The pick stays the value tried: the default pick isn't worked out again from the new current value, so a kept
        // try offers Set back alone, as Android's sheet keeps its selection (#887 r1 F05).
        picked = value
        refusal = connection?.tryValue(key, to: value) == true ? nil : connection?.securityMessage
    }

    private func setBack() {
        refusal = connection?.setBack(key) == true ? nil : connection?.securityMessage
    }
}

/// Ui.RadioDot: a grey 2 pt ring, or a 5 pt red ring when chosen.
private struct ExperimentalRadio: View {
    let checked: Bool
    var body: some View {
        let width: CGFloat = checked ? 5 : 2
        Circle().inset(by: width / 2).stroke(checked ? VoltPalette.accent : VoltPalette.muted, lineWidth: width)
            .frame(width: 22, height: 22).accessibilityHidden(true)
    }
}
