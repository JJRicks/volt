// Test-only Android/Shizuku API surface; never packaged in the app.
package android.content;
public interface SharedPreferences {
    boolean getBoolean(String key, boolean fallback);
    String getString(String key, String fallback);
    Editor edit();
    interface Editor {
        Editor putBoolean(String key, boolean value);
        Editor putString(String key, String value);
        Editor remove(String key);
        Editor clear();
        boolean commit();
        // DashboardConfig's (tests/ParityExportDashboard.java): defaults, so the stubs that implement only the above stay as they are.
        default Editor putInt(String key, int value) { throw new UnsupportedOperationException(); }
        default Editor putLong(String key, long value) { throw new UnsupportedOperationException(); }
        default Editor putFloat(String key, float value) { throw new UnsupportedOperationException(); }
        default Editor putStringSet(String key, java.util.Set<String> value) { throw new UnsupportedOperationException(); }
        default void apply() { commit(); }
    }
    // DashboardConfig's (tests/ParityExportDashboard.java), as defaults for the same reason.
    default int getInt(String key, int fallback) { throw new UnsupportedOperationException(); }
    default boolean contains(String key) { throw new UnsupportedOperationException(); }
    default java.util.Map<String, ?> getAll() { throw new UnsupportedOperationException(); }
}
