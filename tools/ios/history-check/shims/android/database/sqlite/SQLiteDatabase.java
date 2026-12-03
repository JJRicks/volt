package android.database.sqlite;

import android.content.ContentValues;
import android.database.Cursor;

import java.io.File;
import java.sql.*;
import java.util.*;

/**
 * Android's SQLiteDatabase over the SQLite JDBC driver, for the methods TelemetryHistory calls. Arguments bind as
 * Android binds them: rawQuery's String[] as text; execSQL's Object[] by type (Long and Integer as integers, Double as a
 * real, String as text, null as NULL); ContentValues likewise. beginTransaction is BEGIN EXCLUSIVE, as Android's.
 */
public final class SQLiteDatabase {
    public static final int CONFLICT_REPLACE = 5, CONFLICT_IGNORE = 4;
    final Connection connection;
    private int depth;
    private boolean success;

    SQLiteDatabase(File file) {
        try {
            connection = DriverManager.getConnection("jdbc:sqlite:" + file.getPath());
            connection.setAutoCommit(true);
        } catch (SQLException e) { throw new SQLiteException(e); }
    }

    static void bind(PreparedStatement s, Object[] args) throws SQLException {
        if (args == null) return;
        for (int i = 0; i < args.length; i++) {
            Object a = args[i];
            if (a == null) s.setNull(i + 1, Types.NULL);
            else if (a instanceof Long || a instanceof Integer) s.setLong(i + 1, ((Number) a).longValue());
            else if (a instanceof Double || a instanceof Float) s.setDouble(i + 1, ((Number) a).doubleValue());
            else s.setString(i + 1, a.toString());
        }
    }

    public Cursor rawQuery(String sql, String[] args) {
        try (PreparedStatement s = connection.prepareStatement(sql)) {
            bind(s, args);
            List<Object[]> rows = new ArrayList<>();
            if (s.execute()) {
                try (ResultSet r = s.getResultSet()) {
                    int n = r.getMetaData().getColumnCount();
                    while (r.next()) {
                        Object[] row = new Object[n];
                        for (int c = 0; c < n; c++) row[c] = r.getObject(c + 1);
                        rows.add(row);
                    }
                }
            }
            return new Rows(rows);
        } catch (SQLException e) { throw new SQLiteException(e); }
    }

    public void execSQL(String sql) { execSQL(sql, null); }

    public void execSQL(String sql, Object[] args) {
        try (PreparedStatement s = connection.prepareStatement(sql)) {
            bind(s, args);
            s.execute();
        } catch (SQLException e) { throw new SQLiteException(e); }
    }

    private long insert(String verb, String table, ContentValues values) {
        StringBuilder columns = new StringBuilder(), marks = new StringBuilder();
        List<Object> args = new ArrayList<>();
        for (Map.Entry<String, Object> e : values.entries().entrySet()) {
            if (columns.length() > 0) { columns.append(','); marks.append(','); }
            columns.append(e.getKey());
            marks.append('?');
            args.add(e.getValue());
        }
        execSQL(verb + " INTO " + table + "(" + columns + ") VALUES(" + marks + ")", args.toArray());
        try (Cursor c = rawQuery("SELECT changes(), last_insert_rowid()", null)) {
            c.moveToFirst();
            return c.getLong(0) > 0 ? c.getLong(1) : -1;
        }
    }

    public long insertWithOnConflict(String table, String nullHack, ContentValues values, int conflict) {
        return insert(conflict == CONFLICT_REPLACE ? "INSERT OR REPLACE" : "INSERT OR IGNORE", table, values);
    }

    public long insertOrThrow(String table, String nullHack, ContentValues values) {
        long id = insert("INSERT", table, values);
        if (id < 0) throw new SQLiteException("insert failed");
        return id;
    }

    public int delete(String table, String where, String[] args) {
        execSQL("DELETE FROM " + table + (where == null ? "" : " WHERE " + where), args);
        try (Cursor c = rawQuery("SELECT changes()", null)) { c.moveToFirst(); return c.getInt(0); }
    }

    public void beginTransaction() {
        if (depth++ == 0) { success = false; execSQL("BEGIN EXCLUSIVE"); }
    }
    public void setTransactionSuccessful() { success = true; }
    public void endTransaction() {
        if (--depth == 0) execSQL(success ? "COMMIT" : "ROLLBACK");
    }

    public void disableWriteAheadLogging() { }

    /** setMaximumSize: max_page_count in whole pages, rounded up. */
    public long setMaximumSize(long numBytes) {
        long pageSize;
        try (Cursor c = rawQuery("PRAGMA page_size", null)) { c.moveToFirst(); pageSize = c.getLong(0); }
        long pages = numBytes / pageSize;
        if (numBytes % pageSize != 0) pages++;
        try (Cursor c = rawQuery("PRAGMA max_page_count = " + pages, null)) { c.moveToFirst(); return c.getLong(0) * pageSize; }
    }

    public int getVersion() {
        try (Cursor c = rawQuery("PRAGMA user_version", null)) { c.moveToFirst(); return c.getInt(0); }
    }
    public void setVersion(int version) { execSQL("PRAGMA user_version = " + version); }

    public void close() {
        try { connection.close(); } catch (SQLException e) { throw new SQLiteException(e); }
    }

    public static boolean deleteDatabase(File file) {
        boolean deleted = file.delete();
        for (String suffix : new String[] {"-journal", "-shm", "-wal"}) deleted |= new File(file.getPath() + suffix).delete();
        return deleted;
    }

    public static final class OpenParams {
        public static final class Builder {
            public Builder setJournalMode(String mode) { return this; }
            public Builder setSynchronousMode(String mode) { return this; }
            public OpenParams build() { return new OpenParams(); }
        }
    }

    /** A cursor over rows already read; getLong and getDouble read NULL as 0, as Android's. */
    static final class Rows implements Cursor {
        private final List<Object[]> rows;
        private int position = -1;
        Rows(List<Object[]> rows) { this.rows = rows; }
        public boolean moveToFirst() { position = 0; return !rows.isEmpty(); }
        public boolean moveToNext() { position++; return position < rows.size(); }
        private Object at(int c) { return rows.get(position)[c]; }
        public long getLong(int c) { Object v = at(c); return v == null ? 0 : v instanceof Number ? ((Number) v).longValue() : Long.parseLong(v.toString()); }
        public int getInt(int c) { return (int) getLong(c); }
        public double getDouble(int c) { Object v = at(c); return v == null ? 0 : v instanceof Number ? ((Number) v).doubleValue() : Double.parseDouble(v.toString()); }
        public String getString(int c) { Object v = at(c); return v == null ? null : v.toString(); }
        public boolean isNull(int c) { return at(c) == null; }
        public void close() { }
    }
}
