package dev.structura.tools;

import com.google.gson.*;
import java.lang.reflect.*;
import java.util.*;

public final class ExtractSpawnerPose {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> base = Class.forName("bsr"), dimensions = Class.forName("bsu"), pose = Class.forName("fbi"), types = Class.forName("bsx");
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        Object memory = access.get(null);
        Method allocate = memory.getClass().getMethod("allocateInstance", Class.class);
        Object entity = allocate.invoke(memory, Class.forName("ckw"));
        Field bounds = base.getDeclaredField("bd"); bounds.setAccessible(true);
        Method render = Class.forName("ghp").getMethod("a", float.class, pose, Class.forName("gez"), int.class, base, Class.forName("gkh"), double.class, double.class);
        Method scale = dimensions.getMethod("a", float.class);
        JsonObject profiles = new JsonObject(); JsonArray samples = new JsonArray();
        for (String kind : new String[]{"zombie", "sheep", "chicken", "cow", "spider", "ghast", "enderman"}) {
            Object type = ((Optional<?>)types.getMethod("a", String.class).invoke(null, "minecraft:" + kind)).orElseThrow();
            Object adult = types.getMethod("n").invoke(type);
            for (boolean baby : new boolean[]{false, true}) {
                if (baby && !Set.of("zombie", "sheep", "chicken", "cow").contains(kind)) continue;
                Object size = baby ? scale.invoke(adult, 0.5f) : adult;
                bounds.set(entity, size);
                String key = kind + (baby ? "-baby" : "-adult");
                JsonObject profile = new JsonObject();
                profile.addProperty("kind", kind); profile.addProperty("baby", baby);
                profile.addProperty("width", (Float)base.getMethod("dj").invoke(entity));
                profile.addProperty("height", (Float)base.getMethod("dk").invoke(entity));
                profiles.add(key, profile);
                Object stack = pose.getConstructor().newInstance();
                try {
                    render.invoke(null, 0f, stack, null, 0, entity, null, 0d, 0d);
                    throw new IllegalStateException("Expected the dispatcher boundary");
                } catch (InvocationTargetException error) {
                    Throwable cause = error.getCause();
                    if (!(cause instanceof NullPointerException) || !cause.getStackTrace()[0].getClassName().equals("ghp")) throw error;
                }
                Object last = pose.getMethod("c").invoke(stack);
                Object matrix = last.getClass().getMethod("a").invoke(last);
                float[] values = (float[])matrix.getClass().getMethod("get", float[].class).invoke(matrix, new float[16]);
                JsonArray transform = new JsonArray(); for (float value : values) transform.add(value);
                JsonObject sample = new JsonObject(); sample.addProperty("profile", key); sample.add("matrix", transform); samples.add(sample);
            }
        }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1");
        result.add("profiles", profiles); result.add("samples", samples);
        System.out.println("STRUCTURA_SPAWNER_POSE=" + result);
    }
}
