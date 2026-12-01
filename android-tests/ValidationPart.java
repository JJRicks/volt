package com.jjricks.volt.tests;

import android.app.Activity;
import android.app.Instrumentation;
import android.app.UiAutomation;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Bundle;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;

import java.util.function.Supplier;

/**
 * A validation that runs inside {@link PartsValidation} (selected with {@code -e part <its class name>}) instead of
 * having its own {@code <instrumentation>} element.
 *
 * <p><b>Why.</b> Android 16 (API 36) refuses to install a test APK whose manifest has more than 100
 * {@code <instrumentation>} elements ("The number of child instrumentation elements exceeded the max allowed in
 * manifest"), whatever the test APK's targetSdkVersion: the 101st validation stopped every emulator step at install.
 * tests/validation-manifest-test.py keeps the manifest under the cap.
 *
 * <p><b>How.</b> A part keeps its code as it was: it extends this class instead of ValidationInstrumentation, and the
 * Instrumentation calls it makes (getTargetContext, waitForIdleSync, runOnMainSync, finish and so on) go to the one
 * PartsValidation instance Android started, so the part runs exactly as it did as its own instrumentation: the same
 * process, the same bounded idle wait and endless-motion hold, the same result bundle. A part can't override
 * Instrumentation's callbacks (callActivityOnCreate, onException...): a validation that needs that keeps its own
 * element.
 */
abstract class ValidationPart {
    private ValidationInstrumentation host;

    final void attach(ValidationInstrumentation runner) {
        host = runner;
    }

    /** The PartsValidation instance this part runs in, for helpers that take an Instrumentation. */
    final Instrumentation runner() {
        return host;
    }

    public abstract void onCreate(Bundle arguments);

    public void onStart() {
    }

    // Instrumentation, as the parts call it.
    public Context getContext() { return host.getContext(); }
    public Context getTargetContext() { return host.getTargetContext(); }
    public void start() { host.start(); }
    public void finish(int resultCode, Bundle results) { host.finish(resultCode, results); }
    public void sendStatus(int resultCode, Bundle results) { host.sendStatus(resultCode, results); }
    public void waitForIdleSync() { host.waitForIdleSync(); }
    public void runOnMainSync(Runnable runner) { host.runOnMainSync(runner); }
    public Activity startActivitySync(Intent intent) { return host.startActivitySync(intent); }
    public Activity startActivitySync(Intent intent, Bundle options) { return host.startActivitySync(intent, options); }
    public UiAutomation getUiAutomation() { return host.getUiAutomation(); }
    public UiAutomation getUiAutomation(int flags) { return host.getUiAutomation(flags); }
    public Instrumentation.ActivityMonitor addMonitor(String cls, Instrumentation.ActivityResult result, boolean block) {
        return host.addMonitor(cls, result, block);
    }
    public Instrumentation.ActivityMonitor addMonitor(IntentFilter filter, Instrumentation.ActivityResult result, boolean block) {
        return host.addMonitor(filter, result, block);
    }
    public void addMonitor(Instrumentation.ActivityMonitor monitor) { host.addMonitor(monitor); }
    public void removeMonitor(Instrumentation.ActivityMonitor monitor) { host.removeMonitor(monitor); }
    public Activity waitForMonitorWithTimeout(Instrumentation.ActivityMonitor monitor, long timeOut) {
        return host.waitForMonitorWithTimeout(monitor, timeOut);
    }
    public void sendPointerSync(MotionEvent event) { host.sendPointerSync(event); }
    public void sendKeySync(KeyEvent event) { host.sendKeySync(event); }
    public void sendKeyDownUpSync(int key) { host.sendKeyDownUpSync(key); }
    public void sendStringSync(String text) { host.sendStringSync(text); }
    public void setInTouchMode(boolean inTouch) { host.setInTouchMode(inTouch); }
    public void callActivityOnPause(Activity activity) { host.callActivityOnPause(activity); }
    public void callActivityOnResume(Activity activity) { host.callActivityOnResume(activity); }

    // ValidationInstrumentation's own helpers.
    protected final void discardShortRides() { host.discardShortRides(); }
    protected final void runEndlessMotion() { host.runEndlessMotion(); }
    protected final boolean endlessMotionHeld() { return host.endlessMotionHeld(); }
    protected final <E extends Exception> void keysThenTouchMode(Supplier<View> window, ValidationInstrumentation.KeyCheck<E> check) throws E {
        ValidationInstrumentation.keysThenTouchMode(host, window, check);
    }
}
