// Test-only stand-in for Android's org.json (AOSP libcore, Apache 2.0 behaviour), so the real DashboardConfig runs in the
// Java tests and the iPhone parity exporter (tests/ParityExportDashboard.java). Never packaged in the app: Android's own
// org.json is the one the app uses. tests/ParityExportDashboard.java checks this copy writes the Android-written fixture
// tests/fixtures/legacy/dashboards-v1.json byte for byte.
package org.json;

public class JSONException extends Exception {
    public JSONException(String s) { super(s); }
}
