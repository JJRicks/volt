// Whether the scooter is charging, as Volt's dashboard decides it: ScooterPowerState.charging (Java), with the
// status window from CapabilityResolver.STATUS_MAX_AGE_MS. Parity: ios/Parity/app-v1.json ("charging").
// Named ChargingRule, not ScooterPowerState, so it doesn't collide with the controls port's full ScooterPowerState;
// the app switches to that one once it lands, and this file goes.

public enum ChargingRule {
    /// A current at least this large (either sign) counts as charging.
    public static let chargingCurrentA = 0.2
    /// CapabilityResolver.STATUS_MAX_AGE_MS: a reading older than this isn't fresh.
    public static let statusMaxAgeMs: Int64 = 7000

    /// Charging when a fresh charging state is non-zero, or a fresh current is at least 0.2 A either way.
    public static func charging(chargingState: Double?, stateAgeMs: Int64, currentA: Double?, currentAgeMs: Int64) -> Bool {
        if let chargingState, fresh(stateAgeMs), chargingState != 0 { return true }
        if let currentA, fresh(currentAgeMs), abs(currentA) >= chargingCurrentA { return true }
        return false
    }

    static func fresh(_ ageMs: Int64) -> Bool { ageMs >= 0 && ageMs <= statusMaxAgeMs }
}
