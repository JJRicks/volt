package com.jjricks.volt;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.CancellationException;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

/**
 * Restore work spread over a few threads (2.0.9): the files a restore unpacks are synced to storage while the next ones
 * are written, and staged rides are checked or matched to their scooters side by side. {@link #await} returns only when
 * every task has finished, so a caller's guarantee ("every staged file is on storage before the stage is ready") holds
 * as before; the first failure is thrown after all tasks have stopped, so nothing still runs on a folder being removed.
 */
final class RestoreWorkers implements AutoCloseable {
    /** Threads for one restore's work: enough for a phone's storage queue and cores, few enough to leave the screen smooth. */
    static int threads() { return Math.max(1, Math.min(4, Runtime.getRuntime().availableProcessors() - 1)); }

    private final ExecutorService pool;
    private final List<Future<?>> pending = new ArrayList<>();

    RestoreWorkers() { pool = Executors.newFixedThreadPool(threads()); }

    /** Syncs this closed file's bytes to storage, beside the caller's work. */
    void sync(File file) {
        pending.add(pool.submit(() -> { try (FileOutputStream out = new FileOutputStream(file, true)) { out.getFD().sync(); } return null; }));
    }

    /** Runs a task beside the others; its result comes back from {@link #results}, in the order given. */
    <T> Future<T> run(Callable<T> task) { Future<T> future = pool.submit(task); pending.add(future); return future; }

    /** Waits for every task; throws the first failure (an IOException as it is) once none is still running. */
    void await() throws IOException {
        Throwable first = null;
        for (Future<?> future : pending) {
            try { future.get(); }
            catch (CancellationException cancelled) { /* Left out after the first failure. */ }
            catch (ExecutionException failed) { if (first == null) { first = failed.getCause(); cancelWaiting(); } }
            catch (InterruptedException interrupted) { Thread.currentThread().interrupt(); if (first == null) { first = interrupted; cancelWaiting(); } }
        }
        pending.clear();
        if (first instanceof IOException) throw (IOException) first;
        if (first instanceof RuntimeException) throw (RuntimeException) first;
        if (first instanceof Error) throw (Error) first;
        if (first != null) throw new IOException(first);
    }

    /** After a failure, tasks not started yet never start; running ones finish (await still waits for them). */
    private void cancelWaiting() { for (Future<?> future : pending) future.cancel(false); }

    /** The tasks' results in the order they were given, once all have finished (see {@link #await}). */
    static <T> List<T> results(List<Future<T>> futures) throws IOException {
        List<T> result = new ArrayList<>();
        for (Future<T> future : futures) {
            try { result.add(future.get()); }
            catch (ExecutionException failed) { throw failed.getCause() instanceof IOException ? (IOException) failed.getCause() : new IOException(failed.getCause()); }
            catch (InterruptedException interrupted) { Thread.currentThread().interrupt(); throw new IOException(interrupted); }
        }
        return result;
    }

    /** Stops taking work and waits for what is running (after a failure: before its folder is removed). */
    @Override public void close() {
        cancelWaiting();
        pool.shutdown();
        boolean interrupted = false;
        while (true) {
            try { if (pool.awaitTermination(1, TimeUnit.MINUTES)) break; }
            catch (InterruptedException e) { interrupted = true; }
        }
        if (interrupted) Thread.currentThread().interrupt();
    }
}
