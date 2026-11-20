package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;

public final class ExtractCamelIdle {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityIdle.part = Class.forName("fyk");
        ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null);
        ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        Class<?> type = Class.forName("fuu"), entityType = Class.forName("cgv"), stateType = Class.forName("bsm");
        JsonArray samples = new JsonArray(); JsonObject profiles = new JsonObject();
        for (boolean sitting : new boolean[]{false, true}) for (boolean baby : new boolean[]{false, true})
            for (float pitch : new float[]{-25, 0, 45}) for (float seconds : new float[]{0, .25f, 1, 5}) {
                String name = "camel_sitting_" + sitting + "_baby_" + baby + "_pitch_" + (int)pitch;
                Object root = ExtractEntityIdle.root("camel");
                Object model = type.getConstructor(ExtractEntityIdle.part).newInstance(root);
                type.getField("e").setBoolean(model, baby);
                Object entity = ExtractEntityLocomotion.entity(entityType, "camel", seconds, false);
                entityType.getMethod("a", long.class).invoke(entity, sitting ? -1234L : 1234L);
                if ((Boolean)entityType.getMethod("gn").invoke(entity) != sitting) throw new IllegalStateException("Camel pose input mismatch");
                stateType.getMethod("a", int.class).invoke(ExtractEntityLocomotion.field(entityType, "cl").get(entity), 0);
                if (sitting) stateType.getMethod("a", int.class).invoke(ExtractEntityLocomotion.field(entityType, "cj").get(entity), -64);
                ExtractEntityLocomotion.method(type, 4).invoke(model, entity, 0f, 0f, seconds * 20 - (int)(seconds * 20));
                ExtractEntityLocomotion.method(type, 6).invoke(model, entity, 0f, 0f, seconds * 20, 0f, pitch);
                JsonObject profile = new JsonObject(); profile.addProperty("sitting", sitting); profile.addProperty("baby", baby);
                profile.addProperty("pitch", pitch); profile.addProperty("last_pose_tick", sitting ? -1234 : 1234);
                profiles.add(name, profile);
                JsonObject sample = new JsonObject(), parts = new JsonObject(); sample.addProperty("profile", name); sample.addProperty("seconds", seconds);
                ExtractEntityIdle.capture(root, "", parts); sample.add("parts", parts); samples.add(sample);
            }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1"); result.add("profiles", profiles); result.add("samples", samples);
        System.out.println("STRUCTURA_CAMEL_IDLE=" + result);
    }
}
