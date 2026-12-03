package android.content;

import java.io.File;

/** A JVM stand-in: only what TelemetryHistory asks of a Context (its databases folder). */
public class Context {
    private final File databases;
    public Context(File databases) { this.databases = databases; }
    public Context getApplicationContext() { return this; }
    public File getDatabasePath(String name) { return new File(databases, name); }
}
