package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;

public final class ExtractModelLighting {
    private static final Map<String, Object> BLOCKS = new TreeMap<>();
    private static Class<?> state, position, direction, view;
    private static Method x, y, z;

    private static Object block(String name, String properties) throws Exception {
        Object value = Objects.requireNonNull(BLOCKS.get(name), name);
        Object definition = value.getClass().getMethod("l").invoke(value);
        for (Object candidate : (List<?>) definition.getClass().getMethod("a").invoke(definition)) {
            if (ExtractBlockSupport.properties(candidate).equals(properties)) return candidate;
        }
        throw new IllegalArgumentException(name + "[" + properties + "]");
    }

    private static String capture(String name, String properties, boolean upper, String gradient, boolean sky) throws Exception {
        Object modelState = block(name, properties);
        Object air = block("minecraft:air", "");
        Object east = Arrays.stream(direction.getEnumConstants()).filter(value -> value.toString().equals("east")).findFirst().orElseThrow();
        Object zero = position.getConstructor(int.class, int.class, int.class).newInstance(0, 0, 0);
        Object world = Proxy.newProxyInstance(view.getClassLoader(), new Class<?>[] {view}, (proxy, method, arguments) -> {
            if (method.getDeclaringClass() == Object.class) return switch (method.getName()) {
                case "toString" -> "Native model-light fixture";
                case "hashCode" -> System.identityHashCode(proxy);
                case "equals" -> proxy == arguments[0];
                default -> throw new UnsupportedOperationException(method.toString());
            };
            if (method.getReturnType() == state) {
                Object point = arguments[0];
                return (int) x.invoke(point) == 0 && (int) y.invoke(point) == 0 && (int) z.invoke(point) == 0 ? modelState : air;
            }
            if (method.getReturnType() == float.class && arguments[0].getClass() == direction) return 1f;
            if (method.getReturnType() == int.class && arguments.length == 2 && arguments[0].getClass().getName().equals("ddf")) {
                Object point = arguments[1];
                int coordinate = gradient.equals("z") ? (int) z.invoke(point) : (int) y.invoke(point);
                int level = gradient.equals("constant") ? 9 : coordinate == 1 ? 15 : 0;
                boolean skylight = ((Enum<?>) arguments[0]).ordinal() == 0;
                return sky == skylight ? level : 0;
            }
            if (method.getName().equals("b") && arguments.length == 2 && position.isInstance(arguments[0]) && arguments[1] instanceof Integer) {
                Object point = arguments[0];
                int coordinate = gradient.equals("z") ? (int) z.invoke(point) : (int) y.invoke(point);
                int level = gradient.equals("constant") ? 9 : coordinate == 1 ? 15 : 0;
                return sky ? level << 20 : level << 4;
            }
            throw new UnsupportedOperationException("Unexpected native lighting read: " + method);
        });
        Class<?> renderer = Class.forName("gfv"), colors = Class.forName("fhq");
        Object instance = renderer.getConstructor(colors).newInstance(new Object[] {null});
        float lo = upper ? 0.5f : 0, hi = upper ? 1 : 0.5f;
        float[][] points = {{1,lo,1}, {1,lo,0}, {1,hi,0}, {1,hi,1}};
        int[] vertices = new int[32];
        for (int corner = 0; corner < 4; corner++) for (int axis = 0; axis < 3; axis++) {
            vertices[corner * 8 + axis] = Float.floatToRawIntBits(points[corner][axis]);
        }
        float[] dimensions = new float[12];
        BitSet flags = new BitSet(3);
        Method measure = renderer.getDeclaredMethod("a", view, state, position, int[].class, direction, float[].class, BitSet.class);
        measure.setAccessible(true);
        measure.invoke(instance, world, modelState, zero, vertices, east, dimensions, flags);
        Class<?> calculator = Class.forName("gfv$b");
        Constructor<?> constructor = calculator.getDeclaredConstructor();
        constructor.setAccessible(true);
        Object ambient = constructor.newInstance();
        Method calculate = calculator.getDeclaredMethod("a", view, state, position, direction, float[].class, BitSet.class, boolean.class);
        calculate.setAccessible(true);
        calculate.invoke(ambient, world, modelState, zero, east, dimensions, flags, true);
        Field samples = calculator.getDeclaredField("b");
        samples.setAccessible(true);
        int[] light = (int[]) samples.get(ambient);
        StringJoiner output = new StringJoiner(",", "[", "]");
        for (int sample : light) output.add(Integer.toString(sky ? sample >> 16 & 255 : sample & 255));
        return "{\"block\":" + ExtractBlockSupport.quote(name) + ",\"properties\":" + ExtractBlockSupport.quote(properties)
            + ",\"upper\":" + upper + ",\"gradient\":" + ExtractBlockSupport.quote(gradient) + ",\"sky\":" + sky + ",\"light_240\":" + output + "}";
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> block = Class.forName("dfy");
        state = Class.forName("dtc"); position = Class.forName("jd"); direction = Class.forName("ji"); view = Class.forName("dbz");
        x = position.getMethod("u"); y = position.getMethod("v"); z = position.getMethod("w");
        for (Field field : Class.forName("dga").getFields()) if (field.getType() == block && Modifier.isStatic(field.getModifiers())) {
            Object value = field.get(null);
            BLOCKS.put(value.toString().replace("Block{", "").replace("}", ""), value);
        }
        StringJoiner rows = new StringJoiner(",", "[", "]");
        for (boolean upper : new boolean[] {false, true}) for (boolean sky : new boolean[] {false, true}) {
            for (String gradient : List.of("z", "y", "constant")) {
                rows.add(capture("minecraft:stone_slab", "type=" + (upper ? "top" : "bottom") + ",waterlogged=false", upper, gradient, sky));
            }
        }
        Class.forName("akt").getMethod("a", String.class).invoke(null, "MODEL_LIGHTING={\"minecraft\":\"1.21.1\",\"rows\":" + rows + "}");
    }
}
