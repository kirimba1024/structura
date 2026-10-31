package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;

public final class ExtractHorizontalConnections {
    static String quote(Object value) {
        return "\"" + value.toString().replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
    }

    static String properties(Object state) {
        String value = state.toString();
        if (!value.contains("[")) return "";
        String[] parts = value.substring(value.indexOf('[') + 1, value.length() - 1).split(",");
        Arrays.sort(parts);
        return String.join(",", parts);
    }

    static Map<String, String> values(Object state) {
        Map<String, String> result = new TreeMap<>();
        for (String item : properties(state).split(",")) {
            String[] pair = item.split("=");
            if (pair.length == 2) result.put(pair[0], pair[1]);
        }
        return result;
    }

    public static void main(String[] args) throws Exception {
        String[] classes = args[0].split(",");
        Class.forName(classes[0]).getMethod("a").invoke(null);
        Class.forName(classes[1]).getMethod("a").invoke(null);
        Class<?> block = Class.forName(classes[2]), state = Class.forName(classes[4]), position = Class.forName(classes[5]);
        Map<String, Object> blocks = new TreeMap<>();
        for (Field field : Class.forName(classes[3]).getFields()) {
            if (field.getType() == block && Modifier.isStatic(field.getModifiers())) {
                Object value = field.get(null);
                blocks.put(value.toString().replace("Block{", "").replace("}", ""), value);
            }
        }
        Object oak = blocks.get("minecraft:oak_fence"), nether = blocks.get("minecraft:nether_brick_fence"), bars = blocks.get("minecraft:iron_bars"), wall = blocks.get("minecraft:cobblestone_wall");
        Method fenceConnect = Arrays.stream(oak.getClass().getMethods()).filter(method -> method.getReturnType() == boolean.class
            && method.getParameterCount() == 3 && method.getParameterTypes()[0] == state
            && method.getParameterTypes()[1] == boolean.class && method.getParameterTypes()[2].isEnum()).findFirst().orElseThrow();
        Method paneConnect = Arrays.stream(bars.getClass().getMethods()).filter(method -> method.getReturnType() == boolean.class
            && Arrays.equals(method.getParameterTypes(), new Class<?>[] { state, boolean.class })).findFirst().orElseThrow();
        Class<?> direction = fenceConnect.getParameterTypes()[2];
        Method wallConnect = Arrays.stream(wall.getClass().getDeclaredMethods()).filter(method -> method.getReturnType() == boolean.class
            && Arrays.equals(method.getParameterTypes(), new Class<?>[] { state, boolean.class, direction })).findFirst().orElseThrow();
        wallConnect.setAccessible(true);
        Method wallUpdate = Arrays.stream(wall.getClass().getDeclaredMethods()).filter(method -> method.getReturnType() == state
            && method.getParameterCount() == 8 && method.getParameterTypes()[4] == boolean.class).findFirst().orElseThrow();
        wallUpdate.setAccessible(true);
        Method wallPost = Arrays.stream(wall.getClass().getDeclaredMethods()).filter(method -> method.getReturnType() == boolean.class
            && method.getParameterCount() == 3 && method.getParameterTypes()[0] == state && method.getParameterTypes()[1] == state).findFirst().orElseThrow();
        wallPost.setAccessible(true);
        Object[] directions = new Object[4];
        String[] names = { "north", "east", "south", "west" };
        for (Object value : direction.getEnumConstants()) {
            for (int side = 0; side < 4; side++) if (value.toString().equals(names[side])) directions[side] = value;
        }
        Map<String, Object> tags = new HashMap<>();
        for (Field field : Class.forName(classes[7]).getFields()) {
            if (!Modifier.isStatic(field.getModifiers())) continue;
            Object value = field.get(null);
            if (value == null) continue;
            for (String name : List.of("fences", "wooden_fences", "walls", "wall_post_override", "shulker_boxes")) {
                if (value.toString().endsWith("/ minecraft:" + name + "]")) tags.put(name, value);
            }
        }
        if (tags.size() != 5) throw new IllegalStateException("Block connection tags unavailable");
        Set<String> wooden = new HashSet<>(Arrays.asList(args[1].split(",")));
        Set<String> walls = new HashSet<>(Arrays.asList(args[2].split(","))), overrides = new HashSet<>(Arrays.asList(args[3].split(",")));
        Set<String> shulkers = new HashSet<>(Arrays.asList(args[6].split(",")));
        Method holder = Arrays.stream(block.getMethods()).filter(method -> method.getParameterCount() == 0
            && Arrays.stream(method.getReturnType().getDeclaredMethods()).anyMatch(candidate -> candidate.getParameterCount() == 1
                && candidate.getParameterTypes()[0] == Collection.class)).findFirst().orElseThrow();
        for (var entry : blocks.entrySet()) {
            List<Object> memberships = new ArrayList<>();
            if (entry.getKey().endsWith("_fence")) memberships.add(tags.get("fences"));
            if (wooden.contains(entry.getKey())) memberships.add(tags.get("wooden_fences"));
            if (walls.contains(entry.getKey())) memberships.add(tags.get("walls"));
            if (overrides.contains(entry.getKey())) memberships.add(tags.get("wall_post_override"));
            if (shulkers.contains(entry.getKey())) memberships.add(tags.get("shulker_boxes"));
            if (memberships.isEmpty()) continue;
            Object value = holder.invoke(entry.getValue());
            Method bind = Arrays.stream(value.getClass().getDeclaredMethods()).filter(method -> method.getParameterCount() == 1
                && method.getParameterTypes()[0] == Collection.class).findFirst().orElseThrow();
            bind.setAccessible(true);
            bind.invoke(value, memberships);
        }
        Object empty = Class.forName(classes[6]).getField("a").get(null);
        Object zero = position.getConstructor(int.class, int.class, int.class).newInstance(0, 0, 0);
        Method support = Arrays.stream(state.getMethods()).filter(method -> method.getReturnType() == boolean.class
            && method.getParameterCount() == 3 && method.getParameterTypes()[1] == position
            && method.getParameterTypes()[2] == direction).findFirst().orElseThrow();
        boolean[] reads = { false };
        Class<?> getter = support.getParameterTypes()[0];
        Object probe = Proxy.newProxyInstance(getter.getClassLoader(), new Class<?>[] { getter }, (proxy, method, arguments) -> {
            if (method.getDeclaringClass() != Object.class) reads[0] = true;
            return method.invoke(empty, arguments);
        });
        Object wallProbe = Proxy.newProxyInstance(getter.getClassLoader(), new Class<?>[] { wallUpdate.getParameterTypes()[0] }, (proxy, method, arguments) -> {
            if (method.getDeclaringClass() != Object.class) reads[0] = true;
            return method.invoke(empty, arguments);
        });
        Class<?> shape = wallPost.getParameterTypes()[2];
        Method collision = state.getMethod(args[4], getter, position), face = shape.getMethod("a", direction);
        Method emptyShape = Arrays.stream(shape.getMethods()).filter(method -> method.getReturnType() == boolean.class && method.getParameterCount() == 0).findFirst().orElseThrow();
        Method hasOffset = state.getMethod(args[5]);
        Object down = Arrays.stream(direction.getEnumConstants()).filter(value -> value.toString().equals("down")).findFirst().orElseThrow();
        Object wallDefault = block.getMethod("o").invoke(wall), straight = null;
        Object wallDefinition = block.getMethod(classes[8]).invoke(wall);
        for (Object candidate : (List<?>) wallDefinition.getClass().getMethod("a").invoke(wallDefinition)) {
            Map<String, String> properties = values(candidate);
            if (properties.get("north").equals("low") && properties.get("south").equals("low")
                && properties.get("east").equals("none") && properties.get("west").equals("none")) { straight = candidate; break; }
        }
        if (straight == null) throw new IllegalStateException("Native straight wall unavailable");
        StringJoiner cases = new StringJoiner(",", "[", "]");
        Object stair = blocks.get("minecraft:oak_stairs");
        StringJoiner result = new StringJoiner(",", "{", "}"), panes = new StringJoiner(",", "[", "]"), stairs = new StringJoiner(",", "[", "]");
        int count = 0;
        for (var entry : blocks.entrySet()) {
            Object value = entry.getValue(), defaultState = block.getMethod("o").invoke(value);
            Object definition = block.getMethod(classes[8]).invoke(value);
            List<?> states = (List<?>) definition.getClass().getMethod("a").invoke(definition);
            if (bars.getClass().isInstance(value)) panes.add(quote(entry.getKey()));
            if (stair.getClass().isInstance(value)) stairs.add(quote(entry.getKey()));
            Map<String, Long> masks = new TreeMap<>();
            long defaultMask = -1;
            for (Object candidate : states) {
                long mask = 0;
                for (int side = 0; side < 4; side++) {
                    boolean[] without = { (Boolean) fenceConnect.invoke(oak, candidate, false, directions[side]),
                        (Boolean) fenceConnect.invoke(nether, candidate, false, directions[side]),
                        (Boolean) paneConnect.invoke(bars, candidate, false) };
                    boolean[] with = { (Boolean) fenceConnect.invoke(oak, candidate, true, directions[side]),
                        (Boolean) fenceConnect.invoke(nether, candidate, true, directions[side]),
                        (Boolean) paneConnect.invoke(bars, candidate, true) };
                    boolean sturdy = false;
                    reads[0] = false;
                    if (!Arrays.equals(without, with)) sturdy = (Boolean) support.invoke(candidate, probe, zero, directions[(side + 2) % 4]);
                    for (int group = 0; group < 3; group++) {
                        int bit = side + group * 4;
                        if (reads[0] && without[group] != with[group]) mask |= 1 << (bit + 12);
                        if (without[group] == with[group] ? without[group] : sturdy) mask |= 1 << bit;
                    }
                    boolean wallWithout = (Boolean) wallConnect.invoke(wall, candidate, false, directions[(side + 2) % 4]);
                    boolean wallWith = (Boolean) wallConnect.invoke(wall, candidate, true, directions[(side + 2) % 4]);
                    reads[0] = false;
                    boolean wallSturdy = wallWithout != wallWith && (Boolean) support.invoke(candidate, probe, zero, directions[(side + 2) % 4]);
                    if (wallWithout == wallWith ? wallWithout : wallSturdy) mask |= 1L << (24 + side);
                    if (reads[0] && wallWithout != wallWith) mask |= 1L << (28 + side);
                }
                reads[0] = false;
                Object collisionShape = collision.invoke(candidate, probe, zero);
                Object below = face.invoke(collisionShape, down);
                Object full = wallUpdate.invoke(wall, wallProbe, wallDefault, zero, candidate, true, true, true, true);
                Map<String, String> fullValues = values(full);
                for (int side = 0; side < 4; side++) if (fullValues.get(names[side]).equals("tall")) mask |= 1L << (32 + side);
                if ((Boolean) wallPost.invoke(wall, straight, candidate, below)) mask |= 1L << 36;
                if (wall.getClass().isInstance(value) && values(candidate).get("up").equals("true")) mask |= 1L << 37;
                if (reads[0] || (Boolean) hasOffset.invoke(candidate) && !(Boolean) emptyShape.invoke(collisionShape)) mask |= 1L << 38;
                if (entry.getKey().matches("minecraft:(air|stone|oak_slab|oak_stairs|cobblestone_wall|oak_fence_gate|glass_pane|iron_bars|torch|shulker_box|moving_piston|bamboo|pointed_dripstone)")) {
                    StringJoiner results = new StringJoiner(",", "[", "]");
                    for (int connections = 0; connections < 16; connections++) {
                        Object nativeState = wallUpdate.invoke(wall, wallProbe, wallDefault, zero, candidate,
                            (connections & 1) != 0, (connections & 2) != 0, (connections & 4) != 0, (connections & 8) != 0);
                        results.add(quote(properties(nativeState)));
                    }
                    cases.add("{\"above\":" + quote(entry.getKey() + (properties(candidate).isEmpty() ? "" : "[" + properties(candidate) + "]"))
                        + ",\"dynamic\":" + ((mask & (1L << 38)) != 0) + ",\"results\":" + results + "}");
                }
                masks.put(properties(candidate), mask);
                if (candidate.equals(defaultState)) defaultMask = mask;
                count++;
            }
            if (defaultMask < 0) throw new IllegalStateException("Default state unavailable");
            StringJoiner variants = new StringJoiner(",", "{", "}");
            for (var variant : masks.entrySet()) if (variant.getValue() != defaultMask) variants.add(quote(variant.getKey()) + ":" + variant.getValue());
            result.add(quote(entry.getKey()) + ":{\"mask\":" + defaultMask + ",\"variants\":" + variants + "}");
        }
        Class.forName(classes[1]).getMethod("a", String.class).invoke(null,
            "HORIZONTAL_PROFILE={\"states\":" + count + ",\"blocks\":" + result + ",\"panes\":" + panes + ",\"stairs\":" + stairs + "}");
        Class.forName(classes[1]).getMethod("a", String.class).invoke(null, "WALL_CASES=" + cases);
    }
}
