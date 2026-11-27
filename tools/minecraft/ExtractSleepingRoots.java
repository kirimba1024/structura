package dev.structura.tools;

import java.io.*;
import java.lang.invoke.MethodHandles;
import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;
import org.joml.Matrix4f;

public final class ExtractSleepingRoots {
    record State(String kind, int value, boolean baby, boolean sitting, int face) {}
    static void utf(DataOutputStream out, String text) throws Exception { out.writeByte(1); out.writeUTF(text); }
    static Class<?> sleeper(Class<?> parent) throws Exception {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream(); DataOutputStream out = new DataOutputStream(bytes);
        out.writeInt(0xcafebabe); out.writeShort(0); out.writeShort(61); out.writeShort(12);
        utf(out, "NativeSleepingRootInput"); out.writeByte(7); out.writeShort(1);
        utf(out, parent.getName().replace('.', '/')); out.writeByte(7); out.writeShort(3);
        utf(out, "facing"); utf(out, "Lji;"); out.writeByte(12); out.writeShort(5); out.writeShort(6);
        out.writeByte(9); out.writeShort(2); out.writeShort(7); utf(out, "fJ"); utf(out, "()Lji;"); utf(out, "Code");
        out.writeShort(0x21); out.writeShort(2); out.writeShort(4); out.writeShort(0);
        out.writeShort(1); out.writeShort(1); out.writeShort(5); out.writeShort(6); out.writeShort(0);
        out.writeShort(1); out.writeShort(1); out.writeShort(9); out.writeShort(10); out.writeShort(1);
        byte[] code = {0x2a, (byte)0xb4, 0, 8, (byte)0xb0};
        out.writeShort(11); out.writeInt(12 + code.length); out.writeShort(1); out.writeShort(1);
        out.writeInt(code.length); out.write(code); out.writeShort(0); out.writeShort(0); out.writeShort(0);
        return MethodHandles.privateLookupIn(parent, MethodHandles.lookup()).defineHiddenClass(bytes.toByteArray(), true).lookupClass();
    }
    static void value(Object entity, Class<?> owner, String name, Object value) throws Exception { ExtractEntityLocomotion.field(owner, name).set(entity, value); }
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        Class<?> base = Class.forName("bsr"), living = Class.forName("btn"), pose = Class.forName("fbi"), poses = Class.forName("bua");
        ExtractSpecialRoots.entityType = base; ExtractSpecialRoots.living = living; ExtractSpecialRoots.pose = pose; ExtractSpecialRoots.vertex = Class.forName("fbm");
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null); ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        List<State> states = new ArrayList<>();
        for (boolean baby : new boolean[]{false, true}) for (boolean sitting : new boolean[]{false, true}) states.add(new State("camel", 0, baby, sitting, 0));
        for (String kind : new String[]{"pufferfish", "slime", "magma_cube", "phantom", "wither"}) {
            int[] values = kind.equals("pufferfish") ? new int[]{0, 1, 2} : kind.equals("wither") ? new int[]{0, 220} : kind.equals("phantom") ? new int[]{0, 5} : new int[]{0, 3};
            for (int value : values) states.add(new State(kind, value, false, false, 0));
        }
        for (String kind : new String[]{"cow", "spider"}) states.add(new State(kind, 0, false, false, 0));
        for (int face = 0; face < 6; face++) states.add(new State("shulker", 0, false, false, face));
        Set<String> kinds = new HashSet<>(); for (State state : states) kinds.add(state.kind());
        Map<String, Object> renderers = NativeRendererContext.renderers(kinds); Map<String, Class<?>> sleepers = new HashMap<>();
        for (String kind : kinds) sleepers.put(kind, sleeper(ExtractEquippedIdle.kind(kind).entity()));
        Method dimensions = living.getDeclaredMethod("e", poses); dimensions.setAccessible(true);
        JsonObject profiles = new JsonObject(); JsonArray samples = new JsonArray();
        for (State state : states) for (boolean named : new boolean[]{false, true}) for (boolean rider : new boolean[]{false, true})
            for (String facing : state.face() == 0 ? new String[]{"none", "north", "east", "south", "west"} : new String[]{"north"}) {
            var registered = ExtractEquippedIdle.kind(state.kind()); Class<?> input = sleepers.get(state.kind());
            Object entity = ExtractEntityLocomotion.entity(input, state.kind(), 0, false);
            for (Field field : base.getDeclaredFields()) if (!Modifier.isStatic(field.getModifiers()) && field.getType() == Class.forName("bsx")) { field.setAccessible(true); field.set(entity, registered.value()); }
            if (state.kind().equals("camel")) {
                value(entity, Class.forName("bsl"), "c", state.baby() ? -100 : 0);
                registered.entity().getMethod("a", long.class).invoke(entity, state.sitting() ? -1234L : 1234L);
            } else if (state.kind().equals("pufferfish")) ExtractDeathRoots.stored(entity, registered.entity(), "e", state.value());
            else if (state.kind().equals("slime") || state.kind().equals("magma_cube")) ExtractDeathRoots.stored(entity, Class.forName("ckm"), "cd", state.value() + 1);
            else if (state.kind().equals("phantom")) ExtractDeathRoots.stored(entity, registered.entity(), "d", state.value());
            else if (state.kind().equals("wither")) ExtractDeathRoots.stored(entity, registered.entity(), "cc", state.value());
            if (state.kind().equals("shulker")) ExtractDeathRoots.stored(entity, registered.entity(), "b", Class.forName("ji").getEnumConstants()[state.face()]);
            Object nativePose = poses.getField(state.sitting() ? "k" : "c").get(null); ExtractDeathRoots.stored(entity, base, "at", nativePose);
            if (base.getMethod("at").invoke(entity) != nativePose || (Boolean)living.getMethod("o_").invoke(entity) != state.baby()) throw new IllegalStateException("Native pose/age mismatch");
            Object standing = dimensions.invoke(entity, poses.getField("a").get(null)); value(entity, base, "bd", dimensions.invoke(entity, nativePose));
            Object direction = null;
            for (Object candidate : Class.forName("ji").getEnumConstants()) if (candidate.toString().equals(facing)) direction = candidate;
            if (!facing.equals("none") && direction == null) throw new IllegalStateException("Native direction missing");
            input.getField("facing").set(entity, direction);
            if (living.getMethod("fJ").invoke(entity) != direction) throw new IllegalStateException("Native bed input mismatch");
            if (named) ExtractDeathRoots.stored(entity, base, "aQ", Optional.of(Class.forName("wz").getMethod("b", String.class).invoke(null, "Dinnerbone")));
            if ((Boolean)Class.forName("glk").getMethod("e", living).invoke(null, entity) != named) throw new IllegalStateException("Native name mismatch");
            Object vehicle = rider ? ExtractEntityLocomotion.allocate.invoke(ExtractEntityLocomotion.memory, ExtractEquippedIdle.kind("horse").entity()) : null;
            value(entity, base, "q", vehicle);
            if ((Boolean)base.getMethod("bS").invoke(entity) != rider) throw new IllegalStateException("Native passenger mismatch");
            boolean sleeping = nativePose == poses.getField("c").get(null);
            float eye = (Float)Class.forName("bsu").getMethod("c").invoke(standing);
            JsonObject profile = new JsonObject(); profile.addProperty("kind", state.kind()); profile.addProperty("value", state.value());
            profile.addProperty("baby", state.baby()); profile.addProperty("sitting", state.sitting()); profile.addProperty("face", state.face());
            profile.addProperty("named", named); profile.addProperty("rider", rider); profile.addProperty("facing", facing); profile.addProperty("sleepingPose", sleeping);
            profile.addProperty("eye", eye); profile.addProperty("pitch", 30); profile.addProperty("vehicleYaw", 25);
            String key = Integer.toString(profiles.size()); profiles.add(key, profile);
            for (float yaw : new float[]{0, 137}) for (int death : new int[]{0, 4}) {
                value(entity, living, "aQ", death);
                for (String name : new String[]{"aY", "aZ"}) value(entity, living, name, state.kind().equals("shulker") ? 0f : yaw);
                for (String name : new String[]{"ba", "bb"}) value(entity, living, name, yaw);
                for (String name : new String[]{"P", "aE"}) value(entity, base, name, 30f);
                float body = rider ? ExtractRidingPose.body(yaw, 25) : state.kind().equals("shulker") ? 0 : yaw;
                Matrix4f matrix = ExtractSpecialRoots.matrix(ExtractSpecialRoots.stack(renderers.get(state.kind()), entity, body)).scale(1f / 16);
                if (sleeping && direction != null) {
                    float x = -(Integer)Class.forName("ji").getMethod("j").invoke(direction) * (eye - .1f);
                    float z = -(Integer)Class.forName("ji").getMethod("l").invoke(direction) * (eye - .1f);
                    matrix = new Matrix4f().translation(x, 0, z).mul(matrix);
                }
                if (!(Math.abs(matrix.determinant()) > 1e-12f)) throw new IllegalStateException("Singular native sleeping root");
                JsonObject sample = new JsonObject(); sample.addProperty("profile", key); sample.addProperty("yaw", yaw); sample.addProperty("death", death);
                sample.add("matrix", ExtractSpecialRoots.values(matrix)); samples.add(sample);
            }
        }
        JsonObject out = new JsonObject(); out.addProperty("version", "1.21.1"); out.add("profiles", profiles); out.add("samples", samples); out.add("numeric_inputs", NativeNumericInputs.capture());
        System.out.println("STRUCTURA_SLEEPING_ROOTS=" + out);
    }
}
