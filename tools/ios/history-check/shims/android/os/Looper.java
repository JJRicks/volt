package android.os;

/** One "main" looper; no thread ever is it, so the off-main checks pass on the worker and the driver alike. */
public final class Looper {
    private static final Looper MAIN = new Looper();
    public static Looper getMainLooper() { return MAIN; }
    public static Looper myLooper() { return null; }
}
