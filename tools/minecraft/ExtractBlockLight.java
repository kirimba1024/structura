package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;

public final class ExtractBlockLight {
    private record Face(Object shape, int axis, long[] bits) {}

    private static String numbers(long[] values) {
        StringJoiner result = new StringJoiner(",", "[", "]");
        for (long value : values) result.add(Long.toUnsignedString(value));
        return result.toString();
    }

    private static long[] coverage(Object shape, int axis) throws Exception {
        Class<?> consumer = Arrays.stream(shape.getClass().getMethods())
            .filter(method -> method.getName().equals("b") && method.getParameterCount() == 1 && method.getParameterTypes()[0].isInterface())
            .map(method -> method.getParameterTypes()[0]).findFirst().orElseThrow();
        long[] bits = new long[4];
        int first = axis == 0 ? 1 : 0, second = axis == 2 ? 1 : 2;
        Object boxes = Proxy.newProxyInstance(consumer.getClassLoader(), new Class<?>[]{consumer}, (proxy, method, values) -> {
            if (method.getDeclaringClass() == Object.class) throw new UnsupportedOperationException(method.toString());
            if (values.length != 6) throw new IllegalStateException("Unexpected native light shape");
            int[] bounds = new int[4];
            int[] indices = {first, second, first + 3, second + 3};
            for (int i = 0; i < 4; i++) {
                double value = ((Number)values[indices[i]]).doubleValue() * 16;
                bounds[i] = (int)Math.round(value);
                if (Math.abs(value - bounds[i]) > 1e-7 || bounds[i] < 0 || bounds[i] > 16)
                    throw new IllegalStateException("Native light face is outside the exact sixteenth grid");
            }
            for (int v = bounds[1]; v < bounds[3]; v++) for (int u = bounds[0]; u < bounds[2]; u++) {
                int bit = v * 16 + u;
                bits[bit >> 6] |= 1L << (bit & 63);
            }
            return null;
        });
        shape.getClass().getMethod("b", consumer).invoke(shape, boxes);
        return bits;
    }

    public static void main(String[] args) throws Exception {
        String[] names = args[0].split(",");
        Class.forName(names[0]).getMethod("a").invoke(null);
        Class.forName(names[1]).getMethod("a").invoke(null);
        Class<?> block = Class.forName(names[2]), state = Class.forName(names[4]), position = Class.forName(names[5]);
        Method support = Arrays.stream(state.getMethods()).filter(method -> method.getReturnType() == boolean.class
            && method.getParameterCount() == 3 && method.getParameterTypes()[1] == position && method.getParameterTypes()[2].isEnum())
            .findFirst().orElseThrow();
        Class<?> getter = support.getParameterTypes()[0], direction = support.getParameterTypes()[2];
        Method opacity = state.getMethod("b", getter, position), luminance = state.getMethod("h");
        Method face = Class.forName(args[1]).getMethod("a", getter, position, state, direction);
        Class<?> shape = face.getReturnType();
        Class<?> consumer = Arrays.stream(shape.getMethods())
            .filter(method -> method.getName().equals("b") && method.getParameterCount() == 1 && method.getParameterTypes()[0].isInterface())
            .map(method -> method.getParameterTypes()[0]).findFirst().orElseThrow();
        Method occludes = consumer.getEnclosingClass().getMethod("b", shape, shape);
        Object empty = Class.forName(names[6]).getField("a").get(null);
        Object zero = position.getConstructor(int.class, int.class, int.class).newInstance(0, 0, 0);
        boolean[] reads = {false};
        Object probe = Proxy.newProxyInstance(getter.getClassLoader(), new Class<?>[]{getter}, (proxy, method, values) -> {
            if (method.getDeclaringClass() != Object.class) reads[0] = true;
            return method.invoke(empty, values);
        });
        Object[] directions = new Object[6];
        String[] labels = {"west", "east", "down", "up", "north", "south"};
        for (Object value : direction.getEnumConstants())
            for (int i = 0; i < labels.length; i++) if (value.toString().equals(labels[i])) directions[i] = value;
        Map<String, Object> blocks = new TreeMap<>();
        for (Field field : Class.forName(names[3]).getFields()) if (field.getType() == block && Modifier.isStatic(field.getModifiers())) {
            Object value = field.get(null);
            blocks.put(value.toString().replace("Block{", "").replace("}", ""), value);
        }
        Map<String, Integer> shapeIDs = new LinkedHashMap<>(), propertyIDs = new LinkedHashMap<>();
        List<Face> faces = new ArrayList<>();
        Map<String, Face> nativeFaces = new TreeMap<>();
        List<String> properties = new ArrayList<>();
        StringJoiner rules = new StringJoiner(",", "{", "}");
        int count = 0, unknown = 0;
        for (var entry : blocks.entrySet()) {
            Object defaultState = block.getMethod("o").invoke(entry.getValue());
            Object definition = block.getMethod(names[8]).invoke(entry.getValue());
            Map<String, Integer> variants = new TreeMap<>();
            int base = -2;
            for (Object candidate : (List<?>)definition.getClass().getMethod("a").invoke(definition)) {
                reads[0] = false;
                int blocked = (Integer)opacity.invoke(candidate, probe, zero), emitted = (Integer)luminance.invoke(candidate);
                if (blocked < 0 || blocked > 15 || emitted < 0 || emitted > 15) throw new IllegalStateException("Invalid native light value");
                int[] ids = new int[8]; ids[0] = blocked; ids[1] = emitted;
                for (int i = 0; i < 6; i++) {
                    Object value = face.invoke(null, probe, zero, candidate, directions[i]);
                    long[] mask = coverage(value, i / 2);
                    String key = numbers(mask);
                    if (!shapeIDs.containsKey(key)) { shapeIDs.put(key, shapeIDs.size()); faces.add(new Face(value, i / 2, mask)); }
                    ids[i + 2] = shapeIDs.get(key);
                    nativeFaces.putIfAbsent((i / 2) + ":" + key, new Face(value, i / 2, mask));
                }
                int id = -1;
                if (!reads[0]) {
                    String key = Arrays.toString(ids).replace(" ", "");
                    if (!propertyIDs.containsKey(key)) { propertyIDs.put(key, properties.size()); properties.add(key); }
                    id = propertyIDs.get(key);
                } else unknown++;
                variants.put(ExtractBlockSupport.properties(candidate), id);
                if (candidate.equals(defaultState)) base = id;
                count++;
            }
            if (base == -2) throw new IllegalStateException("Missing native default");
            StringJoiner changes = new StringJoiner(",", "{", "}");
            for (var value : variants.entrySet()) if (value.getValue() != base)
                changes.add(ExtractBlockSupport.quote(value.getKey()) + ":" + value.getValue());
            rules.add(ExtractBlockSupport.quote(entry.getKey()) + ":{\"base\":" + base + ",\"variants\":" + changes + "}");
        }
        int pairs = 0;
        for (Face first : nativeFaces.values()) for (Face second : nativeFaces.values()) if (first.axis == second.axis) {
            boolean full = true;
            for (int i = 0; i < 4; i++) full &= (first.bits[i] | second.bits[i]) == -1L;
            if ((Boolean)occludes.invoke(null, first.shape, second.shape) != full) throw new IllegalStateException("Native face union differs from its exact mask");
            pairs++;
        }
        StringJoiner masks = new StringJoiner(",", "[", "]");
        for (Face value : faces) masks.add(numbers(value.bits));
        Class.forName(names[1]).getMethod("a", String.class).invoke(null, "LIGHT_PROFILE={\"count\":" + count + ",\"unknown\":" + unknown
            + ",\"pairs\":" + pairs + ",\"shapes\":" + masks + ",\"properties\":[" + String.join(",", properties) + "],\"blocks\":" + rules + "}");
    }
}
