package android.database.sqlite;

import android.content.Context;

import java.io.File;

/** SQLiteOpenHelper's open sequence: open, onConfigure, then onCreate (version 0) or onUpgrade, in a transaction. */
public abstract class SQLiteOpenHelper {
    private final File file;
    private final int version;
    private SQLiteDatabase db;

    public SQLiteOpenHelper(Context context, String name, Object factory, int version) {
        file = context.getDatabasePath(name);
        this.version = version;
    }
    public void setWriteAheadLoggingEnabled(boolean enabled) { }
    public void setOpenParams(SQLiteDatabase.OpenParams params) { }

    public synchronized SQLiteDatabase getWritableDatabase() {
        if (db != null) return db;
        file.getParentFile().mkdirs();
        SQLiteDatabase opened = new SQLiteDatabase(file);
        try {
            onConfigure(opened);
            int current = opened.getVersion();
            if (current != version) {
                opened.beginTransaction();
                try {
                    if (current == 0) onCreate(opened); else onUpgrade(opened, current, version);
                    opened.setVersion(version);
                    opened.setTransactionSuccessful();
                } finally { opened.endTransaction(); }
            }
        } catch (RuntimeException e) { opened.close(); throw e; }
        db = opened;
        return db;
    }
    public SQLiteDatabase getReadableDatabase() { return getWritableDatabase(); }
    public synchronized void close() { if (db != null) { db.close(); db = null; } }

    public void onConfigure(SQLiteDatabase db) { }
    public abstract void onCreate(SQLiteDatabase db);
    public abstract void onUpgrade(SQLiteDatabase db, int oldVersion, int newVersion);
}
