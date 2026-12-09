package com.jjricks.volt;

import java.io.IOException;
import java.io.Reader;

/**
 * A buffered Reader for one thread (2.0.9's restore speed-ups): BufferedReader takes a lock on every read(), and the
 * restore's checks read a whole backup one character at a time, so the lock was most of their time. The characters are
 * exactly the wrapped reader's.
 */
final class PlainReader extends Reader {
    private final Reader in;
    private final char[] buffer = new char[65536];
    private int position, length;

    PlainReader(Reader in) { this.in = in; }

    @Override public int read() throws IOException {
        if (position == length && !fill()) return -1;
        return buffer[position++];
    }

    @Override public int read(char[] target, int offset, int count) throws IOException {
        if (count == 0) return 0;
        if (position == length && !fill()) return -1;
        int n = Math.min(count, length - position);
        System.arraycopy(buffer, position, target, offset, n);
        position += n;
        return n;
    }

    /** False at the end of the input. A reader that returns no characters without ending is read again. */
    private boolean fill() throws IOException {
        int n;
        do n = in.read(buffer, 0, buffer.length); while (n == 0);
        position = 0; length = Math.max(0, n);
        return n > 0;
    }

    @Override public void close() throws IOException { in.close(); }
}
