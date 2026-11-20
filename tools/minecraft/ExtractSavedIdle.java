package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;

public final class ExtractSavedIdle {
    record Profile(String name, boolean grounded, double speed, int anger, boolean carrying) {}

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityIdle.part = Class.forName("fyk");
        ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null);
        ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        Profile[] cases = {new Profile("bee_ground_calm", true, 0, 0, false), new Profile("bee_ground_moving", true, .1, 0, false),
            new Profile("bee_air_angry", false, 0, 100, false), new Profile("bee_ground_angry", true, 0, 100, false),
            new Profile("bee_ground_moving_angry", true, .1, 100, false), new Profile("enderman_carrying", false, 0, 0, true)};
        JsonArray samples = new JsonArray(); JsonObject profiles = new JsonObject();
        for (Profile profile : cases) for (float seconds : new float[]{0, .25f, 1, 5}) {
            String kind = profile.carrying() ? "enderman" : "bee";
            Class<?> type = Class.forName(profile.carrying() ? "fvi" : "fuo");
            Object root = ExtractEntityIdle.root(kind);
            Object model = type.getConstructor(ExtractEntityIdle.part).newInstance(root);
            type.getField("e").setBoolean(model, false);
            Class<?> entityType = Class.forName(profile.carrying() ? "cfh" : "cff");
            Object entity = ExtractEntityLocomotion.entity(entityType, kind, seconds, false);
            ExtractEntityLocomotion.field(Class.forName("bsr"), "aG").setBoolean(entity, profile.grounded());
            Object velocity = Class.forName("exc").getConstructor(double.class, double.class, double.class).newInstance(profile.speed(), 0d, 0d);
            ExtractEntityLocomotion.field(Class.forName("bsr"), "v").set(entity, velocity);
            if (profile.carrying()) type.getField("a").setBoolean(model, true);
            else {
                entityType.getMethod("a", int.class).invoke(entity, profile.anger());
                if ((Boolean)entityType.getMethod("ad_").invoke(entity) != (profile.anger() > 0)) throw new IllegalStateException("Bee anger input mismatch");
            }
            ExtractEntityLocomotion.method(type, 4).invoke(model, entity, 0f, 0f, seconds * 20 - (int)(seconds * 20));
            ExtractEntityLocomotion.method(type, 6).invoke(model, entity, 0f, 0f, seconds * 20, 0f, 0f);
            JsonObject inputs = new JsonObject(); inputs.addProperty("kind", kind); inputs.addProperty("grounded", profile.grounded());
            inputs.addProperty("speed", profile.speed()); inputs.addProperty("anger", profile.anger()); inputs.addProperty("carrying", profile.carrying());
            inputs.addProperty("model", type.getName()); inputs.addProperty("entity", entityType.getName()); profiles.add(profile.name(), inputs);
            JsonObject sample = new JsonObject(), parts = new JsonObject(); sample.addProperty("profile", profile.name()); sample.addProperty("seconds", seconds);
            ExtractEntityIdle.capture(root, "", parts); sample.add("parts", parts); samples.add(sample);
        }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1"); result.add("profiles", profiles); result.add("samples", samples);
        System.out.println("STRUCTURA_SAVED_IDLE=" + result);
    }
}
