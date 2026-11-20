package dev.structura.tools;

import com.google.gson.*;
import java.lang.reflect.*;
import java.lang.invoke.MethodHandles;
import java.nio.file.*;
import java.util.*;

public final class ExtractEntityLocomotion {
    static Object memory;
    static Method allocate;

    static Field field(Class<?> type, String name) throws Exception {
        for (Class<?> current = type; current != null; current = current.getSuperclass()) {
            try { Field value = current.getDeclaredField(name); value.setAccessible(true); return value; }
            catch (NoSuchFieldException ignored) {}
        }
        throw new NoSuchFieldException(name);
    }
    static Object entity(Class<?> type, String kind, float seconds, boolean walk) throws Exception {
        return entity(type, kind, seconds, walk, type);
    }
    static Object entity(Class<?> type, String kind, float seconds, boolean walk, Class<?> definitions) throws Exception {
        Object entity = allocate.invoke(memory, type);
        field(Class.forName("bsr"), "r").set(entity, allocate.invoke(memory, Class.forName("aqu")));
        Object emptyStack = null;
        for (Field value : Class.forName("cuq").getFields()) {
            if (Modifier.isStatic(value.getModifiers()) && value.getType() == Class.forName("cuq")) { emptyStack = value.get(null); break; }
        }
        for (Class<?> current = type; current != null; current = current.getSuperclass()) for (Field value : current.getDeclaredFields()) {
            if (Modifier.isStatic(value.getModifiers()) || value.getType().isPrimitive()) continue;
            value.setAccessible(true); Class<?> target = value.getType();
            if (target == float[].class) value.set(entity, new float[3]);
            else if (target.getName().equals("com.google.common.collect.ImmutableList")) value.set(entity, com.google.common.collect.ImmutableList.of());
            else if (target == Map.class) value.set(entity, new HashMap<>());
            else if (target.getName().equals("exc")) value.set(entity, target.getConstructor(double.class, double.class, double.class).newInstance(0d, 0d, 0d));
            else if (target.getName().equals("cuq")) value.set(entity, emptyStack);
            else if (target.getName().equals("jv")) value.set(entity, target.getMethod("a", int.class, Object.class).invoke(null, 4, emptyStack));
            else if (target.getName().equals("bsm")) value.set(entity, target.getConstructor().newInstance());
        }
        Class<?> builderType = Class.forName("aka$a"); Object builder = builderType.getConstructors()[0].newInstance(entity);
        Method add = builderType.getMethod("a", Class.forName("ajw"), Object.class);
        String[] keys = {"ap", "aP", "aQ", "aR", "aS", "aT", "at", "aU"};
        Object[] defaults = {(byte)0, 300, Optional.empty(), false, false, false, Class.forName("bua").getEnumConstants()[0], 0};
        for (int i = 0; i < keys.length; i++) add.invoke(builder, field(Class.forName("bsr"), keys[i]).get(null), defaults[i]);
        for (Class<?> current = definitions; current != null; current = current.getSuperclass()) {
            try {
                Method define = current.getDeclaredMethod("a", builderType); define.setAccessible(true);
                if (definitions == type) define.invoke(entity, builder);
                else {
                    try { MethodHandles.privateLookupIn(current, MethodHandles.lookup()).unreflectSpecial(define, current).bindTo(entity).invokeWithArguments(builder); }
                    catch (Throwable error) { throw new ReflectiveOperationException("Native base data definition failed", error); }
                }
                break;
            }
            catch (NoSuchMethodException ignored) {}
        }
        if (definitions != type) {
            Object[] values = (Object[])field(builderType, "b").get(builder);
            for (Class<?> current = type; current != null; current = current.getSuperclass()) for (Field key : current.getDeclaredFields()) {
                if (!Modifier.isStatic(key.getModifiers()) || key.getType() != Class.forName("ajw")) continue;
                key.setAccessible(true); Object accessor = key.get(null);
                int index = (Integer)key.getType().getMethod("a").invoke(accessor);
                if (values[index] != null) continue;
                Type target = ((ParameterizedType)key.getGenericType()).getActualTypeArguments()[0];
                if (target instanceof ParameterizedType parameter) target = parameter.getRawType();
                Object value = null;
                if (target == Byte.class) value = (byte)0;
                else if (target == Integer.class) value = 0;
                else if (target == Boolean.class) value = false;
                else if (target == Float.class) value = 0f;
                else if (target == Optional.class) value = Optional.empty();
                add.invoke(builder, accessor, value);
            }
        }
        field(Class.forName("bsr"), "ao").set(entity, builderType.getMethod("a").invoke(builder));
        field(Class.forName("bsr"), "ai").setInt(entity, (int)(seconds * 20));
        if (kind.equals("rabbit") && walk) {
            field(type, "cq").setInt(entity, 20); field(type, "cp").setInt(entity, (int)(seconds * 20) % 20);
        }
        return entity;
    }
    static Method method(Class<?> type, int count) {
        return Arrays.stream(type.getMethods()).filter(m -> m.getName().equals("a") && m.getParameterCount() == count && !m.isBridge()
            && !m.getParameterTypes()[0].isPrimitive() && m.getParameterTypes()[1] == float.class).findFirst().orElseThrow();
    }
    static void matrices(Object node, String name, Object stack, JsonObject out) throws Exception {
        Class<?> pose = stack.getClass(); pose.getMethod("a").invoke(stack);
        ExtractEntityAnimations.part.getMethod("a", pose).invoke(node, stack);
        Object last = pose.getMethod("c").invoke(stack);
        Object matrix = last.getClass().getMethod("a").invoke(last);
        float[] values = (float[])matrix.getClass().getMethod("get", float[].class).invoke(matrix, new float[16]);
        JsonArray result = new JsonArray(); for (float value : values) result.add(value);
        out.add(name.isEmpty() ? "root" : name, result);
        for (Map.Entry<?, ?> child : ((Map<?, ?>)field(ExtractEntityAnimations.part, "n").get(node)).entrySet())
            matrices(child.getValue(), child.getKey().toString(), stack, out);
        pose.getMethod("b").invoke(stack);
    }
    static JsonArray reactions() throws Exception {
        Object entity = entity(Class.forName("ckw"), "zombie", 0, false);
        Object renderer = allocate.invoke(memory, Class.forName("gnp"));
        Class<?> pose = Class.forName("fbi"), living = Class.forName("btn");
        Method setup = Class.forName("glk").getDeclaredMethod("a", living, pose, float.class, float.class, float.class, float.class);
        setup.setAccessible(true); JsonArray samples = new JsonArray();
        for (String mode : new String[]{"hurt", "death"}) for (int ticks : new int[]{0, 1, 4, 10, 14, 20}) {
            field(living, "aO").setInt(entity, mode.equals("hurt") ? ticks : 0);
            field(living, "aQ").setInt(entity, mode.equals("death") ? ticks : 0);
            Object stack = pose.getConstructor().newInstance(); setup.invoke(renderer, entity, stack, 0f, 180f, 0f, 1f);
            Object last = pose.getMethod("c").invoke(stack); Object matrix = last.getClass().getMethod("a").invoke(last);
            float[] values = (float[])matrix.getClass().getMethod("get", float[].class).invoke(matrix, new float[16]);
            JsonObject sample = new JsonObject(); sample.addProperty("clip", mode); sample.addProperty("ticks", ticks);
            JsonArray transform = new JsonArray(); for (float value : values) transform.add(value); sample.add("matrix", transform); samples.add(sample);
        }
        return samples;
    }
    public static void main(String[] args) throws Exception {
        ExtractEntityAnimations.classes = JsonParser.parseString(Files.readString(Path.of(args[0]))).getAsJsonObject();
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityAnimations.part = Class.forName("fyk");
        ExtractEntityAnimations.layers = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true); memory = access.get(null);
        allocate = memory.getClass().getMethod("allocateInstance", Class.class);
        String[][] profiles = {{"cow", "Cow"}, {"spider", "Spider"}, {"iron_golem", "IronGolem"}, {"cat", "Cat"}, {"ocelot", "Ocelot"},
            {"rabbit", "Rabbit"}, {"ravager", "Ravager"}, {"hoglin", "Hoglin"}, {"chicken", "Chicken"}, {"strider", "Strider"},
            {"turtle", "Turtle"}, {"silverfish", "Silverfish"}, {"endermite", "Endermite"}, {"phantom", "Phantom"}, {"wither", "WitherBoss"},
            {"bee", "Bee"}, {"vex", "Vex"}, {"allay", "Allay"}, {"horse", "Horse"}, {"warden", "Warden"}, {"breeze", "Breeze"}, {"enderman", "Enderman"}};
        JsonArray samples = new JsonArray();
        for (String[] profile : profiles) for (boolean walk : new boolean[]{false, true}) for (float seconds : new float[]{0, .137f, .51f, 1.37f}) {
            String kind = profile[0], owner = "model." + profile[1] + "Model";
            Object root = ExtractEntityAnimations.root(kind); Class<?> type = ExtractEntityAnimations.type(owner);
            Object model = type.getConstructor(ExtractEntityAnimations.part).newInstance(root); type.getField("e").setBoolean(model, false);
            Method setup = method(type, 6); Class<?> entityType = setup.getParameterTypes()[0];
            Method prepare = null;
            if (ExtractEntityAnimations.spec(owner).getAsJsonObject("methods").has("prepareMobModel#4")) prepare = method(type, 4);
            if (prepare != null && !Modifier.isAbstract(prepare.getParameterTypes()[0].getModifiers())) entityType = prepare.getParameterTypes()[0];
            if (kind.equals("horse")) entityType = Class.forName("chk");
            else if (kind.equals("hoglin")) entityType = Class.forName("clh");
            else if (Modifier.isAbstract(entityType.getModifiers())) entityType = Class.forName("cfh");
            Object entity = entity(entityType, kind, seconds, walk);
            float limb = walk ? seconds * 20 : 0, amount = walk ? 1 : 0;
            if (kind.equals("warden")) {
                Method idle = type.getDeclaredMethod("a", float.class); idle.setAccessible(true); idle.invoke(model, seconds * 20);
                if (walk) { Method movement = type.getDeclaredMethod("b", float.class, float.class); movement.setAccessible(true); movement.invoke(model, limb, amount); }
            } else {
                if (prepare != null) prepare.invoke(model, entity, limb, amount, seconds * 20 - (int)(seconds * 20));
                setup.invoke(model, entity, limb, amount, kind.equals("chicken") ? 0f : seconds * 20, 0f, 0f);
            }
            JsonObject sample = new JsonObject(), transforms = new JsonObject(), world = new JsonObject();
            sample.addProperty("kind", kind); sample.addProperty("clip", walk ? kind.equals("turtle") ? "swim" : "walk" : "idle");
            sample.addProperty("seconds", seconds); ExtractEntityAnimations.capture(root, "", transforms);
            matrices(root, "", Class.forName("fbi").getConstructor().newInstance(), world);
            sample.add("parts", transforms); sample.add("matrices", world); samples.add(sample);
        }
        JsonObject result = new JsonObject(); result.add("samples", samples); result.add("reactions", reactions());
        Class.forName("akt").getMethod("a", String.class).invoke(null, "STRUCTURA_LOCOMOTION=" + result);
    }
}
