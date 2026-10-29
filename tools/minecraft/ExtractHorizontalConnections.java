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
        Object oak = blocks.get("minecraft:oak_fence"), nether = blocks.get("minecraft:nether_brick_fence"), bars = blocks.get("minecraft:iron_bars");
        Method fenceConnect = Arrays.stream(oak.getClass().getMethods()).filter(method -> method.getReturnType() == boolean.class
            && method.getParameterCount() == 3 && method.getParameterTypes()[0] == state
            && method.getParameterTypes()[1] == boolean.class && method.getParameterTypes()[2].isEnum()).findFirst().orElseThrow();
        Method paneConnect = Arrays.stream(bars.getClass().getMethods()).filter(method -> method.getReturnType() == boolean.class
            && Arrays.equals(method.getParameterTypes(), new Class<?>[] { state, boolean.class })).findFirst().orElseThrow();
        Class<?> direction = fenceConnect.getParameterTypes()[2];
        Object[] directions = new Object[4];
        String[] names = { "north", "east", "south", "west" };
        for (Object value : direction.getEnumConstants()) {
            for (int side = 0; side < 4; side++) if (value.toString().equals(names[side])) directions[side] = value;
        }
        Object fenceTag = null, woodTag = null;
        for (Field field : Class.forName(classes[7]).getFields()) {
            if (!Modifier.isStatic(field.getModifiers())) continue;
            Object value = field.get(null);
            if (value == null) continue;
            if (value.toString().endsWith("/ minecraft:fences]")) fenceTag = value;
            if (value.toString().endsWith("/ minecraft:wooden_fences]")) woodTag = value;
        }
        if (fenceTag == null || woodTag == null) throw new IllegalStateException("Fence tags unavailable");
        Set<String> wooden = new HashSet<>(Arrays.asList(args[1].split(",")));
        Method holder = Arrays.stream(block.getMethods()).filter(method -> method.getParameterCount() == 0
            && Arrays.stream(method.getReturnType().getDeclaredMethods()).anyMatch(candidate -> candidate.getParameterCount() == 1
                && candidate.getParameterTypes()[0] == Collection.class)).findFirst().orElseThrow();
        for (var entry : blocks.entrySet()) {
            if (!entry.getKey().endsWith("_fence")) continue;
            Object value = holder.invoke(entry.getValue());
            Method bind = Arrays.stream(value.getClass().getDeclaredMethods()).filter(method -> method.getParameterCount() == 1
                && method.getParameterTypes()[0] == Collection.class).findFirst().orElseThrow();
            bind.setAccessible(true);
            bind.invoke(value, wooden.contains(entry.getKey()) ? List.of(fenceTag, woodTag) : List.of(fenceTag));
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
        StringJoiner result = new StringJoiner(",", "{", "}"), panes = new StringJoiner(",", "[", "]");
        int count = 0;
        for (var entry : blocks.entrySet()) {
            Object value = entry.getValue(), defaultState = block.getMethod("o").invoke(value);
            Object definition = block.getMethod(classes[8]).invoke(value);
            List<?> states = (List<?>) definition.getClass().getMethod("a").invoke(definition);
            if (bars.getClass().isInstance(value)) panes.add(quote(entry.getKey()));
            Map<String, Integer> masks = new TreeMap<>();
            int defaultMask = -1;
            for (Object candidate : states) {
                int mask = 0;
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
            "HORIZONTAL_PROFILE={\"states\":" + count + ",\"blocks\":" + result + ",\"panes\":" + panes + "}");
    }
}
