package dev.structura.tools;

import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;
import com.google.gson.*;
import com.mojang.serialization.Codec;
import com.mojang.serialization.JsonOps;
import org.joml.Matrix4f;

public final class ExtractDeathRoots {
    record Profile(String kind, String renderer, boolean named, boolean sleeping, boolean rider, boolean baby, boolean sitting, int face) {}
    static void field(Object entity, Class<?> owner, String name, Object value) throws Exception { ExtractEntityLocomotion.field(owner, name).set(entity, value); }
    static Object item(Object entity, Class<?> owner, String key) throws Exception {
        Object data = ExtractEntityLocomotion.field(Class.forName("bsr"), "ao").get(entity);
        Method item = Class.forName("aka").getDeclaredMethod("b", Class.forName("ajw")); item.setAccessible(true);
        return item.invoke(data, ExtractEntityLocomotion.field(owner, key).get(null));
    }
    static void stored(Object entity, Class<?> owner, String key, Object value) throws Exception {
        Object entry = item(entity, owner, key); field(entry, entry.getClass(), "b", value);
    }
    static JsonArray numericInputs() throws Exception {
        JsonArray out = new JsonArray(); Class<?> tag = Class.forName("ub");
        String[][] inputs = {{"byte", "127"}, {"short", "-1"}, {"int", "65535"}, {"int", "65536"}, {"int", "65537"},
            {"long", "9007199254740993"}, {"long", "65536"}, {"float", "0.5"}, {"float", "-0.5"}, {"float", "NaN"},
            {"float", "Infinity"}, {"float", "-Infinity"}, {"double", "65537.75"}, {"double", "-65535.25"},
            {"double", "-2147483649"}, {"double", "NaN"}, {"double", "Infinity"}, {"double", "-Infinity"}, {"string", "12"}};
        for (String[] input : inputs) {
            Object data = tag.getConstructor().newInstance(); Class<?> valueType; Object value;
            switch (input[0]) {
                case "byte" -> { valueType = byte.class; value = Byte.valueOf(input[1]); }
                case "short" -> { valueType = short.class; value = Short.valueOf(input[1]); }
                case "int" -> { valueType = int.class; value = Integer.valueOf(input[1]); }
                case "long" -> { valueType = long.class; value = Long.valueOf(input[1]); }
                case "float" -> { valueType = float.class; value = Float.valueOf(input[1]); }
                case "double" -> { valueType = double.class; value = Double.valueOf(input[1]); }
                default -> { valueType = String.class; value = input[1]; }
            }
            tag.getMethod("a", String.class, valueType).invoke(data, "DeathTime", value);
            JsonObject sample = new JsonObject(); sample.addProperty("type", input[0]); sample.addProperty("value", input[1]);
            sample.addProperty("ticks", (Short)tag.getMethod("g", String.class).invoke(data, "DeathTime")); out.add(sample);
        }
        return out;
    }
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        Class<?> base = Class.forName("bsr"), living = Class.forName("btn"), pose = Class.forName("fbi");
        ExtractSpecialRoots.entityType = base; ExtractSpecialRoots.living = living; ExtractSpecialRoots.pose = pose; ExtractSpecialRoots.vertex = Class.forName("fbm");
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null); ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        JsonObject registry = JsonParser.parseString(Files.readString(Path.of(args[0]))).getAsJsonObject().getAsJsonObject("types");
        Object dimension;
        try (var stream = ExtractDeathRoots.class.getResourceAsStream("/data/minecraft/dimension_type/the_nether.json")) {
            if (stream == null) throw new IllegalStateException("Native dimension input missing");
            var json = JsonParser.parseReader(new java.io.InputStreamReader(stream, java.nio.charset.StandardCharsets.UTF_8));
            Codec<?> codec = (Codec<?>)Class.forName("dwy").getField("h").get(null);
            dimension = codec.parse(JsonOps.INSTANCE, json).getOrThrow();
        }
        Object holder = Class.forName("jm").getMethod("a", Object.class).invoke(null, dimension);
        List<Profile> profiles = new ArrayList<>();
        for (String id : new TreeSet<>(registry.keySet())) if (!id.endsWith("#slim")) {
            String kind = id.substring(10).replace("#wide", "");
            profiles.add(new Profile(kind, registry.getAsJsonObject(id).get("renderer").getAsString(), false, false, false, false, false, 0));
        }
        for (String kind : new String[]{"cow", "spider", "camel", "shulker"}) for (String mode : new String[]{"named", "sleep", "sleep_named_rider"})
            profiles.add(new Profile(kind, registry.getAsJsonObject("minecraft:" + kind).get("renderer").getAsString(), !mode.equals("sleep"), !mode.equals("named"), mode.endsWith("rider"), false, false, 0));
        for (boolean named : new boolean[]{false, true}) for (boolean sitting : new boolean[]{false, true})
            profiles.add(new Profile("camel", "gjq", named, false, true, true, sitting, 0));
        for (boolean named : new boolean[]{false, true}) for (int face = 0; face < 6; face++)
            profiles.add(new Profile("shulker", "gmj", named, false, true, false, false, face));
        for (boolean named : new boolean[]{false, true}) for (boolean baby : new boolean[]{false, true})
            profiles.add(new Profile("camel", "gjq", named, true, true, baby, true, 0));
        Method dimensions = living.getDeclaredMethod("e", Class.forName("bua")); dimensions.setAccessible(true);
        Set<String> kinds = new HashSet<>(); for (Profile profile : profiles) kinds.add(profile.kind());
        Map<String, Object> renderers = NativeRendererContext.renderers(kinds);
        JsonObject inputs = new JsonObject(); JsonArray samples = new JsonArray();
        for (int index = 0; index < profiles.size(); index++) {
            Profile profile = profiles.get(index); ExtractEquippedIdle.Kind registered = ExtractEquippedIdle.kind(profile.kind());
            Object entity = ExtractEntityLocomotion.entity(registered.entity(), profile.kind(), 0, false, profile.kind().equals("wolf") ? living : registered.entity());
            for (Class<?> current = registered.entity(); current != null; current = current.getSuperclass()) for (Field value : current.getDeclaredFields()) {
                if (Modifier.isStatic(value.getModifiers())) continue;
                if (value.getType().getName().equals("bup")) { value.setAccessible(true); value.set(entity, value.getType().getConstructor().newInstance()); }
                if (value.getType().getName().equals("com.mojang.authlib.GameProfile")) {
                    value.setAccessible(true); value.set(entity, value.getType().getConstructor(UUID.class, String.class).newInstance(new UUID(0, 1), "NativeDeath"));
                }
            }
            Object level = ExtractEntityLocomotion.field(base, "r").get(entity); field(level, Class.forName("dcw"), "D", holder);
            if (profile.kind().equals("armor_stand")) {
                Class<?> data = Class.forName("erm");
                Object clock = Proxy.newProxyInstance(data.getClassLoader(), new Class<?>[]{data}, (proxy, method, values) -> {
                    if (method.getName().equals("c") && method.getReturnType() == long.class) return 0L;
                    throw new IllegalStateException("Unexpected world-data read: " + method);
                });
                field(level, Class.forName("dcw"), "A", clock);
            }
            for (Field field : base.getDeclaredFields()) if (!Modifier.isStatic(field.getModifiers()) && field.getType() == Class.forName("bsx")) {
                field.setAccessible(true); field.set(entity, registered.value());
            }
            if (base.getMethod("am").invoke(entity) != registered.value()) throw new IllegalStateException("EntityType mismatch");
            if (profile.kind().equals("camel")) {
                field(entity, Class.forName("bsl"), "c", profile.baby() ? -100 : 0);
                registered.entity().getMethod("a", long.class).invoke(entity, profile.sitting() ? -1234L : 1234L);
            }
            Object nativePose = Class.forName("bua").getField(profile.sitting() ? "k" : profile.sleeping() ? "c" : "a").get(null);
            stored(entity, base, "at", nativePose);
            if (base.getMethod("at").invoke(entity) != nativePose) throw new IllegalStateException("Native pose mismatch");
            boolean sleepingPose = nativePose == Class.forName("bua").getField("c").get(null);
            Object standing = dimensions.invoke(entity, Class.forName("bua").getField("a").get(null));
            field(entity, base, "bd", dimensions.invoke(entity, nativePose));
            field(entity, base, "aj", true);
            if (!(Boolean)base.getMethod("bf").invoke(entity)) throw new IllegalStateException("Native water input mismatch");
            if (profile.named()) base.getMethod("b", Class.forName("wz")).invoke(entity, Class.forName("wz").getMethod("b", String.class).invoke(null, "Dinnerbone"));
            Object vehicle = profile.rider() ? ExtractEntityLocomotion.allocate.invoke(ExtractEntityLocomotion.memory, ExtractEquippedIdle.kind("horse").entity()) : null;
            field(entity, base, "q", vehicle);
            if ((Boolean)base.getMethod("bS").invoke(entity) != profile.rider()) throw new IllegalStateException("Native passenger mismatch");
            if (profile.kind().equals("shulker")) {
                Object direction = Class.forName("ji").getEnumConstants()[profile.face()]; stored(entity, registered.entity(), "b", direction);
                if (registered.entity().getMethod("x").invoke(entity) != direction) throw new IllegalStateException("Native attachment mismatch");
            }
            JsonObject input = new JsonObject(); input.addProperty("kind", profile.kind()); input.addProperty("renderer", profile.renderer());
            input.addProperty("named", profile.named()); input.addProperty("sleeping", profile.sleeping()); input.addProperty("rider", profile.rider());
            input.addProperty("baby", profile.baby()); input.addProperty("sitting", profile.sitting()); input.addProperty("face", profile.face());
            input.addProperty("sleepingPose", sleepingPose);
            input.addProperty("pitch", 30); input.addProperty("vehicleYaw", 25); inputs.add(Integer.toString(index), input);
            Object renderer = renderers.get(profile.kind());
            if (!renderer.getClass().getName().equals(profile.renderer())) throw new IllegalStateException("Native provider class mismatch: " + profile.kind());
            for (int ticks : new int[]{0, 1, 4, 10, 14, 20}) for (float yaw : new float[]{0, 137}) {
                if (sleepingPose && ticks == 0) continue;
                field(entity, living, "aQ", ticks);
                for (String name : new String[]{"aY", "aZ"}) field(entity, living, name, profile.kind().equals("shulker") ? 0f : yaw);
                for (String name : new String[]{"ba", "bb"}) field(entity, living, name, yaw);
                for (String name : new String[]{"P", "aE"}) field(entity, base, name, 30f);
                float body = profile.rider() ? ExtractRidingPose.body(yaw, 25) : profile.kind().equals("shulker") ? 0 : yaw;
                Matrix4f matrix;
                try { matrix = ExtractSpecialRoots.matrix(ExtractSpecialRoots.stack(renderer, entity, body)); }
                catch (Exception error) { throw new IllegalStateException("Renderer root failed: " + profile.kind() + "/" + profile.renderer(), error); }
                if (sleepingPose) {
                    float eye = (Float)Class.forName("bsu").getMethod("c").invoke(standing);
                    Object north = Class.forName("ji").getEnumConstants()[2];
                    float x = -(Integer)Class.forName("ji").getMethod("j").invoke(north) * (eye - .1f);
                    float z = -(Integer)Class.forName("ji").getMethod("l").invoke(north) * (eye - .1f);
                    matrix = new Matrix4f().translation(x, 0, z).mul(matrix);
                }
                JsonObject sample = new JsonObject(); sample.addProperty("profile", Integer.toString(index)); sample.addProperty("ticks", ticks); sample.addProperty("yaw", yaw);
                matrix.scale(1f / 16);
                if (!(Math.abs(matrix.determinant()) > 1e-12f)) throw new IllegalStateException("Singular native renderer matrix: " + profile.kind());
                for (float value : matrix.get(new float[16])) if (!Float.isFinite(value)) throw new IllegalStateException("Nonfinite native renderer matrix: " + profile.kind());
                sample.add("matrix", ExtractSpecialRoots.values(matrix)); samples.add(sample);
            }
        }
        JsonObject out = new JsonObject(); out.addProperty("version", "1.21.1"); out.add("profiles", inputs); out.add("samples", samples); out.add("numeric_inputs", numericInputs());
        System.out.println("STRUCTURA_DEATH_ROOTS=" + out);
    }
}
