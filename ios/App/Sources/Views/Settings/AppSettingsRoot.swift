// Settings' app-wide choices applied to the whole app, as Android's MainActivity applies them:
// - Appearance: the window's style (so sheets, alerts, the keyboard and the status bar follow it), live, no restart;
//   Follow system leaves the window to the iPhone.
// - Text size and Language: Android rebuilds the activity after either (host.rebuild, recreate). Here the page stack is
//   built again under the same path, so every page, its navigation title and the page on screen are drawn afresh in the
//   new size and language, and the rider stays where they were.
// - Haptic feedback: every haptic the app asks for goes through voltSensoryFeedback or VoltHaptics, which obey it.
// - Connection cues: Android's ConnectionFeedbackState and ConnectionHapticPlayer (see ConnectionCues).

import Combine
import SwiftUI
import UIKit
import VoltKit

/// The scale Volt's own text size adds on top of Dynamic Type (Ui.textScale): VoltTypeSpec.font multiplies by it.
enum VoltTextScale {
    static var factor: CGFloat = 1

    /// The factor for one text style at the iPhone's current text size. Below 100% it always applies; above, it grows
    /// text only up to the iPhone's own largest size for that style, so the two sizes together never draw text past
    /// Dynamic Type's largest (where words would break mid-word): at Accessibility XXXL it adds nothing.
    static func factor(for style: Font.TextStyle) -> CGFloat { capped(factor, for: style) }

    /// Any scale (the text-size sheet's preview too) capped the same way, at a given iPhone text size.
    static func capped(_ scale: CGFloat, for style: Font.TextStyle, at category: UIContentSizeCategory? = nil) -> CGFloat {
        guard scale > 1 else { return scale }
        let metrics = UIFontMetrics(forTextStyle: style.uiStyle)
        let current = UITraitCollection(preferredContentSizeCategory: category ?? contentSize)
        let largestTraits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let now: CGFloat = metrics.scaledValue(for: 100, compatibleWith: current)
        let largest: CGFloat = metrics.scaledValue(for: 100, compatibleWith: largestTraits)
        let room: CGFloat = max(1, largest / now)
        return min(scale, room)
    }

    /// The size in points a Volt text role is drawn at, at an iPhone text size: Android's size, Volt's capped scale,
    /// then Dynamic Type.
    static func drawnSize(_ spec: VoltTypeSpec, at size: DynamicTypeSize) -> CGFloat {
        let category = UIContentSizeCategory(size)
        let scaled: CGFloat = spec.size * capped(factor, for: spec.style, at: category)
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        return UIFontMetrics(forTextStyle: spec.style.uiStyle).scaledValue(for: scaled, compatibleWith: traits)
    }

    /// The iPhone's text size, set by AppSettingsRoot from the environment (UIApplication's while it isn't).
    static var contentSize: UIContentSizeCategory = .large
}

extension VoltPalette {
    /// The stale colour for the size a text is actually drawn at (Volt's text size included): the 4.5:1 one until it is
    /// large text (above 18 pt), the fainter 3:1 one from there.
    static func stale(drawing spec: VoltTypeSpec, at size: DynamicTypeSize) -> Color {
        VoltTextScale.drawnSize(spec, at: size) >= 18.5 ? stale : staleSmall
    }
}

private extension Font.TextStyle {
    var uiStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
}

/// The app's settings read from UserDefaults under Android's names (PrefsRegistry.App), and applied.
enum AppSettingsState {
    static var prefs: Prefs { Prefs.standard() }

    /// The text scale drawn with (Ui's clamp of text_scale), and the language shown (Settings › Language), set into the
    /// places the views read them from. At launch before the model is built, in a background launch too (AppSession),
    /// and on every change (AppSettingsRoot), as Android applies its locale before anything is made (#1036 r1 F05).
    static func applyScaleAndLanguage() {
        VoltTextScale.factor = CGFloat(TextSize.applied(prefs.stored(TextSize.pref) ?? TextSize.fallback))
        let before = TextCatalog.language
        TextCatalog.chosenLanguage = AppLanguages.shown(choice: prefs.stored(PrefsRegistry.App.appLanguage) ?? "")
        if TextCatalog.language != before { languageChanged() }
    }

    /// The shown language changed: what iOS keeps as registered (the sounding alarm's Stop) is registered again, and
    /// the connection's published controls are worded again (their rows keep text; #1036 r1 F05, F08). Called from a
    /// view's body too, so the publish waits for the next turn.
    static var languageChanged: () -> Void = {
        SystemNoticeCenter.languageChanged()
        DispatchQueue.main.async { AppSession.current?.model?.languageChanged() }
    }

    /// The locale dates and times are formatted in (Fmt.displayLocale of the language shown).
    static var displayLocale: Locale { DisplayLocale.locale(language: TextCatalog.language, current: .autoupdatingCurrent) }

    /// DisplayTime.is24Hour for the stored time format and the phone's own clock.
    static var use24Hour: Bool { DisplayTime.is24Hour(prefs.stored(TimeFormat.pref), phone24Hour: DisplayTime.phone24Hour()) }

    /// Settings › Appearance on every window of the app.
    static func applyAppearance(_ stored: String?) {
        let style: UIUserInterfaceStyle
        switch Appearance.forced(stored) {
        case nil: style = .unspecified
        case true?: style = .dark
        case false?: style = .light
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windows = (scene as? UIWindowScene)?.windows else { continue }
            for window in windows where window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style }
        }
    }
}

/// Applies the settings at the page stack: placed on RootView's NavigationStack, inside the Router's state.
struct AppSettingsRoot: ViewModifier {
    @AppStorage(PrefsRegistry.App.theme.name) private var theme: String?
    @AppStorage(PrefsRegistry.App.textScale.name) private var textScale: Double = 1
    @AppStorage(PrefsRegistry.App.appLanguage.name) private var language = ""
    @AppStorage(PrefsRegistry.App.timeFormat.name) private var timeFormat: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let _ = AppSettingsState.applyScaleAndLanguage()
        let _ = VoltTextScale.contentSize = UIContentSizeCategory(typeSize)
        let key = Self.rebuildKey(scale: textScale, language: TextCatalog.language, timeFormat: timeFormat ?? "", typeSize: typeSize)
        content
            // A new text size, language or time format builds the pages again (Android's rebuild); the path is the
            // Router's, so the same pages come back.
            .id(key)
            .environment(\.locale, AppSettingsState.displayLocale)
            // Every switch plays Android's toggle haptic on the rider's flip (Haptics.FeedbackSwitch).
            .toggleStyle(VoltSwitchStyle())
            .onAppear { AppSettingsState.applyAppearance(theme) }
            .onChange(of: theme) { _, new in AppSettingsState.applyAppearance(new) }
    }

    struct RebuildKey: Hashable {
        let scale: Double
        let language: String
        let timeFormat: String
        /// The iPhone's text size, only while Volt's own size is above 100% (the only time it changes Volt's factor):
        /// otherwise Dynamic Type applies live and every page keeps what's typed and open.
        let typeSize: DynamicTypeSize?
    }

    static func rebuildKey(scale: Double, language: String, timeFormat: String, typeSize: DynamicTypeSize) -> RebuildKey {
        let applied = TextSize.applied(Float(scale))
        return RebuildKey(scale: scale, language: language, timeFormat: timeFormat, typeSize: applied > 1 ? typeSize : nil)
    }
}

// MARK: Haptics

/// Every haptic Volt plays obeys Settings › Haptic feedback (Haptics.enabled: haptics_enabled, on by default).
enum VoltHaptics {
    static var enabled: Bool { AppSettingsState.prefs.get(PrefsRegistry.App.hapticsEnabled) ?? true }
    /// What was played, for tests: "tick", "toggle-on", "toggle-off".
    @MainActor static var played: [String] = []

    /// Haptics.tick: a selection moved one step (a segment chosen, a top speed tapped).
    @MainActor static func tick() {
        guard enabled else { return }
        played.append("tick")
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// Haptics.toggle: a switch flipped by the rider, toward the side asked for (Android's TOGGLE_ON / TOGGLE_OFF: a
    /// firmer click on, a lighter one off).
    @MainActor static func toggle(_ on: Bool) {
        guard enabled else { return }
        played.append(on ? "toggle-on" : "toggle-off")
        UIImpactFeedbackGenerator(style: on ? .rigid : .light).impactOccurred(intensity: on ? 0.7 : 0.5)
    }

    /// Haptics.reject: a requested change didn't happen (riding mode's stopped Lock refused or put back).
    @MainActor static func reject() {
        guard enabled else { return }
        played.append("reject")
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

/// Every switch in the app (Haptics.FeedbackSwitch): the rider's flip plays the toggle haptic for the side asked for,
/// even when a scooter setting then puts the switch back until the scooter replies; a change from code stays silent.
/// Set once at the app's root, so each Toggle gets it.
struct VoltSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(isOn: Binding(get: { configuration.isOn }, set: { on in
            // Saved first, then the buzz (FeedbackSwitch: performClick, then Haptics.toggle): Haptic feedback's own
            // switch buzzes as it turns haptics on, not as it turns them off.
            configuration.isOn = on
            VoltHaptics.toggle(on)
        })) { configuration.label }
        .toggleStyle(.switch)
    }
}

extension Binding where Value: Equatable {
    /// A segmented choice (SegmentedSelector): a new selection by the rider ticks.
    @MainActor func ticking() -> Binding<Value> {
        Binding(get: { wrappedValue }, set: { new in
            if new != wrappedValue { VoltHaptics.tick() }
            wrappedValue = new
        })
    }
}

private struct VoltFeedback<Trigger: Equatable>: ViewModifier {
    let feedback: SensoryFeedback
    let trigger: Trigger
    let condition: (Trigger, Trigger) -> Bool
    @AppStorage(PrefsRegistry.App.hapticsEnabled.name) private var enabled = true

    func body(content: Content) -> some View {
        content.sensoryFeedback(feedback, trigger: trigger) { old, new in enabled && condition(old, new) }
    }
}

extension View {
    /// sensoryFeedback that stays silent while Settings › Haptic feedback is off.
    func voltSensoryFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T,
                                           condition: @escaping (T, T) -> Bool = { _, _ in true }) -> some View {
        modifier(VoltFeedback(feedback: feedback, trigger: trigger, condition: condition))
    }
}

// MARK: Connection cues

/// Android's connection haptics (MainActivity.observeConnectionFeedback, ConnectionFeedbackState,
/// ConnectionHapticPlayer): a cue when a real scooter's link becomes ready and when it is lost, while Volt is in front.
/// A simulation never cues; a change while Volt is away, or a new link, is a baseline; after a loss both cues stay quiet
/// for five seconds. The patterns, on the iPhone's impact generator (Android's composition primitives and scales):
/// - connected: a light click (rigid, 0.25), then 45 ms after it a firm thud (heavy, 0.85);
/// - lost: three fading ticks (light 0.35, 0.18, 0.08), 30 ms apart after each.
@MainActor
final class ConnectionCues: ObservableObject {
    private let state = ConnectionFeedbackState<ObjectIdentifier>(elapsed: {
        Int64(ProcessInfo.processInfo.systemUptime * 1000)
    })
    private var watch: AnyCancellable?
    private var current: (source: ObjectIdentifier?, connected: Bool) = (nil, false)
    private var focused = false
    private var generation = 0
    /// What was played, for tests: "connected" or "disconnected".
    private(set) var played: [String] = []

    func attach(_ model: AppModel) {
        guard watch == nil else { return }
        watch = model.$connection
            .map { connection -> AnyPublisher<(ObjectIdentifier?, Bool), Never> in
                guard let connection, !connection.isSimulated else { return Just((nil, false)).eraseToAnyPublisher() }
                let id = ObjectIdentifier(connection)
                return connection.$phase.map { (id, $0 == .ready) }.eraseToAnyPublisher()
            }
            .switchToLatest()
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] source, connected in self?.observe(source, connected) }
    }

    /// Volt in front (scene active) or not. Coming back is a baseline (Android's onWindowFocusChanged); leaving cancels.
    func setFocused(_ focused: Bool) {
        self.focused = focused
        if focused { state.baseline(current.source, connected: current.connected) }
        cancel()
    }

    func observe(_ source: ObjectIdentifier?, _ connected: Bool) {
        current = (source, connected)
        let event = state.observe(source, connected: connected, focused: focused)
        if !focused || source == nil { cancel(); return }
        if event != .none { play(connected: event == .connected) }
    }

    private func cancel() { generation += 1 }

    /// One impact: its style, intensity and delay in ms from the cue's start.
    private typealias Pulse = (UIImpactFeedbackGenerator.FeedbackStyle, CGFloat, Int)
    private static let connectedPulses: [Pulse] = [(.rigid, 0.25, 0), (.heavy, 0.85, 57)]
    private static let lostPulses: [Pulse] = [(.light, 0.35, 0), (.light, 0.18, 40), (.light, 0.08, 80)]

    private func play(connected: Bool) {
        cancel()
        guard focused, VoltHaptics.enabled else { return }
        played.append(connected ? "connected" : "disconnected")
        let pulses: [Pulse] = connected ? Self.connectedPulses : Self.lostPulses
        let token = generation
        for (style, intensity, delay) in pulses {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
                guard let self, token == self.generation, self.focused, VoltHaptics.enabled else { return }
                UIImpactFeedbackGenerator(style: style).impactOccurred(intensity: intensity)
            }
        }
    }
}
