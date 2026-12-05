// Experimental controls tries on the connection: the session runs them (Session.startTry, setBack and GuidedTest); the
// connection republishes each step for the Experimental page.
import VoltKit

extension ScooterConnection {
    /// BleController.visibility's recording flag, kept in step with the work reasons (AppModel.applyWorkPolicy).
    func syncRecording() {
        guard let s = session else { return }
        s.recording = !isSimulated && recordingNow()
    }

    func sessionTestChanged(_ s: Session) {
        guard s === session else { return }
        objectWillChange.send()
    }
}
