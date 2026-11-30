package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;

public final class ExtractRidingPose {
    record Pose(boolean left, boolean main, boolean off, int count, float pitch, String vehicle, float vehicleYaw, float yaw) {}
    static Object stack(String id, int count) throws Exception { return NativeEntityEquipment.stack(id, count); }
    static NativeEntityEquipment.Kind kind(String name) throws Exception { return NativeEntityEquipment.kind(name); }
    static float body(float head, float vehicle) throws Exception {
        float difference = (Float)Class.forName("ayo").getMethod("g", float.class).invoke(null, head - vehicle);
        difference = Math.max(-85, Math.min(85, difference));
        return head - difference + (difference * difference > 2500 ? difference * .2f : 0);
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        NativeModelParts.part = Class.forName("fyk");
        NativeModelParts.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        NativePoseEntity.memory = access.get(null);
        NativePoseEntity.allocate = NativePoseEntity.memory.getClass().getMethod("allocateInstance", Class.class);
        Class<?> entityType = Class.forName("bsr"), mobType = Class.forName("btp");
        NativeEntityEquipment.bindPiglinLoved();
        String[][] families = {{"zombie", "fyc"}, {"husk", "fyc"}, {"drowned", "fvg"}, {"zombie_villager", "fyd"}, {"giant", "fvp"},
            {"skeleton", "fxf"}, {"stray", "fxf"}, {"bogged", "fur"}, {"wither_skeleton", "fxf"}, {"piglin", "fwo"},
            {"piglin_brute", "fwo"}, {"zombified_piglin", "fwo"}, {"player", "fwp"}, {"enderman", "fvi"}, {"evoker", "fvy"}, {"vindicator", "fvy"}, {"pillager", "fvy"}, {"illusioner", "fvy"}, {"villager", "fxv"}, {"wandering_trader", "fxv"}, {"chicken", "fuz"}};
        Pose[] poses = {new Pose(false, false, false, 1, 0, "boat", 90, 0), new Pose(false, true, false, 1, 30, "horse", 0, 120),
            new Pose(true, false, true, 1, -30, "pig", 170, -170), new Pose(true, true, true, 1, 0, "minecart", -90, -160)};
        Method playerPose = Class.forName("gpo").getDeclaredMethod("a", Class.forName("gdy"), Class.forName("bqq")); playerPose.setAccessible(true);
        Object[] hands = Class.forName("bqq").getEnumConstants(), arms = Class.forName("btg").getEnumConstants();
        Set<String> selected = Set.of("", "head", "left_leg", "right_leg");
        JsonObject profiles = new JsonObject(); JsonArray samples = new JsonArray();
        for (String[] family : families) {
            String name = family[0]; Class<?> modelType = Class.forName(family[1]); NativeEntityEquipment.Kind kind = kind(name);
            for (int index = 0; index < poses.length; index++) {
                Pose pose = poses[index]; String profile = name + "_" + index;
                Object root = NativeModelParts.root(name);
                Object model = name.equals("player") ? modelType.getConstructor(NativeModelParts.part, boolean.class).newInstance(root, false)
                    : modelType.getConstructor(NativeModelParts.part).newInstance(root);
                modelType.getField("e").setBoolean(model, false);
                Object entity = NativePoseEntity.entity(kind.entity());
                for (Field field : entityType.getDeclaredFields()) if (!Modifier.isStatic(field.getModifiers()) && field.getType() == Class.forName("bsx")) {
                    field.setAccessible(true); field.set(entity, kind.value());
                }
                if (entityType.getMethod("am").invoke(entity) != kind.value()) throw new IllegalStateException("EntityType mismatch: " + name);
                NativeEntityEquipment.Kind vehicleKind = kind(pose.vehicle());
                Object vehicle = NativePoseEntity.allocate.invoke(NativePoseEntity.memory, vehicleKind.entity());
                NativePoseEntity.field(entityType, "q").set(entity, vehicle);
                boolean riding = (Boolean)entityType.getMethod("bS").invoke(entity);
                if (!riding || entityType.getMethod("dc").invoke(entity) != vehicle) throw new IllegalStateException("Passenger mismatch");
                modelType.getField("d").setBoolean(model, riding);
                float bodyYaw = Class.forName("btn").isInstance(vehicle) ? body(pose.yaw(), pose.vehicleYaw()) : pose.yaw();
                float headYaw = pose.yaw() - bodyYaw;

                if (name.equals("player")) {
                    Class<?> player = Class.forName("cmx");
                    NativePoseEntity.field(player, "h").set(entity, Class.forName("cmw").getConstructor(player).newInstance(entity));
                    player.getMethod("a", Class.forName("btg")).invoke(entity, arms[pose.left() ? 0 : 1]);
                } else mobType.getMethod("v", boolean.class).invoke(entity, pose.left());
                if (Class.forName("btn").getMethod("fq").invoke(entity) != arms[pose.left() ? 0 : 1]) throw new IllegalStateException("Main arm mismatch");
                Object mainStack = stack("minecraft:iron_sword", pose.main() ? pose.count() : 0), offStack = stack("minecraft:gold_ingot", pose.off() ? pose.count() : 0);
                if (name.equals("player")) {
                    Object inventory = NativePoseEntity.field(Class.forName("cmx"), "h").get(entity);
                    ((List<Object>)inventory.getClass().getField("h").get(inventory)).set(0, mainStack);
                    ((List<Object>)inventory.getClass().getField("j").get(inventory)).set(0, offStack);
                } else {
                    List<Object> held = (List<Object>)NativePoseEntity.field(mobType, "cg").get(entity);
                    held.set(0, mainStack); held.set(1, offStack);
                }
                if (Class.forName("btn").getMethod("b", Class.forName("bqq")).invoke(entity, hands[0]) != mainStack
                    || Class.forName("btn").getMethod("b", Class.forName("bqq")).invoke(entity, hands[1]) != offStack)
                    throw new IllegalStateException("Native held stack mismatch");
                if (name.equals("player")) {
                    Object main = playerPose.invoke(null, entity, hands[0]), off = playerPose.invoke(null, entity, hands[1]);
                    Class.forName("fvx").getField("r").set(model, pose.left() ? main : off);
                    Class.forName("fvx").getField("s").set(model, pose.left() ? off : main);
                }
                NativePoseEntity.method(modelType, 4).invoke(model, entity, 0f, 0f, 0f);
                NativePoseEntity.method(modelType, 6).invoke(model, entity, 0f, 0f, 0f, headYaw, pose.pitch());
                JsonObject input = new JsonObject(); input.addProperty("kind", name); input.addProperty("model", family[1]); input.addProperty("entity", kind.entity().getName());
                input.addProperty("left", pose.left()); input.addProperty("main", pose.main()); input.addProperty("off", pose.off());
                input.addProperty("count", pose.count()); input.addProperty("pitch", pose.pitch()); input.addProperty("vehicle", pose.vehicle()); input.addProperty("vehicleYaw", pose.vehicleYaw()); input.addProperty("yaw", pose.yaw());
                input.addProperty("bodyYaw", bodyYaw); input.addProperty("headYaw", headYaw); profiles.add(profile, input);
                JsonObject all = new JsonObject(), parts = new JsonObject(); NativeModelParts.capture(root, "", all);
                for (Map.Entry<String, JsonElement> entry : all.entrySet()) {
                    if (selected.contains(entry.getKey())) parts.add(entry.getKey(), entry.getValue());
                }
                JsonObject sample = new JsonObject(); sample.addProperty("profile", profile);
                sample.add("parts", parts); samples.add(sample);
            }
        }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1"); result.add("profiles", profiles); result.add("samples", samples);
        System.out.println("STRUCTURA_RIDING_POSE=" + result);
    }
}
