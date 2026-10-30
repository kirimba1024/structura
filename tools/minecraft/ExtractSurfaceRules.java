package dev.structura.tools;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

public final class ExtractSurfaceRules {
    static String quote(String text) { return "\"" + text.replace("\\", "\\\\").replace("\"", "\\\"") + "\""; }

    static String layer(Object value) {
        String text = value.toString();
        for (String name : List.of("solid", "cutout_mipped", "cutout", "translucent", "tripwire")) {
            if (text.equals(name) || text.startsWith(name + ":") || text.startsWith("RenderType[" + name + ":")) return name;
        }
        throw new IllegalStateException("Unknown layer " + text);
    }

    static int skips(Object state, Object neighbor, Object[] directions, Method skip) throws Exception {
        int mask = 0;
        for (int side = 0; side < directions.length; side++) {
            if ((boolean) skip.invoke(state, neighbor, directions[side])) mask |= 1 << side;
        }
        return mask;
    }

    static Class<?> skipOwner(Class<?> type, Class<?> state, Class<?> direction) throws Exception {
        for (Class<?> current = type; current != null; current = current.getSuperclass()) {
            try { return current.getDeclaredMethod("a", state, state, direction).getDeclaringClass(); }
            catch (NoSuchMethodException ignored) { }
        }
        throw new NoSuchMethodException(type.getName());
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> blockType = Class.forName("dfy"), stateType = Class.forName("dtc"), directionType = Class.forName("ji");
        Class<?> layers = Class.forName("geu");
        layers.getMethod("a", boolean.class).invoke(null, true);
        Method layer = layers.getMethod("a", stateType), canOcclude = stateType.getMethod("p"), skip = stateType.getMethod("a", stateType, directionType);
        Object[] directions = new Object[6];
        String[] names = {"west", "east", "down", "up", "north", "south"};
        for (Object value : (Object[]) directionType.getMethod("values").invoke(null)) {
            String name = (String) directionType.getMethod("n").invoke(value);
            for (int i = 0; i < names.length; i++) if (names[i].equals(name)) directions[i] = value;
        }
        TreeMap<String, Object> blocks = new TreeMap<>();
        for (Field field : Class.forName("dga").getFields()) {
            if (Modifier.isStatic(field.getModifiers()) && blockType.isAssignableFrom(field.getType())) {
                Object block = field.get(null);
                blocks.put(block.toString().replace("Block{", "").replace("}", ""), block);
            }
        }
        StringBuilder out = new StringBuilder("{\"version\":\"1.21.1\",\"blocks\":[");
        int stateCount = 0, variations = 0, panePairs = 0;
        for (Map.Entry<String, Object> entry : blocks.entrySet()) {
            Object block = entry.getValue(), defaults = blockType.getMethod("o").invoke(block);
            String nativeLayer = layer(layer.invoke(null, defaults));
            boolean occludes = (boolean) canOcclude.invoke(defaults);
            int mask = skips(defaults, defaults, directions, skip);
            Object definition = blockType.getMethod("l").invoke(block);
            List<?> states = (List<?>) definition.getClass().getMethod("a").invoke(definition);
            StringBuilder differences = new StringBuilder();
            for (Object state : states) {
                stateCount++;
                if (!nativeLayer.equals(layer(layer.invoke(null, state))) || occludes != (boolean) canOcclude.invoke(state)) {
                    throw new IllegalStateException("State-dependent material or occlusion: " + state);
                }
                int self = skips(state, state, directions, skip), other = skips(state, defaults, directions, skip), reverse = skips(defaults, state, directions, skip);
                if (self != mask || other != mask || reverse != mask) {
                    if (!differences.isEmpty()) differences.append(',');
                    differences.append("{\"state\":").append(quote(state.toString())).append(",\"self\":").append(self).append(",\"default_neighbor\":").append(other).append(",\"default_source\":").append(reverse).append('}');
                    variations++;
                }
            }
            if (!differences.isEmpty()) {
                for (Object a : states) for (Object b : states) {
                    int expected = 12;
                    String first = a.toString(), second = b.toString();
                    for (int side : new int[]{0, 1, 4, 5}) {
                        if (first.contains(names[side] + "=true") && second.contains(names[side ^ 1] + "=true")) expected |= 1 << side;
                    }
                    int actual = skips(a, b, directions, skip);
                    if (actual != expected) throw new IllegalStateException("Unknown neighbor rule: " + a + " / " + b + ": " + actual + " != " + expected);
                    panePairs++;
                }
            }
            if (out.charAt(out.length() - 1) != '[') out.append(',');
            out.append("{\"id\":").append(quote(entry.getKey())).append(",\"layer\":").append(quote(nativeLayer))
                .append(",\"can_occlude\":").append(occludes).append(",\"skip_mask\":").append(mask).append(",\"variations\":[").append(differences).append("]}");
        }
        int crossPairs = 0;
        for (Map.Entry<String, Object> entry : blocks.entrySet()) {
            if (entry.getKey().equals("minecraft:water") || entry.getKey().equals("minecraft:lava")) continue;
            Object block = entry.getValue();
            if (skipOwner(block.getClass(), stateType, directionType) == blockType) continue;
            Object first = blockType.getMethod("o").invoke(block);
            for (Object other : blocks.values()) {
                if (block == other) continue;
                Object second = blockType.getMethod("o").invoke(other);
                int actual = skips(first, second, directions, skip);
                if (actual != 0) throw new IllegalStateException("Cross-block neighbor rule: " + block + " / " + other + ": " + actual);
                crossPairs++;
            }
        }
        out.append("],\"state_count\":").append(stateCount).append(",\"variation_count\":").append(variations)
            .append(",\"pane_pairs\":").append(panePairs).append(",\"cross_block_pairs\":").append(crossPairs).append('}');
        System.out.println("SURFACE_RULES=" + out);
    }
}
