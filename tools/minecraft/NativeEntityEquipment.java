package dev.structura.tools;

import java.io.*;
import java.lang.reflect.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import com.google.gson.*;

public final class NativeEntityEquipment {
    record Kind(Object value, Class<?> entity) {}
    static final Map<String, Object> items = new HashMap<>();

    static Set<String> tag(String id, Set<String> visiting) throws Exception {
        if (!visiting.add(id)) throw new IllegalStateException("Cyclic item tag: " + id);
        String[] key = id.split(":", 2);
        String path = "data/" + key[0] + "/tags/item/" + key[1] + ".json";
        Set<String> result = new TreeSet<>();
        try (InputStream input = NativeEntityEquipment.class.getClassLoader().getResourceAsStream(path)) {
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

    static Set<String> bindPiglinLoved() throws Exception {
        Class<?> itemType = Class.forName("cul"), stackType = Class.forName("cuq");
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
        return loved;
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        JsonObject result = new JsonObject();
        result.addProperty("version", "1.21.1");
        JsonArray loved = new JsonArray();
        bindPiglinLoved().forEach(loved::add);
        result.add("piglin_loved", loved);
        System.out.println("STRUCTURA_ENTITY_POSE_TRAITS=" + result);
    }
}
