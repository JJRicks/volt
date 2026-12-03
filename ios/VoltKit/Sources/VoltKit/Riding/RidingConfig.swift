// Port of RidingConfig.java: per-scooter riding mode storage in app_settings, under Android's names and with Android's
// bytes: the layout (riding_layout_v1_<id>) and the power bar's observed scale (riding_power_scale_v1_<id>). Both travel
// with Dashboards backups.

public final class RidingConfig {
    public static let LAYOUT_PREFIX = "riding_layout_v1_", SCALE_PREFIX = "riding_power_scale_v1_"
    static let NAMESPACE = "app_settings"

    private let storage: PrefStorage
    public let profileId: String

    public init(_ storage: PrefStorage, profileId: String) { self.storage = storage; self.profileId = profileId }

    private func string(_ prefix: String) -> String? {
        if case let .string(text)? = storage.value(RidingConfig.NAMESPACE, prefix + profileId, as: .string) { return text }
        return nil
    }

    /// The saved layout, or the shipped defaults when there is none or it can't be read.
    public func layout() -> RidingLayout { RidingLayout.parse(string(RidingConfig.LAYOUT_PREFIX)) }

    public func save(_ layout: RidingLayout) { storage.set(.string(layout.toJson()), RidingConfig.NAMESPACE, RidingConfig.LAYOUT_PREFIX + profileId) }

    /// The saved power scale, or the starting scale.
    public func powerScale() -> RidingValues.PowerScale {
        guard let saved = string(RidingConfig.SCALE_PREFIX) else { return RidingValues.PowerScale() }
        guard let parsed = try? BackupJson.parse(saved, 2), let o = try? BackupJson.object(parsed) else { return RidingValues.PowerScale() }
        return RidingValues.PowerScale(drawW: o["draw"]?.number ?? RidingValues.PowerScale.DRAW_START_W,
                                       regenW: o["regen"]?.number ?? RidingValues.PowerScale.REGEN_START_W)
    }

    public func save(_ scale: RidingValues.PowerScale) {
        storage.set(.string(RidingConfig.scaleJson(scale)), RidingConfig.NAMESPACE, RidingConfig.SCALE_PREFIX + profileId)
    }
    /// {"draw":<Math.round>,"regen":<Math.round>}, as Android writes it.
    public static func scaleJson(_ scale: RidingValues.PowerScale) -> String {
        "{\"draw\":" + String(RidingValues.round(scale.drawW)) + ",\"regen\":" + String(RidingValues.round(scale.regenW)) + "}"
    }
}
