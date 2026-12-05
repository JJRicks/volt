// Experimental controls tries on the connection: the session runs them (Session.startTry, setBack and GuidedTest); the
// connection republishes each step for the Experimental page.
import VoltKit

extension ScooterConnection {
    func sessionTestChanged(_ s: Session) {
        guard s === session else { return }
        objectWillChange.send()
    }
}
