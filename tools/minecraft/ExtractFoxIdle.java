package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;

public final class ExtractFoxIdle {
    static void visibility(Object part, String path, JsonObject output) throws Exception {
        output.addProperty(path, ExtractEntityIdle.field(part.getClass(), "k").getBoolean(part));
        for (Map.Entry<?, ?> child : ((Map<?, ?>)ExtractEntityIdle.field(part.getClass(), "n").get(part)).entrySet())
            visibility(child.getValue(), path.isEmpty() ? child.getKey().toString() : path + "/" + child.getKey(), output);
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityIdle.part = Class.forName("fyk");
        ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null);
        ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        Class<?> type = Class.forName("fvm"), entityType = Class.forName("cfo");
        JsonArray samples = new JsonArray(); JsonObject profiles = new JsonObject();
        for (int flags = 0; flags < 8; flags++) for (boolean baby : new boolean[]{false, true})
            for (float seconds : new float[]{0, .25f, 1, 5}) {
                boolean sitting = (flags & 1) != 0, sleeping = (flags & 2) != 0, crouching = (flags & 4) != 0;
                String name = "fox_flags_" + flags + "_baby_" + baby;
                Object root = ExtractEntityIdle.root("fox"), model = type.getConstructor(ExtractEntityIdle.part).newInstance(root);
                type.getField("e").setBoolean(model, baby);
                Object entity = ExtractEntityLocomotion.entity(entityType, "fox", seconds, false);
                entityType.getMethod("x", boolean.class).invoke(entity, sitting);
                entityType.getMethod("z", boolean.class).invoke(entity, crouching);
                Method sleep = entityType.getDeclaredMethod("D", boolean.class); sleep.setAccessible(true); sleep.invoke(entity, sleeping);
                if ((Boolean)entityType.getMethod("x").invoke(entity) != sitting
                    || (Boolean)entityType.getMethod("fH").invoke(entity) != sleeping
                    || (Boolean)entityType.getMethod("cb").invoke(entity) != crouching) throw new IllegalStateException("Fox flags mismatch");
                for (String field : new String[]{"cz", "cA"}) ExtractEntityLocomotion.field(entityType, field).setFloat(entity, crouching ? 3f : 0f);
                ExtractEntityLocomotion.method(type, 4).invoke(model, entity, 0f, 0f, seconds * 20 - (int)(seconds * 20));
                ExtractEntityLocomotion.method(type, 6).invoke(model, entity, 0f, 0f, seconds * 20, 0f, 0f);
                JsonObject profile = new JsonObject(); profile.addProperty("sitting", sitting); profile.addProperty("sleeping", sleeping);
                profile.addProperty("crouching", crouching); profile.addProperty("baby", baby); profiles.add(name, profile);
                JsonObject sample = new JsonObject(), parts = new JsonObject(), visible = new JsonObject();
                sample.addProperty("profile", name); sample.addProperty("seconds", seconds);
                ExtractEntityIdle.capture(root, "", parts); visibility(root, "", visible); sample.add("parts", parts); sample.add("visibility", visible); samples.add(sample);
            }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1"); result.add("profiles", profiles); result.add("samples", samples);
        System.out.println("STRUCTURA_FOX_IDLE=" + result);
    }
}
