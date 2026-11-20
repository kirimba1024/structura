package dev.structura.tools;

import java.io.*;
import java.lang.reflect.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import com.google.gson.*;

public final class ExtractEquippedIdle {
    record Kind(Object value, Class<?> entity) {}
    record Pose(boolean left, boolean main, boolean off, int count, float pitch) {}
    static final Map<String, Object> items = new HashMap<>();

    static Set<String> tag(String id, Set<String> visiting) throws Exception {
        if (!visiting.add(id)) throw new IllegalStateException("Cyclic item tag: " + id);
        String[] key = id.split(":", 2);
        String path = "data/" + key[0] + "/tags/item/" + key[1] + ".json";
        Set<String> result = new TreeSet<>();
        try (InputStream input = ExtractEquippedIdle.class.getClassLoader().getResourceAsStream(path)) {
            if (input == null) throw new IllegalStateException("Missing item tag: " + path);
            JsonObject value = JsonParser.parseReader(new InputStreamReader(input, StandardCharsets.UTF_8)).getAsJsonObject();
            for (JsonElement entry : value.getAsJsonArray("values")) {
                String name = entry.isJsonPrimitive() ? entry.getAsString() : entry.getAsJsonObject().get("id").getAsString();
                if (name.startsWith("#")) result.addAll(tag(name.substring(1), visiting)); else result.add(name);
            }
        }
        visiting.remove(id);
        return result;
    }

    static Kind kind(String name) throws Exception {
        Class<?> types = Class.forName("bsx");
        Object value = ((Optional<?>)types.getMethod("a", String.class).invoke(null, "minecraft:" + name)).orElseThrow();
        for (Field field : types.getFields()) if (field.getType() == types && field.get(null) == value) {
            Class<?> entity = (Class<?>)((ParameterizedType)field.getGenericType()).getActualTypeArguments()[0];
            return new Kind(value, name.equals("player") ? Class.forName("gec") : entity);
        }
        throw new IllegalStateException("EntityType class missing: " + name);
    }

    static Object stack(String id, int count) throws Exception {
        Object item = items.get(id);
        if (item == null) throw new IllegalStateException("Native item missing: " + id + "; sample names " + items.keySet().stream().limit(4).toList());
        return Class.forName("cuq").getConstructor(Class.forName("dcv"), int.class).newInstance(item, count);
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityIdle.part = Class.forName("fyk");
        ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null);
        ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        Class<?> itemType = Class.forName("cul"), stackType = Class.forName("cuq"), entityType = Class.forName("bsr"), mobType = Class.forName("btp");
        for (Field field : Class.forName("cut").getFields()) if (Modifier.isStatic(field.getModifiers()) && itemType.isAssignableFrom(field.getType())) {
            Object item = field.get(null); items.put(item.toString(), item);
        }
        Set<String> loved = tag("minecraft:piglin_loved", new HashSet<>());
        Object lovedTag = Class.forName("awn").getField("U").get(null);
        Method bind = Class.forName("jm$c").getDeclaredMethod("a", Collection.class); bind.setAccessible(true);
        for (Map.Entry<String, Object> entry : items.entrySet())
            bind.invoke(itemType.getMethod("o").invoke(entry.getValue()), loved.contains(entry.getKey()) ? List.of(lovedTag) : List.of());
        if (!(Boolean)stackType.getMethod("a", Class.forName("awu")).invoke(stack("minecraft:gold_ingot", 1), lovedTag)
            || (Boolean)stackType.getMethod("a", Class.forName("awu")).invoke(stack("minecraft:iron_sword", 1), lovedTag))
            throw new IllegalStateException("Native item tag binding mismatch");
        String[][] families = {{"zombie", "fyc"}, {"husk", "fyc"}, {"drowned", "fvg"}, {"zombie_villager", "fyd"}, {"giant", "fvp"},
            {"skeleton", "fxf"}, {"stray", "fxf"}, {"bogged", "fur"}, {"wither_skeleton", "fxf"}, {"piglin", "fwo"},
            {"piglin_brute", "fwo"}, {"zombified_piglin", "fwo"}, {"player", "fwp"}, {"enderman", "fvi"}};
        Pose[] poses = {new Pose(false, true, false, 1, 0), new Pose(true, true, false, 1, 30), new Pose(false, false, true, 1, -30),
            new Pose(true, true, true, 1, 0), new Pose(false, true, false, 0, 30), new Pose(true, false, true, 0, -30)};
        Method playerPose = Class.forName("gpo").getDeclaredMethod("a", Class.forName("gdy"), Class.forName("bqq")); playerPose.setAccessible(true);
        Object[] hands = Class.forName("bqq").getEnumConstants(), arms = Class.forName("btg").getEnumConstants();
        Set<String> selected = Set.of("head", "hat", "left_arm", "right_arm", "left_sleeve", "right_sleeve", "left_ear", "right_ear");
        JsonObject profiles = new JsonObject(); JsonArray samples = new JsonArray();
        for (String[] family : families) {
            String name = family[0]; Class<?> modelType = Class.forName(family[1]); Kind kind = kind(name);
            for (int index = 0; index < poses.length; index++) for (boolean walk : new boolean[]{false, true}) for (float seconds : new float[]{0, .25f, 1, 5}) {
                Pose pose = poses[index]; String profile = name + "_" + index;
                Object root = ExtractEntityIdle.root(name);
                Object model = name.equals("player") ? modelType.getConstructor(ExtractEntityIdle.part, boolean.class).newInstance(root, false)
                    : modelType.getConstructor(ExtractEntityIdle.part).newInstance(root);
                modelType.getField("e").setBoolean(model, false);
                Object entity = ExtractEntityLocomotion.entity(kind.entity(), name, seconds, false);
                for (Field field : entityType.getDeclaredFields()) if (!Modifier.isStatic(field.getModifiers()) && field.getType() == Class.forName("bsx")) {
                    field.setAccessible(true); field.set(entity, kind.value());
                }
                if (entityType.getMethod("am").invoke(entity) != kind.value()) throw new IllegalStateException("EntityType mismatch: " + name);
                if (name.equals("player")) {
                    Class<?> player = Class.forName("cmx");
                    ExtractEntityLocomotion.field(player, "h").set(entity, Class.forName("cmw").getConstructor(player).newInstance(entity));
                    player.getMethod("a", Class.forName("btg")).invoke(entity, arms[pose.left() ? 0 : 1]);
                } else mobType.getMethod("v", boolean.class).invoke(entity, pose.left());
                if (Class.forName("btn").getMethod("fq").invoke(entity) != arms[pose.left() ? 0 : 1]) throw new IllegalStateException("Main arm mismatch");
                Object mainStack = stack("minecraft:iron_sword", pose.main() ? pose.count() : 0), offStack = stack("minecraft:gold_ingot", pose.off() ? pose.count() : 0);
                if (name.equals("player")) {
                    Object inventory = ExtractEntityLocomotion.field(Class.forName("cmx"), "h").get(entity);
                    ((List<Object>)inventory.getClass().getField("h").get(inventory)).set(0, mainStack);
                    ((List<Object>)inventory.getClass().getField("j").get(inventory)).set(0, offStack);
                } else {
                    List<Object> held = (List<Object>)ExtractEntityLocomotion.field(mobType, "cg").get(entity);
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
                float limb = walk ? seconds * 20 : 0, amount = walk ? 1 : 0;
                ExtractEntityLocomotion.method(modelType, 4).invoke(model, entity, limb, amount, seconds * 20 - (int)(seconds * 20));
                ExtractEntityLocomotion.method(modelType, 6).invoke(model, entity, limb, amount, seconds * 20, 0f, pose.pitch());
                JsonObject input = new JsonObject(); input.addProperty("kind", name); input.addProperty("model", family[1]); input.addProperty("entity", kind.entity().getName());
                input.addProperty("left", pose.left()); input.addProperty("main", pose.main()); input.addProperty("off", pose.off());
                input.addProperty("count", pose.count()); input.addProperty("pitch", pose.pitch()); profiles.add(profile, input);
                JsonObject all = new JsonObject(), parts = new JsonObject(); ExtractEntityIdle.capture(root, "", all);
                for (Map.Entry<String, JsonElement> entry : all.entrySet()) {
                    String[] path = entry.getKey().split("/");
                    if (entry.getKey().isEmpty() || selected.contains(path[path.length - 1])) parts.add(entry.getKey(), entry.getValue());
                }
                JsonObject sample = new JsonObject(); sample.addProperty("profile", profile); sample.addProperty("seconds", seconds); sample.addProperty("walk", walk);
                sample.add("parts", parts); samples.add(sample);
            }
        }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1"); result.add("profiles", profiles); result.add("samples", samples);
        result.add("piglin_loved", new Gson().toJsonTree(loved));
        System.out.println("STRUCTURA_EQUIPPED_IDLE=" + result);
    }
}
