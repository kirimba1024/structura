package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;

public final class ExtractBlockSupport {
    static String quote(Object value) {
        return "\"" + value.toString().replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
    }

    static String properties(Object state) {
        String text = state.toString();
        if (!text.contains("[")) return "";
        String[] values = text.substring(text.indexOf('[') + 1, text.length() - 1).split(",");
        Arrays.sort(values);
        return String.join(",", values);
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
        Method support = Arrays.stream(state.getMethods()).filter(method -> method.getReturnType() == boolean.class
            && method.getParameterCount() == 3 && method.getParameterTypes()[1] == position && method.getParameterTypes()[2].isEnum())
            .findFirst().orElseThrow();
        Class<?> getter = support.getParameterTypes()[0], direction = support.getParameterTypes()[2];
        Method centerSupport = Arrays.stream(state.getMethods()).filter(method -> method.getReturnType() == boolean.class
            && method.getParameterCount() == 4 && method.getParameterTypes()[0] == getter && method.getParameterTypes()[1] == position
            && method.getParameterTypes()[2] == direction && method.getParameterTypes()[3].isEnum()).findFirst().orElseThrow();
        Object center = Arrays.stream(centerSupport.getParameterTypes()[3].getEnumConstants())
            .filter(value -> value.toString().equals("CENTER")).findFirst().orElseThrow();
        Object empty = Class.forName(names[6]).getField("a").get(null);
        Object zero = position.getConstructor(int.class, int.class, int.class).newInstance(0, 0, 0);
        Object[] directions = new Object[6];
        String[] labels = {"north", "east", "south", "west", "up", "down"};
        for (Object value : direction.getEnumConstants()) {
            for (int index = 0; index < labels.length; index++) if (value.toString().equals(labels[index])) directions[index] = value;
        }
        boolean[] reads = {false};
        Object probe = Proxy.newProxyInstance(getter.getClassLoader(), new Class<?>[] {getter}, (proxy, method, arguments) -> {
            if (method.getDeclaringClass() != Object.class) reads[0] = true;
            return method.invoke(empty, arguments);
        });
        Method solid = state.getMethod("e"), liquid = state.getMethod("k"), opaque = state.getMethod("i", getter, position);
        Method collision = state.getMethod("k", getter, position);
        Method luminance = state.getMethod("h"), motionBlocking = state.getMethod("d");
        Method fullFace = block.getMethod("a", collision.getReturnType(), direction);
        Object seaPickle = blocks.get("minecraft:sea_pickle");
        Method seaPickleSupport = seaPickle.getClass().getDeclaredMethod("b", state, getter, position);
        seaPickleSupport.setAccessible(true);
        StringJoiner profile = new StringJoiner(",", "{", "}");
        int count = 0;
        for (var entry : blocks.entrySet()) {
            Object defaultState = block.getMethod("o").invoke(entry.getValue());
            Object definition = block.getMethod(names[8]).invoke(entry.getValue());
            Map<String, Long> masks = new TreeMap<>();
            long defaultMask = -1;
            for (Object candidate : (List<?>) definition.getClass().getMethod("a").invoke(definition)) {
                long mask = 0;
                for (int index = 0; index < 6; index++) {
                    reads[0] = false;
                    if ((Boolean) support.invoke(candidate, probe, zero, directions[index])) mask |= 1L << index;
                    if (reads[0]) mask |= 1L << (9 + index);
                    reads[0] = false;
                    if ((Boolean) centerSupport.invoke(candidate, probe, zero, directions[index], center)) mask |= 1L << (16 + index);
                    if (reads[0]) mask |= 1L << (22 + index);
                    reads[0] = false;
                    if ((Boolean) fullFace.invoke(null, collision.invoke(candidate, probe, zero), directions[index])) mask |= 1L << (28 + index);
                    if (reads[0]) mask |= 1L << (34 + index);
                }
                if ((Boolean) solid.invoke(candidate)) mask |= 1L << 6;
                if ((Boolean) liquid.invoke(candidate)) mask |= 1L << 7;
                int light = (Integer) luminance.invoke(candidate);
                if (light < 0 || light > 15) throw new IllegalStateException("Invalid native luminance");
                mask |= (1L << 44) | ((long) light << 40);
                mask |= (1L << 46) | ((Boolean) motionBlocking.invoke(candidate) ? 1L << 45 : 0);
                reads[0] = false;
                if ((Boolean) opaque.invoke(candidate, probe, zero)) mask |= 1L << 8;
                if (reads[0]) mask |= 1L << 15;
                reads[0] = false;
                boolean acceptsSeaPickle = (Boolean) seaPickleSupport.invoke(seaPickle, candidate, probe, zero);
                boolean sturdyTop = (mask & ((1L << 4) | (1L << 13))) == (1L << 4);
                if (acceptsSeaPickle) mask |= 1L << 47;
                if (reads[0] && !sturdyTop) mask |= 1L << 48;
                mask |= 1L << 49;
                masks.put(properties(candidate), mask);
                if (candidate.equals(defaultState)) defaultMask = mask;
                count++;
            }
            if (defaultMask < 0) throw new IllegalStateException("Missing default state for " + entry.getKey());
            StringJoiner variants = new StringJoiner(",", "{", "}");
            for (var variant : masks.entrySet()) if (variant.getValue() != defaultMask) variants.add(quote(variant.getKey()) + ":" + variant.getValue());
            profile.add(quote(entry.getKey()) + ":{\"mask\":" + defaultMask + ",\"variants\":" + variants + "}");
        }
        Class.forName(names[1]).getMethod("a", String.class).invoke(null, "SUPPORT_PROFILE={\"states\":" + count + ",\"blocks\":" + profile + "}");
    }
}
