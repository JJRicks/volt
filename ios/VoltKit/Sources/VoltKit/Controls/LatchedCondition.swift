// Port of LatchedCondition.java: a condition that, once found closed, stays closed. A held change (Session.holdUnsent)
// looks at it at every motion report and once more just before its frame would go out.

public final class LatchedCondition {
    private let condition: () -> Bool
    private var closed = false

    public init(_ condition: @escaping () -> Bool) { self.condition = condition }

    /// One look: false from the first look that finds the condition closed, and from then on.
    public func holds() -> Bool {
        if !closed && !condition() { closed = true }
        return !closed
    }
}
