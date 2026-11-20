package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;

public final class ExtractHumanoidIdle {
    static JsonObject selected(Object root, boolean witch) throws Exception {
        JsonObject all = new JsonObject(), result = new JsonObject();
        ExtractEntityIdle.capture(root, "", all);
        for (String name : witch ? new String[]{"head/nose"} : new String[]{"head/left_ear", "head/right_ear"})
            result.add(name, all.get(name));
        return result;
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityIdle.part = Class.forName("fyk");
        ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null);
        ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        JsonObject rest = new JsonObject();
        JsonArray samples = new JsonArray();
        for (String kind : new String[]{"piglin", "piglin_brute", "zombified_piglin", "witch"}) {
            boolean witch = kind.equals("witch");
            Class<?> type = Class.forName(witch ? "fxz" : "fwo");
            Method setup = type.getMethod("a", Class.forName(witch ? "bsr" : "btp"), float.class, float.class, float.class, float.class, float.class);
            for (boolean holding : witch ? new boolean[]{false, true} : new boolean[]{false}) {
                for (boolean walk : new boolean[]{false, true}) for (float seconds : new float[]{0f, .025f, .05f, .137f, .25f, 1f, 5f}) {
                    Object root = ExtractEntityIdle.root(kind);
                    rest.add(kind, selected(root, witch));
                    Object model = type.getConstructor(ExtractEntityIdle.part).newInstance(root);
                    Object entity = ExtractEntityLocomotion.entity(Class.forName("cky"), kind, seconds, walk);
                    Class.forName("bsr").getMethod("e", int.class).invoke(entity, 5);
                    if (witch) type.getMethod("b", boolean.class).invoke(model, holding);
                    setup.invoke(model, entity, walk ? seconds * 20 : 0f, walk ? 1f : 0f, seconds * 20, 0f, 0f);
                    JsonObject sample = new JsonObject();
                    sample.addProperty("kind", kind);
                    sample.addProperty("seconds", seconds);
                    sample.addProperty("holding", holding);
                    sample.addProperty("walk", walk);
                    sample.add("parts", selected(root, witch));
                    samples.add(sample);
                }
            }
        }
        JsonObject result = new JsonObject();
        result.addProperty("version", "1.21.1");
        result.addProperty("witch_runtime_id", 5);
        result.add("rest", rest);
        result.add("samples", samples);
        System.out.println("STRUCTURA_HUMANOID_IDLE=" + result);
    }
}
