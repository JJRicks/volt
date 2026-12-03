package android.database.sqlite;

public class SQLiteException extends RuntimeException {
    public SQLiteException(String message) { super(message); }
    public SQLiteException(Throwable cause) { super(cause); }
}
