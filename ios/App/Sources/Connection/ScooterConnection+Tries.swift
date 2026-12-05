// Experimental controls tries on the connection: the session runs them (Session.startTry, setBack and GuidedTest); the
// connection republishes each step for the Experimental page, and the page's taps come through here (BleController's
// setExperimental, setBack and testEffect). Every write goes through ControlPanel.tryValue / setBack and the gate.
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

    /// A try of one value (BleController.setExperimental). False when it didn't start; the words why are in
    /// securityMessage (the session's notice).
    @discardableResult
    func tryValue(_ key: String, to value: Int) -> Bool {
        securityMessage = nil
        syncRecording()
        let started = panel.tryValue(key, to: value, wallMs: RideController.wallMs())
        afterTry()
        return started
    }

    /// Set back in one tap (BleController.setBack): exactly the value before the try, or nothing.
    @discardableResult
    func setBack(_ key: String) -> Bool {
        securityMessage = nil
        syncRecording()
        let started = panel.setBack(key, wallMs: RideController.wallMs())
        afterTry()
        return started
    }

    /// The owner's answer to "Did you see it change?" (nil: Skip, also when the sheet closes unanswered).
    func testEffect(_ saw: Bool?) {
        session?.testEffect(saw)
        afterTry()
    }

    private func afterTry() {
        publishControls()
        catchUp()
        objectWillChange.send()
    }
}
