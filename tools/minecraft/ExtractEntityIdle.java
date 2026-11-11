package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;

public final class ExtractEntityIdle {
    static Class<?> part;
    static Map<?, ?> definitions;
    static Object memory;

    static Field field(Class<?> type, String name) throws Exception {
        for (Class<?> current = type; current != null; current = current.getSuperclass()) {
            try { Field f = current.getDeclaredField(name); f.setAccessible(true); return f; }
            catch (NoSuchFieldException ignored) {}
        }
        throw new NoSuchFieldException(name);
    }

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
            transform.add(field(part, name).getFloat(node));
        }
        out.add(path, transform);
        for (Map.Entry<?, ?> child : ((Map<?, ?>)field(part, "n").get(node)).entrySet()) {
            capture(child.getValue(), path.isEmpty() ? child.getKey().toString() : path + "/" + child.getKey(), out);
        }
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        part = Class.forName("fyk");
        definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true); memory = access.get(null);
        JsonArray samples = new JsonArray();
        String[][] cases = {{"blaze", "BLAZE", "fup"}, {"ghast", "GHAST", "fvo"}, {"cod", "COD", "fva"},
            {"salmon", "SALMON", "fwy"}, {"tadpole", "TADPOLE", "fxo"}, {"tropical_fish_small", "TROPICAL_FISH_SMALL", "fxq"},
            {"tropical_fish_large", "TROPICAL_FISH_LARGE", "fxr"}, {"pufferfish_small", "PUFFERFISH_SMALL", "fwt"},
            {"pufferfish_medium", "PUFFERFISH_MEDIUM", "fws"}, {"pufferfish_big", "PUFFERFISH_BIG", "fwr"},
            {"skeleton", "SKELETON", "humanoid"}, {"zombie", "ZOMBIE", "zombie"},
            {"fox_sleeping", "FOX", "fvm"}, {"fox_baby_sleeping", "FOX", "fvm"}};
        for (String[] entry : cases) for (float seconds : new float[]{0, 0.25f, 1, 5}) {
            boolean fox = entry[0].startsWith("fox_");
            boolean baby = entry[0].equals("fox_baby_sleeping");
            Object root = root(fox ? "fox" : entry[0]);
            if (fox) {
                ExtractEntityLocomotion.memory = memory;
                ExtractEntityLocomotion.allocate = memory.getClass().getMethod("allocateInstance", Class.class);
                Class<?> entityType = Class.forName("cfo"), type = Class.forName("fvm");
                Object entity = ExtractEntityLocomotion.entity(entityType, "fox", seconds, false);
                Method sleep = entityType.getDeclaredMethod("D", boolean.class); sleep.setAccessible(true); sleep.invoke(entity, true);
                Object model = type.getConstructor(part).newInstance(root);
                field(type, "e").setBoolean(model, baby);
                type.getMethod("a", entityType, float.class, float.class, float.class).invoke(model, entity, 0f, 0f, 0f);
                type.getMethod("a", entityType, float.class, float.class, float.class, float.class, float.class).invoke(model, entity, 0f, 0f, seconds * 20, 0f, 0f);
            } else if (entry[2].equals("humanoid") || entry[2].equals("zombie")) {
                Object left = part.getMethod("b", String.class).invoke(root, "left_arm");
                Object right = part.getMethod("b", String.class).invoke(root, "right_arm");
                Class<?> util = Class.forName("fuh");
                if (entry[2].equals("zombie")) util.getMethod("a", part, part, boolean.class, float.class, float.class).invoke(null, left, right, false, 0f, seconds * 20);
                else util.getMethod("a", part, part, float.class).invoke(null, right, left, seconds * 20);
            } else {
                Class<?> type = Class.forName(entry[2]);
                Object model = type.getConstructor(part).newInstance(root);
                Class<?> entityType = Class.forName(entry[0].equals("tadpole") ? "chb" : "cfh");
                Object entity = memory.getClass().getMethod("allocateInstance", Class.class).invoke(memory, entityType);
                field(Class.forName("bsr"), "aj").setBoolean(entity, true);
                type.getMethod("a", Class.forName("bsr"), float.class, float.class, float.class, float.class, float.class).invoke(model, entity, 0f, 0f, seconds * 20, 0f, 0f);
            }
            JsonObject sample = new JsonObject(), transforms = new JsonObject();
            sample.addProperty("layer", entry[1]); sample.addProperty("seconds", seconds);
            if (fox) { sample.addProperty("sleeping", true); sample.addProperty("baby", baby); }
            capture(root, "", transforms); sample.add("parts", transforms); samples.add(sample);
        }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1"); result.add("samples", samples);
        Class.forName("akt").getMethod("a", String.class).invoke(null, "STRUCTURA_ENTITY_IDLE=" + result);
    }
}
