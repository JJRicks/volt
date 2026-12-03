package android.os;

/** Posts run at once on the posting thread (the history's worker): the driver waits for each callback. */
public final class Handler {
    public Handler(Looper looper) { }
    public boolean post(Runnable r) { r.run(); return true; }
}
