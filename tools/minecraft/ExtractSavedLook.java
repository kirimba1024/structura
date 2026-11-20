package dev.structura.tools;

import java.lang.reflect.*;
import java.lang.invoke.*;
import java.io.*;
import java.util.*;
import com.google.gson.*;

public final class ExtractSavedLook {
    record Pose(String kind, String model, int flags) {}
    static Class<?> wolfType() throws Exception {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream(); DataOutputStream out = new DataOutputStream(bytes);
        out.writeInt(0xcafebabe); out.writeShort(0); out.writeShort(61); out.writeShort(17);
        utf(out, "NativeSavedLookWolf"); out.writeByte(7); out.writeShort(1);
        utf(out, "cgh"); out.writeByte(7); out.writeShort(3);
        utf(out, "sitting"); utf(out, "Z"); out.writeByte(12); out.writeShort(5); out.writeShort(6);
        out.writeByte(9); out.writeShort(2); out.writeShort(7);
        utf(out, "x"); utf(out, "()Z"); utf(out, "Code"); utf(out, "ad_"); utf(out, "I"); utf(out, "(F)F"); utf(out, "g"); utf(out, "(FF)F");
        out.writeShort(0x21); out.writeShort(2); out.writeShort(4); out.writeShort(0);
        out.writeShort(1); out.writeShort(1); out.writeShort(5); out.writeShort(6); out.writeShort(0);
        out.writeShort(4);
        method(out, 9, 10, 1, new byte[]{0x2a, (byte)0xb4, 0, 8, (byte)0xac});
        method(out, 12, 10, 1, new byte[]{3, (byte)0xac});
        method(out, 13, 14, 2, new byte[]{0x0b, (byte)0xae});
        method(out, 15, 16, 3, new byte[]{0x0b, (byte)0xae});
        out.writeShort(0);
        return MethodHandles.privateLookupIn(Class.forName("cgh"), MethodHandles.lookup()).defineHiddenClass(bytes.toByteArray(), true).lookupClass();
    }
    static void utf(DataOutputStream out, String text) throws Exception { out.writeByte(1); out.writeUTF(text); }
    static void method(DataOutputStream out, int name, int descriptor, int locals, byte[] code) throws Exception {
        out.writeShort(1); out.writeShort(name); out.writeShort(descriptor); out.writeShort(1);
        out.writeShort(11); out.writeInt(12 + code.length); out.writeShort(1); out.writeShort(locals);
        out.writeInt(code.length); out.write(code); out.writeShort(0); out.writeShort(0);
    }
    static void value(Object entity, String field, float value) throws Exception {
        ExtractEntityLocomotion.field(entity.getClass(), field).setFloat(entity, value);
    }
    static void start(Object entity, String field, int tick) throws Exception {
        Object state = ExtractEntityLocomotion.field(entity.getClass(), field).get(entity);
        Class.forName("bsm").getMethod("a", int.class).invoke(state, tick);
    }
    static void saved(Object entity, Object model, Pose pose) throws Exception {
        Class<?> type = entity.getClass(); int flags = pose.flags();
        switch (pose.kind()) {
            case "fox" -> {
                type.getMethod("x", boolean.class).invoke(entity, (flags & 1) != 0);
                type.getMethod("z", boolean.class).invoke(entity, (flags & 4) != 0);
                Method sleep = type.getDeclaredMethod("D", boolean.class); sleep.setAccessible(true); sleep.invoke(entity, (flags & 2) != 0);
                if ((Boolean)type.getMethod("x").invoke(entity) != ((flags & 1) != 0)
                    || (Boolean)type.getMethod("fH").invoke(entity) != ((flags & 2) != 0)
                    || (Boolean)type.getMethod("cb").invoke(entity) != ((flags & 4) != 0)) throw new IllegalStateException("Fox flags mismatch");
                value(entity, "cz", (flags & 4) != 0 ? 3 : 0); value(entity, "cA", (flags & 4) != 0 ? 3 : 0);
            }
            case "cat", "parrot" -> {
                type.getMethod("y", boolean.class).invoke(entity, flags == 1);
                if ((Boolean)type.getMethod("x").invoke(entity) != (flags == 1)) throw new IllegalStateException("Sitting flag mismatch");
            }
            case "wolf" -> { type.getField("sitting").setBoolean(entity, flags == 1); if ((Boolean)type.getMethod("x").invoke(entity) != (flags == 1)) throw new IllegalStateException("Wolf sitting mismatch"); }
            case "bat" -> {
                type.getMethod("x", boolean.class).invoke(entity, flags == 1);
                if ((Boolean)type.getMethod("t").invoke(entity) != (flags == 1)) throw new IllegalStateException("Bat flag mismatch");
                start(entity, flags == 1 ? "e" : "d", 0);
            }
            case "camel" -> {
                type.getMethod("a", long.class).invoke(entity, flags == 1 ? -1234L : 1234L);
                if ((Boolean)type.getMethod("gn").invoke(entity) != (flags == 1)) throw new IllegalStateException("Camel flag mismatch");
                start(entity, "cl", 0); if (flags == 1) start(entity, "cj", -64);
            }
            case "armadillo" -> {
                String state = new String[]{"idle", "scared", "rolling", "unrolling"}[flags];
                Class<?> stateType = Class.forName("cgn$a"); Object entry = stateType.getMethod("a", String.class).invoke(null, state);
                type.getMethod("a", stateType).invoke(entity, entry);
                if (type.getMethod("gl").invoke(entity) != entry) throw new IllegalStateException("Armadillo state mismatch");
                Method update = type.getDeclaredMethod("gw"); update.setAccessible(true); update.invoke(entity);
            }
            case "enderman" -> model.getClass().getField("a").setBoolean(model, flags == 1);
            case "shulker" -> { value(entity, "cm", flags == 1 ? .65f : 0); value(entity, "cn", flags == 1 ? .65f : 0); }
            case "armor_stand" -> {
                Class<?> rotation = Class.forName("ke");
                Object custom = rotation.getConstructor(float.class, float.class, float.class).newInstance(20f, 30f, 40f);
                String[] fields = {"ch", "ci", "cj", "ck", "cl", "cm"}, defaults = {"bQ", "bR", "bS", "bT", "bU", "bV"};
                for (int i = 0; i < fields.length; i++) {
                    Object value = flags == 1 && (i == 0 || i == 2 || i == 5) ? custom : ExtractEntityLocomotion.field(type, defaults[i]).get(null);
                    ExtractEntityLocomotion.field(type, fields[i]).set(entity, value);
                }
            }
        }
    }
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityIdle.part = Class.forName("fyk"); ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null); ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        Class<?> wolf = wolfType();
        List<Pose> poses = new ArrayList<>();
        for (String kind : new String[]{"horse", "donkey", "mule", "skeleton_horse", "zombie_horse"}) poses.add(new Pose(kind, kind.equals("donkey") || kind.equals("mule") ? "fuy" : "fvv", 0));
        String[][] families = {{"camel", "fuu", "2"}, {"armadillo", "fui", "4"}, {"fox", "fvm", "8"}, {"bat", "fun", "2"}, {"cat", "fuv", "2"},
            {"parrot", "fwk", "2"}, {"wolf", "fyb", "2"}, {"shulker", "fxd", "2"}, {"enderman", "fvi", "2"}, {"armor_stand", "ful", "2"}};
        for (String[] family : families) for (int flags = 0; flags < Integer.parseInt(family[2]); flags++) poses.add(new Pose(family[0], family[1], flags));
        JsonObject profiles = new JsonObject(); JsonArray samples = new JsonArray();
        Set<String> selected = Set.of("head", "head_parts", "real_head", "hat", "left_ear", "right_ear", "body", "root", "nose", "upper_beak", "lower_beak", "feather");
        for (Pose pose : poses) for (boolean baby : new boolean[]{false, true}) for (float yaw : new float[]{-120, 0, 120}) for (boolean inverted : new boolean[]{false, true}) {
            String name = pose.kind() + "_" + pose.flags() + "_baby_" + baby + "_yaw_" + (int)yaw + "_inverted_" + inverted;
            ExtractEquippedIdle.Kind kind = ExtractEquippedIdle.kind(pose.kind()); Class<?> type = Class.forName(pose.model());
            Object root = ExtractEntityIdle.root(pose.kind()), model = type.getConstructor(ExtractEntityIdle.part).newInstance(root);
            type.getField("e").setBoolean(model, baby);
            Object entity = pose.kind().equals("wolf") ? ExtractEntityLocomotion.allocate.invoke(ExtractEntityLocomotion.memory, wolf) : ExtractEntityLocomotion.entity(kind.entity(), pose.kind(), 0, false);
            Class<?> entityType = Class.forName("bsr");
            for (Field field : entityType.getDeclaredFields()) if (!Modifier.isStatic(field.getModifiers()) && field.getType() == Class.forName("bsx")) {
                field.setAccessible(true); field.set(entity, kind.value());
            }
            if (entityType.getMethod("am").invoke(entity) != kind.value()) throw new IllegalStateException("EntityType mismatch");
            Object vehicle = ExtractEntityLocomotion.allocate.invoke(ExtractEntityLocomotion.memory, ExtractEquippedIdle.kind("horse").entity());
            ExtractEntityLocomotion.field(entityType, "q").set(entity, vehicle);
            boolean riding = (Boolean)entityType.getMethod("bS").invoke(entity);
            if (!riding || entityType.getMethod("dc").invoke(entity) != vehicle) throw new IllegalStateException("Passenger mismatch");
            type.getField("d").setBoolean(model, riding);
            ExtractEntityLocomotion.field(entityType, "aG").setBoolean(entity, true);
            float savedBody = pose.kind().equals("shulker") ? 0 : yaw;
            for (String field : new String[]{"aY", "aZ"}) ExtractEntityLocomotion.field(Class.forName("btn"), field).setFloat(entity, savedBody);
            for (String field : new String[]{"ba", "bb"}) ExtractEntityLocomotion.field(Class.forName("btn"), field).setFloat(entity, yaw);
            for (String field : new String[]{"P", "aE"}) ExtractEntityLocomotion.field(entityType, field).setFloat(entity, 30);
            if ((Float)entityType.getMethod("dG").invoke(entity) != 30f) throw new IllegalStateException("Pitch field mismatch");
            saved(entity, model, pose);
            float bodyYaw = ExtractRidingPose.body(yaw, 0), headYaw = yaw - bodyYaw;
            ExtractEntityLocomotion.method(type, 4).invoke(model, entity, 0f, 0f, 0f);
            ExtractEntityLocomotion.method(type, 6).invoke(model, entity, 0f, 0f, 0f, inverted ? -headYaw : headYaw, inverted ? -30f : 30f);
            JsonObject profile = new JsonObject(); profile.addProperty("kind", pose.kind()); profile.addProperty("model", pose.model()); profile.addProperty("flags", pose.flags());
            profile.addProperty("baby", baby); profile.addProperty("yaw", yaw); profile.addProperty("pitch", 30); profile.addProperty("bodyYaw", bodyYaw);
            profile.addProperty("headYaw", headYaw); profile.addProperty("inverted", inverted); profiles.add(name, profile);
            JsonObject all = new JsonObject(), parts = new JsonObject(); ExtractEntityIdle.capture(root, "", all);
            for (Map.Entry<String, JsonElement> entry : all.entrySet()) {
                String[] path = entry.getKey().split("/");
                if (entry.getKey().isEmpty() || selected.contains(path[path.length - 1])) parts.add(entry.getKey(), entry.getValue());
            }
            JsonObject sample = new JsonObject(); sample.addProperty("profile", name); sample.add("parts", parts); samples.add(sample);
        }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1"); result.add("profiles", profiles); result.add("samples", samples);
        System.out.println("STRUCTURA_SAVED_LOOK=" + result);
    }
}
