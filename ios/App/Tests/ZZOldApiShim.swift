// Failing-first only (never merged): the new tests' names on main's app code.
import Foundation
@testable import Volt
extension BackupFlow {
    var showsUnreadableNote: Bool { keepsUnreadable }
    var passwordsLocked: Bool { false }
}
extension ScooterConnection {
    func securityShown() {}
}
