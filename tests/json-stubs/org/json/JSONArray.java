// Test-only stand-in for Android's org.json (see JSONException.java).
package org.json;

import java.lang.reflect.Array;
import java.util.*;

public class JSONArray {
    private final List<Object> values;

    public JSONArray() { values = new ArrayList<Object>(); }

    public JSONArray(Collection copyFrom) {
        this();
        if (copyFrom != null) for (Iterator it = copyFrom.iterator(); it.hasNext();) put(JSONObject.wrap(it.next()));
    }

    public JSONArray(JSONTokener readFrom) throws JSONException {
        Object object = readFrom.nextValue();
        if (object instanceof JSONArray) values = ((JSONArray) object).values;
        else throw JSON.typeMismatch(object, "JSONArray");
    }

    public JSONArray(String json) throws JSONException { this(new JSONTokener(json)); }

    public JSONArray(Object array) throws JSONException {
        if (!array.getClass().isArray()) throw new JSONException("Not a primitive array: " + array.getClass());
        final int length = Array.getLength(array);
        values = new ArrayList<Object>(length);
        for (int i = 0; i < length; ++i) put(JSONObject.wrap(Array.get(array, i)));
    }

    public int length() { return values.size(); }

    public JSONArray put(boolean value) { values.add(value); return this; }
    public JSONArray put(double value) throws JSONException { values.add(JSON.checkDouble(value)); return this; }
    public JSONArray put(int value) { values.add(value); return this; }
    public JSONArray put(long value) { values.add(value); return this; }
    public JSONArray put(Object value) { values.add(value); return this; }

    public boolean isNull(int index) { Object value = opt(index); return value == null || value == JSONObject.NULL; }

    public Object get(int index) throws JSONException {
        try {
            Object value = values.get(index);
            if (value == null) throw new JSONException("Value at " + index + " is null.");
            return value;
        } catch (IndexOutOfBoundsException e) {
            throw new JSONException("Index " + index + " out of range [0.." + values.size() + ")");
        }
    }
    public Object opt(int index) { if (index < 0 || index >= values.size()) return null; return values.get(index); }

    public boolean getBoolean(int index) throws JSONException {
        Object object = get(index); Boolean result = JSON.toBoolean(object);
        if (result == null) throw JSON.typeMismatch(index, object, "boolean");
        return result;
    }
    public double getDouble(int index) throws JSONException {
        Object object = get(index); Double result = JSON.toDouble(object);
        if (result == null) throw JSON.typeMismatch(index, object, "double");
        return result;
    }
    public int getInt(int index) throws JSONException {
        Object object = get(index); Integer result = JSON.toInteger(object);
        if (result == null) throw JSON.typeMismatch(index, object, "int");
        return result;
    }
    public long getLong(int index) throws JSONException {
        Object object = get(index); Long result = JSON.toLong(object);
        if (result == null) throw JSON.typeMismatch(index, object, "long");
        return result;
    }
    public String getString(int index) throws JSONException {
        Object object = get(index); String result = JSON.toString(object);
        if (result == null) throw JSON.typeMismatch(index, object, "String");
        return result;
    }
    public String optString(int index) { return optString(index, ""); }
    public String optString(int index, String fallback) { String result = JSON.toString(opt(index)); return result != null ? result : fallback; }
    public JSONArray getJSONArray(int index) throws JSONException {
        Object object = get(index);
        if (object instanceof JSONArray) return (JSONArray) object;
        throw JSON.typeMismatch(index, object, "JSONArray");
    }
    public JSONObject getJSONObject(int index) throws JSONException {
        Object object = get(index);
        if (object instanceof JSONObject) return (JSONObject) object;
        throw JSON.typeMismatch(index, object, "JSONObject");
    }
    public JSONObject optJSONObject(int index) { Object object = opt(index); return object instanceof JSONObject ? (JSONObject) object : null; }

    @Override public String toString() {
        try { JSONStringer stringer = new JSONStringer(); writeTo(stringer); return stringer.toString(); }
        catch (JSONException e) { return null; }
    }
    public String toString(int indentSpaces) throws JSONException {
        JSONStringer stringer = new JSONStringer(indentSpaces); writeTo(stringer); return stringer.toString();
    }
    void writeTo(JSONStringer stringer) throws JSONException {
        stringer.array();
        for (Object value : values) stringer.value(value);
        stringer.endArray();
    }
}
