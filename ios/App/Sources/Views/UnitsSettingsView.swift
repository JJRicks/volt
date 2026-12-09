// Units, as Android's More › Units (MoreScreen.units): "Distance & speed" (Miles / mph, km / km/h, Both) and
// "Temperature" (Celsius · °C, Fahrenheit · °F), each a segmented choice. Stored in UserDefaults under Android's own
// preference names and values ("units": mi, km, dual; "temperature_unit": c, f) with Android's defaults (mi, c), so a
// backup restore maps one to one. Display only: no value sent to the scooter changes with them.
// At the largest text sizes the segments become a list of choices, so no option is cut off.

import SwiftUI
import VoltKit

struct UnitsSettingsView: View {
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    @AppStorage(TimeFormat.pref.name) private var timeFormat = TimeFormat.fallback

    var body: some View {
        VoltPage(title: L.unitsTitle) {
            UnitsField(title: L.unitsDistance, options: UnitPreferences.unitsOptions,
                       selection: shown($units, UnitPreferences.normalizedUnits))
            UnitsField(title: L.unitsTemperature, options: UnitPreferences.temperatureOptions,
                       selection: shown($temperature, UnitPreferences.normalizedTemperature))
            // Android's third field (MoreScreen.units): Follow system, 12 hour, 24 hour.
            UnitsField(title: L.unitsTime, options: timeOptions, selection: shown($timeFormat, Self.knownTime))
        }
        .navigationTitle("")
    }

    private var timeOptions: [(label: String, value: String)] {
        var out: [(label: String, value: String)] = []
        for (label, value) in zip(TimeFormat.names, TimeFormat.values) { out.append((label: label, value: value)) }
        return out
    }

    private static func knownTime(_ stored: String) -> String {
        TimeFormat.values.contains(stored) ? stored : TimeFormat.fallback
    }

    /// A stored value Android doesn't know (none of its options) shows as Android's default, as segmentedField's restyle
    /// selects it, and is never written back just by opening the page: only a pick writes.
    private func shown(_ stored: Binding<String>, _ normalized: @escaping (String) -> String) -> Binding<String> {
        Binding(get: { normalized(stored.wrappedValue) }, set: { if $0 != stored.wrappedValue { stored.wrappedValue = $0 } })
    }
}

extension VoltType {
    /// segmentedField's caption over its selector (MoreScreen.java:1540): 12.5 sp regular, muted, as written.
    static let fieldCaption = VoltTypeSpec(.regular, 12.5, .footnote)
}

/// One setting: its caption over a segmented choice (Android's segmentedField). Appearance's sheet leaves the caption
/// out, as Android's dialog hides it (its title already says it).
struct UnitsField: View {
    let title: String
    let options: [(label: String, value: String)]
    @Binding var selection: String
    var showsTitle = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsTitle {
                // MoreScreen.segmentedField: 2 dp in, 12 dp above (the page's card gap gives 10 of it), 6 dp below.
                Text(title)
                    .font(VoltType.fieldCaption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                    .padding(.top, 12 - VoltMetrics.cardGap)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            if typeSize.isAccessibilitySize {
                VoltCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(options.enumerated()), id: \.element.value) { index, option in
                            if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.leading, VoltMetrics.cardPadding) }
                            Button { $selection.ticking().wrappedValue = option.value } label: {
                                HStack {
                                    Text(option.label)
                                        .font(VoltType.rowTitle.font)
                                        .foregroundStyle(VoltPalette.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 8)
                                    if option.value == selection {
                                        Image(systemName: "checkmark").foregroundStyle(VoltPalette.accentText).accessibilityHidden(true)
                                    }
                                }
                                .padding(.horizontal, VoltMetrics.cardPadding)
                                .padding(.vertical, VoltMetrics.rowPaddingVertical)
                                .frame(minHeight: VoltMetrics.rowMinHeight)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.voltRow)
                            .accessibilityAddTraits(option.value == selection ? .isSelected : [])
                        }
                    }
                }
            } else {
                Picker(title, selection: $selection.ticking()) {
                    ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel(title)
            }
        }
    }
}

/// My scooters' Units row (Android's More › Units row): its name and the current choice, "mi · °C".
struct UnitsRow: View {
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault

    var body: some View {
        NavigationLink(value: Route.units) {
            VoltCard(padding: VoltMetrics.cardPadding, outlined: true) {
                HStack(spacing: VoltMetrics.rowIconGap) {
                    VoltIconSquare(symbol: "ruler")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L.unitsTitle)
                            .font(VoltType.rowTitle.font)
                            .foregroundStyle(VoltPalette.text)
                        Text(UnitPreferences.summary(units: units, temperature: temperature))
                            .font(VoltType.rowValue.font)
                            .foregroundStyle(VoltPalette.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .voltSymbol(13, weight: .semibold)
                        .foregroundStyle(VoltPalette.muted)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.voltRow)
    }
}
