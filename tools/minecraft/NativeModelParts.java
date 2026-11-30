package dev.structura.tools;

import java.util.*;
import com.google.gson.*;

public final class NativeModelParts {
    static Class<?> part;
    static Map<?, ?> definitions;

    static Object root(String layer) throws Exception {
        for (Map.Entry<?, ?> entry : definitions.entrySet()) {
            if (entry.getKey().toString().equals("minecraft:" + layer + "#main")) {
                return entry.getValue().getClass().getMethod("a").invoke(entry.getValue());
            }
        }
        throw new IllegalArgumentException(layer);
    }

    static void capture(Object node, String path, JsonObject out) throws Exception {
        JsonArray transform = new JsonArray();
        for (String name : new String[]{"b", "c", "d", "e", "f", "g", "h", "i", "j"}) {
            transform.add(NativePoseEntity.field(part, name).getFloat(node));
        }
        out.add(path, transform);
        for (Map.Entry<?, ?> child : ((Map<?, ?>)NativePoseEntity.field(part, "n").get(node)).entrySet()) {
            capture(child.getValue(), path.isEmpty() ? child.getKey().toString() : path + "/" + child.getKey(), out);
        }
    }
}
