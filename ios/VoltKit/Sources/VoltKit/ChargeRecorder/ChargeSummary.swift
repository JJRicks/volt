// Port of ChargeSessionStore.Summary and Curve.summary / Curve.jump: a learned curve's coverage per 1%, for the
// "What Volt has learned" chart and words.
import Foundation

extension ChargeSessionStore {
    /// A curve's coverage per 1% (Curve.summary): an immutable copy.
    public struct Summary: Sendable {
        public enum Coverage: String, Sendable {
            case none = "NONE", provisional = "PROVISIONAL", robust = "ROBUST", disagreeing = "DISAGREEING", jump = "JUMP"
        }
        public struct Bin: Sendable {
            public let percent: Int
            public let coverage: Coverage
            public let sessions: Int
            public let minutes: Double?
            public let watts: Double?
            public let finishCovered: Bool
            public let outsideTemperature: Bool
        }
        public let charger: Charger
        public let qualifiedSessions: Int
        /// Where each finish recording starts (its first full percent), lowest first.
        public let finishStarts: [Double]
        /// 100 bins, 0% to 99%.
        public let bins: [Bin]
        /// The scooter's own percent jump: -1, -1 and 0 for none.
        public let jumpFrom, jumpTo, jumpRecordings: Int
    }
}

extension ChargeSessionStore.Curve {
    /// Read-only: the curve's coverage per percent, for a chart of the saved curve.
    public func summary() -> ChargeSessionStore.Summary {
        typealias S = ChargeSessionStore.Summary
        let starts = finishStarts()
        let jump = Self.jump(summaryJumps())
        var bins: [S.Bin] = []
        let state = summaryState()
        for bin in 0..<100 {
            let usable = state.minutes[bin].isFinite && state.counts[bin] >= 1
            var coverage: S.Coverage = usable ? (state.counts[bin] >= 2 ? .robust : .provisional) : state.covering[bin] >= 2 ? .disagreeing : .none
            if coverage == .none, let jump, bin > jump[0] && bin < jump[1] { coverage = .jump }
            var finish = false
            for start in starts where Double(bin) >= start { finish = true; break }
            bins.append(S.Bin(percent: bin, coverage: coverage, sessions: usable ? state.counts[bin] : state.covering[bin],
                              minutes: usable ? state.minutes[bin] : nil, watts: state.watts[bin].isFinite ? state.watts[bin] : nil,
                              finishCovered: finish, outsideTemperature: state.outsideTemperature[bin] > 0))
        }
        return S(charger: charger, qualifiedSessions: qualifiedSessions, finishStarts: starts, bins: bins,
                 jumpFrom: jump?[0] ?? -1, jumpTo: jump?[1] ?? -1, jumpRecordings: jump == nil ? 0 : jump!.count > 2 ? jump![2] : 1)
    }

    /// The recordings' jumps as one {from, to, recordings}, or nil for none (Java's Curve.jump).
    static func jump(_ jumps: [[Int]]) -> [Int]? {
        var sorted = jumps.filter { $0.count >= 2 && $0[0] >= 0 && $0[1] <= 100 && $0[1] > $0[0] }
        // Java's List.sort is stable; Swift's sort is not, but equal keys are equal pairs here.
        sorted.sort { $0[0] != $1[0] ? $0[0] < $1[0] : $0[1] < $1[1] }
        var best: [Int]?, group: [Int]?
        for jump in sorted {
            if group != nil && jump[0] < group![1] { group![1] = Swift.max(group![1], jump[1]); group![2] += 1 }
            else { best = better(best, group); group = [jump[0], jump[1], 1] }
        }
        return better(best, group)
    }
    private static func better(_ a: [Int]?, _ b: [Int]?) -> [Int]? {
        guard let a else { return b }
        guard let b else { return a }
        return b[2] > a[2] || b[2] == a[2] && b[1] > a[1] ? b : a
    }
}
