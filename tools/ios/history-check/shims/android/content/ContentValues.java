package android.content;

import java.util.LinkedHashMap;
import java.util.Map;

/** A JVM stand-in for ContentValues: column name to a Long, Integer, Double or String. */
public final class ContentValues {
    final LinkedHashMap<String, Object> values = new LinkedHashMap<>();
    public void put(String key, String value) { values.put(key, value); }
    public void put(String key, Long value) { values.put(key, value); }
    public void put(String key, Integer value) { values.put(key, value); }
    public void put(String key, Double value) { values.put(key, value); }
    public Map<String, Object> entries() { return values; }
}
