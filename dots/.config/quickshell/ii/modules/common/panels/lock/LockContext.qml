import qs
import qs.modules.common
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam

Scope {
    id: root

    enum ActionEnum { Unlock, Poweroff, Reboot }

    signal shouldReFocus()
    signal unlocked(targetAction: var)
    signal failed()

    // These properties are in the context and not individual lock surfaces
    // so all surfaces can share the same state.
    property string currentText: ""
    property bool unlockInProgress: false
    property bool showFailure: false
    property bool fingerprintsConfigured: false
    property var targetAction: LockContext.ActionEnum.Unlock
    property bool alsoInhibitIdle: false
    readonly property bool faceUnlockActive: faceUnlockLoader.item?.active ?? false
    readonly property bool canRetryFaceUnlock: faceUnlockLoader.item?.retryAvailable ?? false

    function tryFaceUnlock() {
        faceUnlockLoader.item?.schedule();
    }

    function retryFaceUnlock() {
        if (!canRetryFaceUnlock) return;
        // An explicit retry switches back from password entry to the camera.
        root.clearText();
        root.tryFaceUnlock();
    }

    function stopFaceUnlock() {
        faceUnlockLoader.item?.stop();
    }

    Loader {
        id: faceUnlockLoader
        active: Config.options.lock.security.faceUnlockOnResume
        sourceComponent: FaceUnlock {
            LidState { id: lidState }
            readinessKnown: lidState.known
            readonly property bool retryAvailable: lidState.known && !lidState.closed
                && GlobalStates.screenLocked && root.targetAction === LockContext.ActionEnum.Unlock
                && !root.unlockInProgress && !requested && !active
            canAuthenticate: lidState.known && !lidState.closed && GlobalStates.screenLocked
                && root.targetAction === LockContext.ActionEnum.Unlock
                && root.currentText.length === 0 && !root.unlockInProgress
            Component.onCompleted: {
                // Also handle enabling the option while the screen is locked.
                if (GlobalStates.screenLocked) Qt.callLater(root.tryFaceUnlock);
            }
            onAuthenticated: {
                root.stopFingerPam();
                root.unlocked(LockContext.ActionEnum.Unlock);
            }
        }
    }

    function resetTargetAction() {
        root.targetAction = LockContext.ActionEnum.Unlock;
    }

    function clearText() {
        root.currentText = "";
    }

    function resetClearTimer() {
        passwordClearTimer.restart();
    }

    function reset() {
        stopFaceUnlock();
        root.resetTargetAction();
        root.clearText();
        root.unlockInProgress = false;
        stopFingerPam();
    }

    Timer {
        id: passwordClearTimer
        interval: 10000
        onTriggered: {
            if (!root.unlockInProgress) {
                root.resetTargetAction();
                root.clearText();
            }
        }
    }

    onCurrentTextChanged: {
        if (currentText.length > 0) {
            showFailure = false;
            GlobalStates.screenUnlockFailed = false;
            passwordClearTimer.restart();
        } else {
            passwordClearTimer.stop();
        }
        GlobalStates.screenLockContainsCharacters = currentText.length > 0;
    }

    function tryUnlock(alsoInhibitIdle = false) {
        stopFaceUnlock();
        root.alsoInhibitIdle = alsoInhibitIdle;
        root.unlockInProgress = true;
        pam.start();
    }

    function tryFingerUnlock() {
        if (root.fingerprintsConfigured) {
            fingerPam.start();
        }
    }

    function stopFingerPam() {
        if (fingerPam.active) {
            fingerPam.abort();
        }
    }

    Process {
        id: fingerprintCheckProc
        running: true
        command: ["bash", "-c", "fprintd-list $(whoami)"]
        stdout: StdioCollector {
            id: fingerprintOutputCollector
            onStreamFinished: {
                root.fingerprintsConfigured = fingerprintOutputCollector.text.includes("Fingerprints for user");
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0) {
                // console.warn("[LockContext] fprintd-list command exited with error:", exitCode, exitStatus);
                root.fingerprintsConfigured = false;
            }
        }
    }
    
    PamContext {
        id: pam

        // pam_unix will ask for a response for the password prompt
        onPamMessage: {
            if (this.responseRequired) {
                this.respond(root.currentText);
            }
        }

        // pam_unix won't send any important messages so all we need is the completion status.
        onCompleted: result => {
            if (result == PamResult.Success) {
                root.unlocked(root.targetAction);
                stopFingerPam();
            } else {
                root.clearText();
                root.unlockInProgress = false;
                GlobalStates.screenUnlockFailed = true;
                root.showFailure = true;
            }
        }
    }

    PamContext {
        id: fingerPam

        configDirectory: "pam"
        config: "fprintd.conf"

        onCompleted: result => {
            if (result == PamResult.Success) {
                root.unlocked(root.targetAction);
                stopFingerPam();
            } else if (result == PamResult.Error && GlobalStates.screenLocked) { // if timeout or etc..
                tryFingerUnlock()
            }
        }
    }
}
