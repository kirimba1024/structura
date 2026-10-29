package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;

public final class ExtractStairShapes {
    static String quote(Object value) {
        return "\"" + value.toString().replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
    }

    static String properties(Object state) {
        String text = state.toString();
        if (!text.contains("[")) return "";
        String[] parts = text.substring(text.indexOf('[') + 1, text.length() - 1).split(",");
        Arrays.sort(parts);
        return String.join(",", parts);
    }

    public static void main(String[] args) throws Exception {
        String[] names = args[0].split(",");
        Class.forName(names[0]).getMethod("a").invoke(null);
        Class.forName(names[1]).getMethod("a").invoke(null);
        Class<?> block = Class.forName(names[2]), state = Class.forName(names[4]), position = Class.forName(names[5]);
        Map<String, Object> blocks = new TreeMap<>();
        for (Field field : Class.forName(names[3]).getFields()) {
            if (field.getType() == block && Modifier.isStatic(field.getModifiers())) {
                Object value = field.get(null);
                blocks.put(value.toString().replace("Block{", "").replace("}", ""), value);
            }
        }
        Object oak = blocks.get("minecraft:oak_stairs"), air = block.getMethod("o").invoke(blocks.get("minecraft:air"));
        Method shape = Arrays.stream(oak.getClass().getDeclaredMethods()).filter(method -> Modifier.isStatic(method.getModifiers())
            && method.getReturnType().isEnum() && method.getParameterCount() == 3
            && method.getParameterTypes()[0] == state && method.getParameterTypes()[2] == position).findFirst().orElseThrow();
        shape.setAccessible(true);
        Object definition = block.getMethod(names[8]).invoke(oak);
        List<?> states = (List<?>) definition.getClass().getMethod("a").invoke(definition);
        List<Object> targets = new ArrayList<>(), choices = new ArrayList<>();
        for (String half : List.of("bottom", "top")) for (String facing : List.of("north", "east", "south", "west")) {
            Object match = states.stream().filter(value -> {
                String props = properties(value);
                return props.contains("facing=" + facing) && props.contains("half=" + half)
                    && props.contains("shape=straight") && props.contains("waterlogged=false");
            }).findFirst().orElseThrow();
            targets.add(match);
        }
        choices.add(air); choices.addAll(targets);
        Constructor<?> makePosition = position.getConstructor(int.class, int.class, int.class);
        Object zero = makePosition.newInstance(0, 0, 0);
        Object[] offsets = {makePosition.newInstance(0, 0, -1), makePosition.newInstance(1, 0, 0),
            makePosition.newInstance(0, 0, 1), makePosition.newInstance(-1, 0, 0)};
        Object[] near = new Object[4];
        Class<?> getter = shape.getParameterTypes()[1];
        Object world = Proxy.newProxyInstance(getter.getClassLoader(), new Class<?>[] {getter}, (proxy, method, arguments) -> {
            if (method.getReturnType() == state && arguments.length == 1) {
                for (int side = 0; side < 4; side++) if (offsets[side].equals(arguments[0])) return near[side];
            }
            throw new IllegalStateException("Unexpected stair context read: " + method);
        });
        List<String> shapes = List.of("straight", "inner_left", "inner_right", "outer_left", "outer_right");
        StringBuilder results = new StringBuilder();
        for (Object target : targets) for (int code = 0; code < 6561; code++) {
            int remaining = code;
            for (int side = 0; side < 4; side++) { near[side] = choices.get(remaining % 9); remaining /= 9; }
            int result = shapes.indexOf(shape.invoke(null, target, world, zero).toString());
            if (result < 0) throw new IllegalStateException("Unknown native stair shape");
            results.append((char) ('0' + result));
        }
        StringJoiner identifiers = new StringJoiner(",", "[", "]"), kinds = new StringJoiner(",", "[", "]");
        for (Object target : targets) identifiers.add(quote("minecraft:oak_stairs[" + properties(target) + "]"));
        for (var entry : blocks.entrySet()) if (oak.getClass().isInstance(entry.getValue())) kinds.add(quote(entry.getKey()));
        Class.forName(names[1]).getMethod("a", String.class).invoke(null,
            "STAIR_PROFILE={\"states\":" + identifiers + ",\"kinds\":" + kinds + ",\"results\":" + quote(results) + "}");
    }
}
