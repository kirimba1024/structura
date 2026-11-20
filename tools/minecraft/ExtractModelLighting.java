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

    private static String corners(String name, String face, int center, int outside, int sides) throws Exception {
        Object modelState = block(name, ""), air = block("minecraft:air", "");
        Object normal = Arrays.stream(direction.getEnumConstants()).filter(value -> value.toString().equals(face)).findFirst().orElseThrow();
        int nx = (Integer)direction.getMethod("j").invoke(normal), ny = (Integer)direction.getMethod("k").invoke(normal), nz = (Integer)direction.getMethod("l").invoke(normal);
        Object zero = position.getConstructor(int.class, int.class, int.class).newInstance(0, 0, 0);
        Object world = Proxy.newProxyInstance(view.getClassLoader(), new Class<?>[]{view}, (proxy, method, arguments) -> {
            if (method.getDeclaringClass() == Object.class) return switch (method.getName()) {
                case "toString" -> "Native zero-light corners";
                case "hashCode" -> System.identityHashCode(proxy);
                case "equals" -> proxy == arguments[0];
                default -> throw new UnsupportedOperationException(method.toString());
            };
            if (method.getReturnType() == state) {
                Object point = arguments[0];
                return (int)x.invoke(point) == 0 && (int)y.invoke(point) == 0 && (int)z.invoke(point) == 0 ? modelState : air;
            }
            if (method.getReturnType() == float.class && arguments[0].getClass() == direction) return 1f;
            Object point = arguments.length == 2 && arguments[0].getClass().getName().equals("ddf") ? arguments[1] : arguments[0];
            int px = (Integer)x.invoke(point), py = (Integer)y.invoke(point), pz = (Integer)z.invoke(point);
            int light = px == 0 && py == 0 && pz == 0 ? center : px == nx && py == ny && pz == nz ? outside : sides;
            if (method.getReturnType() == int.class && arguments.length == 2 && arguments[0].getClass().getName().equals("ddf"))
                return ((Enum<?>)arguments[0]).ordinal() == 0 ? light >> 4 : light & 15;
            if (method.getName().equals("b") && arguments.length == 2 && position.isInstance(arguments[0]) && arguments[1] instanceof Integer)
                return (light >> 4) << 20 | (light & 15) << 4;
            throw new UnsupportedOperationException("Unexpected native corner read: " + method);
        });
        int axis = nx != 0 ? 0 : ny != 0 ? 1 : 2, first = axis == 0 ? 1 : 0, second = axis == 2 ? 1 : 2;
        int[] vertices = new int[32];
        for (int corner = 0; corner < 4; corner++) {
            float[] point = new float[3]; point[axis] = nx + ny + nz > 0 ? 1 : 0;
            point[first] = corner == 1 || corner == 2 ? 1 : 0; point[second] = corner >= 2 ? 1 : 0;
            for (int coordinate = 0; coordinate < 3; coordinate++) vertices[corner * 8 + coordinate] = Float.floatToRawIntBits(point[coordinate]);
        }
        Class<?> renderer = Class.forName("gfv"), calculator = Class.forName("gfv$b");
        Object instance = renderer.getConstructor(Class.forName("fhq")).newInstance(new Object[]{null});
        float[] dimensions = new float[12]; BitSet flags = new BitSet(3);
        Method measure = renderer.getDeclaredMethod("a", view, state, position, int[].class, direction, float[].class, BitSet.class); measure.setAccessible(true);
        measure.invoke(instance, world, modelState, zero, vertices, normal, dimensions, flags);
        if (!flags.get(0)) throw new IllegalStateException("Native cube boundary missing");
        Constructor<?> constructor = calculator.getDeclaredConstructor(); constructor.setAccessible(true); Object ambient = constructor.newInstance();
        Method calculate = calculator.getDeclaredMethod("a", view, state, position, direction, float[].class, BitSet.class, boolean.class); calculate.setAccessible(true);
        calculate.invoke(ambient, world, modelState, zero, normal, dimensions, flags, true);
        Field samples = calculator.getDeclaredField("b"); samples.setAccessible(true);
        int[] light = (int[])samples.get(ambient); StringJoiner sky = new StringJoiner(",", "[", "]"), emitted = new StringJoiner(",", "[", "]");
        for (int sample : light) { sky.add(Integer.toString(sample >> 16 & 255)); emitted.add(Integer.toString(sample & 255)); }
        return "{\"block\":" + ExtractBlockSupport.quote(name) + ",\"face\":" + ExtractBlockSupport.quote(face)
            + ",\"center\":" + center + ",\"outside\":" + outside + ",\"sides\":" + sides + ",\"sky_240\":" + sky + ",\"block_240\":" + emitted + "}";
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
        if (args.length == 1 && args[0].equals("corners")) {
            for (String name : List.of("minecraft:ice", "minecraft:stone")) for (String face : List.of("west", "east", "down", "up", "north", "south"))
                for (int[] lights : new int[][]{{0, 240, 0}, {0, 15, 0}, {0, 165, 0}, {240, 0, 0}, {0, 240, 15}, {0, 0, 240}, {0, 0, 0}})
                    rows.add(corners(name, face, lights[0], lights[1], lights[2]));
        } else {
            for (boolean upper : new boolean[] {false, true}) for (boolean sky : new boolean[] {false, true}) {
                for (String gradient : List.of("z", "y", "constant")) {
                    rows.add(capture("minecraft:stone_slab", "type=" + (upper ? "top" : "bottom") + ",waterlogged=false", upper, gradient, sky));
                }
            }
        }
        Class.forName("akt").getMethod("a", String.class).invoke(null, "MODEL_LIGHTING={\"minecraft\":\"1.21.1\",\"rows\":" + rows + "}");
    }
}
