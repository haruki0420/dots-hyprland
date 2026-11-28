import QtQuick
import QtTest
import "mocks"

TestCase {
    id: test
    name: "LockContext"
    when: windowShown
    property var subject
    Component { id: factory; LockContext {} }
    SignalSpy { id: unlocked; signalName: "unlocked" }

    function init() {
        Harness.reset();
        GlobalStates.screenLocked = false;
        subject = createTemporaryObject(factory, test);
        verify(subject !== null);
        Harness.query.started();
        Harness.query.stdout.text = "(<false>,)";
        Harness.query.stdout.streamFinished();
        GlobalStates.screenLocked = true;
        unlocked.target = subject;
        unlocked.clear();
    }
    function cleanup() {
        subject.stopFaceUnlock();
        GlobalStates.screenLocked = false;
        unlocked.target = null;
    }
    function test_retryAfterFailureClearsPasswordAndUnlocks() {
        subject.tryFaceUnlock();
        tryCompare(Harness, "starts", 1, 2200);
        Harness.current.finish(PamResult.Failed);
        verify(subject.canRetryFaceUnlock);
        subject.currentText = "typed password";
        subject.retryFaceUnlock();
        compare(subject.currentText, "");
        verify(!subject.canRetryFaceUnlock);
        subject.retryFaceUnlock(); // repeated clicks cannot create more attempts
        tryCompare(Harness, "starts", 2, 2200);
        Harness.current.finish(PamResult.Success);
        compare(unlocked.count, 1);
        compare(unlocked.signalArguments[0][0], LockContext.ActionEnum.Unlock);
    }
    function test_retryClosedLidDoesNotStart() {
        Harness.monitor.stdout.read("{'LidIsClosed': <true>}");
        verify(!subject.canRetryFaceUnlock);
        subject.retryFaceUnlock();
        wait(1600);
        compare(Harness.starts, 0);
    }
    function test_retryCannotApprovePowerActionsOrPasswordConversation() {
        subject.targetAction = LockContext.ActionEnum.Poweroff;
        verify(!subject.canRetryFaceUnlock);
        subject.retryFaceUnlock();
        subject.targetAction = LockContext.ActionEnum.Unlock;
        subject.unlockInProgress = true;
        verify(!subject.canRetryFaceUnlock);
        subject.retryFaceUnlock();
        wait(1600);
        compare(Harness.starts, 0);
    }
    function test_retryOnUnlockedDesktopDoesNotStart() {
        GlobalStates.screenLocked = false;
        verify(!subject.canRetryFaceUnlock);
        subject.retryFaceUnlock();
        wait(1600);
        compare(Harness.starts, 0);
    }
    function test_retryFaceUnlockIsNotAbortedByPasswordClearTimer() {
        subject.tryFaceUnlock();
        tryCompare(Harness, "starts", 1, 2200);
        Harness.current.finish(PamResult.Failed);
        subject.currentText = "typed";
        subject.retryFaceUnlock();
        tryCompare(Harness, "starts", 2, 2200);
        // After 10s from retryFaceUnlock(), passwordClearTimer must not abort active face auth.
        wait(8800);
        verify(subject.faceUnlockActive);
        compare(Harness.aborts, 0);
        Harness.current.finish(PamResult.Success);
        compare(unlocked.count, 1);
    }
    function test_fingerprintErrorAfterUnlockDoesNotRestart() {
        subject.fingerprintsConfigured = true;
        subject.tryFingerUnlock();
        compare(Harness.starts, 1);
        verify(Harness.fingerPam !== null);
        GlobalStates.screenLocked = false;
        Harness.fingerPam.finish(PamResult.Error);
        compare(Harness.starts, 1);
    }
    function test_faceSuccessUnlocksBeforeStoppingFingerprintPam() {
        subject.fingerprintsConfigured = true;
        subject.tryFingerUnlock();
        const fingerPam = Harness.fingerPam;
        let lockedAtFingerAbort = true;
        const onActive = () => {
            if (!fingerPam.active)
                lockedAtFingerAbort = GlobalStates.screenLocked;
        };
        const onUnlock = () => {
            GlobalStates.screenLocked = false;
        };
        fingerPam.activeChanged.connect(onActive);
        subject.unlocked.connect(onUnlock);
        subject.tryFaceUnlock();
        tryCompare(Harness, "starts", 2, 2200);
        Harness.current.finish(PamResult.Success);
        verify(!lockedAtFingerAbort);
        fingerPam.activeChanged.disconnect(onActive);
        subject.unlocked.disconnect(onUnlock);
    }
}
