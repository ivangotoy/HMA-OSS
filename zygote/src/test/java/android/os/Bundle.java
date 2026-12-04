package android.os;

import java.util.HashMap;
import java.util.Map;

/**
 * Test-only stand-in for android.os.Bundle (the android.jar class is a no-op stub in local unit
 * tests). Typed getters return null for a value of another type, as the platform's do.
 */
public final class Bundle {
    private final Map<String, Object> map = new HashMap<>();

    public Bundle() {}

    public void putString(String key, String value) { map.put(key, value); }

    public void putStringArray(String key, String[] value) { map.put(key, value); }

    public void putInt(String key, int value) { map.put(key, value); }

    public boolean containsKey(String key) { return map.containsKey(key); }

    public String getString(String key) {
        Object value = map.get(key);
        return value instanceof String ? (String) value : null;
    }

    public String[] getStringArray(String key) {
        Object value = map.get(key);
        return value instanceof String[] ? (String[]) value : null;
    }
}
