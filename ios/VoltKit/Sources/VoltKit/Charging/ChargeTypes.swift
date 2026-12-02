// The charge types the estimates share, from ChargeSessionStore.java. Only what the estimate reads is here: the charger
// families, the recording snapshot's sources and the learned curve's durations. Storage itself (recordings, files,
// the snapshot of saved curves) is not ported.
import Foundation

/// A namespace that keeps Java's names: `ChargeSessionStore.Charger` and the like.
public enum ChargeSessionStore {
    /// The two charger families Volt knows (the UT5 MAX's standard and high-speed chargers; any model's learned families).
    public enum Charger: String, CaseIterable, Sendable {
        case stock = "STOCK", highSpeed = "HIGH_SPEED"
    }

    /// Where an estimate's time came from, as a charge recording saves it.
    public enum Source: String, Sendable {
        case currentRate = "CURRENT_RATE", stockReference = "STOCK_REFERENCE", personal = "PERSONAL", fastReference = "FAST_REFERENCE"
    }

    /// Who labelled a recording's charger (only DETECTED matters to the plug-in hold).
    public enum LabelSource: String, Sendable {
        case chosen = "CHOSEN", detected = "DETECTED", guess = "GUESS", setting = "SETTING"
    }

    /// Past charges a learned curve counts at most (Java's LEARN_SESSIONS).
    public static let LEARN_SESSIONS = 20

    /// What a charge recording keeps of the estimate at each sample (ChargingEstimate.recordingSnapshot). As Java's
    /// constructor: an unusable time is dropped with its source, a limit only with a target, sessions only when personal.
    public struct Estimate: Equatable, Sendable {
        public let version: String
        public let remainingMinutesToFull, remainingMinutesToLimit, targetPercent: Double?
        public let fullSource, limitSource: Source?
        public let learnedSessions: Int

        public init(version: String, remainingMinutesToFull full: Double?, remainingMinutesToLimit limit: Double?, targetPercent target: Double?,
                    fullSource: Source?, limitSource: Source?, learnedSessions: Int) {
            precondition(!version.isEmpty && version.count <= 64 && version.unicodeScalars.allSatisfy {
                ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" || $0 == "." || $0 == "-"
            }, "Invalid estimator version")
            func duration(_ value: Double?) -> Double? { value != nil && value!.isFinite && value! >= 0 ? value : nil }
            self.version = version
            remainingMinutesToFull = duration(full)
            targetPercent = target != nil && target!.isFinite && target! >= 0 && target! <= 100 && target! > 0 ? target : nil
            remainingMinutesToLimit = targetPercent == nil ? nil : duration(limit)
            self.fullSource = remainingMinutesToFull == nil ? nil : fullSource
            self.limitSource = remainingMinutesToLimit == nil ? nil : limitSource
            self.learnedSessions = self.fullSource == .personal || self.limitSource == .personal
                ? max(0, min(LEARN_SESSIONS, learnedSessions)) : 0
        }
    }

    /// Minutes over a span of battery levels from past charges (Curve), and how many charges back them.
    public struct Duration: Sendable {
        public let minutes: Double
        public let sessions: Int
        /// Some of it rests on one recording, or it joins a finish recording's own time.
        public let provisional: Bool
        /// Whether some percent of it rests on a single recording.
        public let single: Bool
        /// The level where a finish recording's own time takes over (the lowest, with several), or NaN for no join.
        public let joinedAt: Double

        init(_ minutes: Double, _ sessions: Int) { self.init(minutes, sessions, false, false, .nan) }
        init(_ minutes: Double, _ sessions: Int, _ provisional: Bool, _ single: Bool, _ joinedAt: Double) {
            self.minutes = minutes; self.sessions = sessions; self.provisional = provisional; self.single = single; self.joinedAt = joinedAt
        }
    }
}

// MARK: - Java arithmetic the port must keep (prefixed ch: other ports may define their own)

/// Java's Math.max for doubles: NaN wins, and +0.0 is above -0.0. Swift's max differs for both.
@inline(__always) func chMax(_ a: Double, _ b: Double) -> Double {
    if a.isNaN || b.isNaN { return .nan }
    if a == 0 && b == 0 { return a.sign == .minus ? b : a }
    return a >= b ? a : b
}

/// Java's Math.min for doubles: NaN wins, and -0.0 is below +0.0.
@inline(__always) func chMin(_ a: Double, _ b: Double) -> Double {
    if a.isNaN || b.isNaN { return .nan }
    if a == 0 && b == 0 { return a.sign == .minus ? a : b }
    return a <= b ? a : b
}

/// Java's Math.round(double): floor(x + 0.5) as a long (0 for NaN).
@inline(__always) func chRound(_ x: Double) -> Int64 {
    if x.isNaN { return 0 }
    let r = (x + 0.5).rounded(.down)
    if r >= 9.2e18 { return Int64.max }
    if r <= -9.2e18 { return Int64.min }
    return Int64(r)
}

/// Java's Double.toString for the plain-decimal range the statuses print (10^-3 up to 10^7): shortest digits, ".0"
/// for whole numbers. Swift's description matches it there.
func chJavaDouble(_ x: Double) -> String {
    if x.isNaN { return "NaN" }
    if x.isInfinite { return x < 0 ? "-Infinity" : "Infinity" }
    precondition(x == 0 || (abs(x) >= 1e-3 && abs(x) < 1e7), "chJavaDouble: outside the plain-decimal range")
    return x.description
}

/// Java's (int) cast of a double: truncation toward zero, NaN to 0, saturating.
@inline(__always) func chInt(_ x: Double) -> Int {
    if x.isNaN { return 0 }
    if x >= 2147483647 { return 2147483647 }
    if x <= -2147483648 { return -2147483648 }
    return Int(x)
}
