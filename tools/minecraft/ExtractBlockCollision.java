package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;

public final class ExtractBlockCollision {
    private static String boxes(Object shape, Method visit) throws Exception {
        List<String> boxes = new ArrayList<>();
        Class<?> consumer = visit.getParameterTypes()[0];
        Object sink = Proxy.newProxyInstance(consumer.getClassLoader(), new Class<?>[] {consumer}, (proxy, method, values) -> {
            boxes.add(Arrays.toString(values));
            return null;
        });
        visit.invoke(shape, sink);
        Collections.sort(boxes);
        return "[" + String.join(",", boxes) + "]";
    }

    public static void main(String[] args) throws Exception {
        String[] names = args[0].split(",");
        Class.forName(names[0]).getMethod("a").invoke(null);
        Class.forName(names[1]).getMethod("a").invoke(null);
        Class<?> block = Class.forName(names[2]), state = Class.forName(names[4]), position = Class.forName(names[5]);
        Method support = Arrays.stream(state.getMethods()).filter(method -> method.getReturnType() == boolean.class
            && method.getParameterCount() == 3 && method.getParameterTypes()[1] == position && method.getParameterTypes()[2].isEnum())
            .findFirst().orElseThrow();
        Class<?> getter = support.getParameterTypes()[0];
        Class<?> shape = state.getMethod("k", getter, position).getReturnType();
        Method collision = Arrays.stream(state.getMethods()).filter(method -> method.getName().equals("b") && method.getReturnType() == shape
            && method.getParameterCount() == 3 && method.getParameterTypes()[0] == getter && method.getParameterTypes()[1] == position)
            .findFirst().orElseThrow();
        Class<?> context = collision.getParameterTypes()[2];
        Method visit = Arrays.stream(shape.getMethods()).filter(method -> method.getName().equals("b")
            && method.getParameterCount() == 1 && method.getParameterTypes()[0].isInterface()).findFirst().orElseThrow();
        Method hasOffset = state.getMethod("q");
        Object emptyWorld = Class.forName(names[6]).getField("a").get(null), emptyContext = context.getMethod("a").invoke(null);
        Object zero = position.getConstructor(int.class, int.class, int.class).newInstance(0, 0, 0);
        boolean[] reads = {false};
        Object worldProbe = Proxy.newProxyInstance(getter.getClassLoader(), new Class<?>[] {getter}, (proxy, method, values) -> {
            reads[0] = true;
            return method.invoke(emptyWorld, values);
        });
        Object entityProbe = Proxy.newProxyInstance(context.getClassLoader(), new Class<?>[] {context}, (proxy, method, values) -> {
            reads[0] = true;
            return method.invoke(emptyContext, values);
        });

        Map<String, Object> blocks = new TreeMap<>();
        for (Field field : Class.forName(names[3]).getFields()) {
            if (field.getType() == block && Modifier.isStatic(field.getModifiers())) {
                Object value = field.get(null);
                blocks.put(value.toString().replace("Block{", "").replace("}", ""), value);
            }
        }
        Map<String, Integer> shapes = new LinkedHashMap<>();
        shapes.put("[]", 0);
        shapes.put("[[0.0, 0.0, 0.0, 1.0, 1.0, 1.0]]", 1);
        StringJoiner rules = new StringJoiner(",", "{", "}");
        int states = 0, contextual = 0;
        for (var entry : blocks.entrySet()) {
            boolean concreteEntityContext = entry.getKey().equals("minecraft:powder_snow");
            Object fallback = block.getMethod("o").invoke(entry.getValue());
            Object definition = block.getMethod(names[8]).invoke(entry.getValue());
            Map<String, Integer> variants = new TreeMap<>();
            Integer base = null;
            for (Object candidate : (List<?>) definition.getClass().getMethod("a").invoke(definition)) {
                reads[0] = false;
                String value = boxes(collision.invoke(candidate, worldProbe, zero, entityProbe), visit);
                int shapeID = -1;
                if (!reads[0] && !concreteEntityContext && (value.equals("[]") || !(Boolean) hasOffset.invoke(candidate))) {
                    shapeID = shapes.computeIfAbsent(value, key -> shapes.size());
                } else {
                    contextual++;
                }
                if (candidate.equals(fallback)) base = shapeID;
                variants.put(ExtractBlockSupport.properties(candidate), shapeID);
                states++;
            }
            if (base == null) throw new IllegalStateException("Missing default state for " + entry.getKey());
            StringJoiner overrides = new StringJoiner(",", "{", "}");
            for (var variant : variants.entrySet()) {
                if (!variant.getValue().equals(base)) overrides.add(ExtractBlockSupport.quote(variant.getKey()) + ":" + variant.getValue());
            }
            rules.add(ExtractBlockSupport.quote(entry.getKey()) + ":{\"base\":" + base + ",\"variants\":" + overrides + "}");
        }
        Class.forName(names[1]).getMethod("a", String.class).invoke(null, "COLLISION_PROFILE={\"states\":" + states
            + ",\"contextual\":" + contextual + ",\"shapes\":[" + String.join(",", shapes.keySet()) + "],\"blocks\":" + rules + "}");
    }
}
