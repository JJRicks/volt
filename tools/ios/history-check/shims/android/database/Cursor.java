package android.database;

/** The Cursor methods TelemetryHistory uses. */
public interface Cursor extends AutoCloseable {
    boolean moveToFirst();
    boolean moveToNext();
    long getLong(int column);
    int getInt(int column);
    double getDouble(int column);
    String getString(int column);
    boolean isNull(int column);
    @Override void close();
}
