package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;

public final class ExtractIdleFamilies {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityIdle.part = Class.forName("fyk");
        ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null);
        ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        JsonArray samples = new JsonArray();
        JsonObject profiles = new JsonObject();
        String[][] families = {{"silverfish", "fxe"}, {"endermite", "fvj"}, {"strider", "fxn"}, {"wither", "fya"},
            {"allay", "fug"}, {"vex", "fxt"}, {"bee", "fuo"}, {"warden", "fxw"}, {"breeze", "fut"}, {"phantom", "fwl"},
            {"enderman", "fvi"}, {"camel", "fuu"}};
        for (String[] family : families) for (float seconds : new float[]{0, .25f, 1, 5}) {
            String kind = family[0]; Class<?> type = Class.forName(family[1]);
            Object root = ExtractEntityIdle.root(kind);
            Object model = type.getConstructor(ExtractEntityIdle.part).newInstance(root);
            type.getField("e").setBoolean(model, false);
            JsonObject profile = new JsonObject(); profile.addProperty("model", family[1]);
            if (kind.equals("camel")) {
                Object animation = Class.forName("fhj").getField("f").get(null);
                if ((Float)Class.forName("fhd").getMethod("a").invoke(animation) != 4f
                    || (Boolean)Class.forName("fhd").getMethod("b").invoke(animation))
                    throw new IllegalStateException("Unexpected Camel idle definition");
                Class<?> vector = Class.forName("org.joml.Vector3f");
                Class.forName("fhf").getMethod("a", Class.forName("fvt"), Class.forName("fhd"), long.class, float.class, vector)
                    .invoke(null, model, animation, (long)(seconds * 1000), 1f, vector.getConstructor().newInstance());
                profile.addProperty("entry", "KeyframeAnimations.animate");
                profile.addProperty("definition", "fhj.f");
            } else {
                Method setup = ExtractEntityLocomotion.method(type, 6);
                Method prepare = ExtractEntityLocomotion.method(type, 4);
                Class<?> entityType = setup.getParameterTypes()[0], preparedType = prepare.getParameterTypes()[0];
                if (entityType.isAssignableFrom(preparedType) && !Modifier.isAbstract(preparedType.getModifiers())) entityType = preparedType;
                if (Modifier.isAbstract(entityType.getModifiers())) entityType = Class.forName("cfh");
                Object entity = ExtractEntityLocomotion.entity(entityType, kind, seconds, false);
                prepare.invoke(model, entity, 0f, 0f, seconds * 20 - (int)(seconds * 20));
                setup.invoke(model, entity, 0f, 0f, seconds * 20, 0f, 0f);
                profile.addProperty("entry", "prepareMobModel and full setupAnim");
                profile.addProperty("entity", entityType.getName());
                profile.addProperty("setup_entity", setup.getParameterTypes()[0].getName());
                profile.addProperty("prepare_entity", preparedType.getName());
            }
            profiles.add(kind, profile);
            JsonObject sample = new JsonObject(), parts = new JsonObject();
            sample.addProperty("kind", kind); sample.addProperty("seconds", seconds);
            ExtractEntityIdle.capture(root, "", parts); sample.add("parts", parts); samples.add(sample);
        }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1");
        result.add("profiles", profiles); result.add("samples", samples);
        System.out.println("STRUCTURA_IDLE_FAMILIES=" + result);
    }
}
