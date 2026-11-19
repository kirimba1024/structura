package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;

public final class ExtractFluidCorners {
    private static final Class<?> BLOCK;
    private static final Class<?> STATE;
    private static final Class<?> POSITION;
    private static final Class<?> VIEW;
    private static final Class<?> FLUID;
    private static final Method X, Y, Z, GET_FLUID, FLUID_TYPE, HEIGHT, CORNER;
    private static final Constructor<?> POS;
    private static final Map<String, Object> BLOCKS = new TreeMap<>();
    private static final Object RENDERER;
    private static final Object AIR;

    static {
        try {
            Class.forName("ab").getMethod("a").invoke(null);
            Class.forName("akt").getMethod("a").invoke(null);
            BLOCK = Class.forName("dfy");
            STATE = Class.forName("dtc");
            POSITION = Class.forName("jd");
            VIEW = Class.forName("dbz");
            FLUID = Class.forName("epd");
            Class<?> renderer = Class.forName("gfu");
            RENDERER = renderer.getConstructor().newInstance();
            POS = POSITION.getConstructor(int.class, int.class, int.class);
            X = POSITION.getMethod("u"); Y = POSITION.getMethod("v"); Z = POSITION.getMethod("w");
            GET_FLUID = STATE.getMethod("u");
            FLUID_TYPE = Class.forName("epe").getMethod("a");
            HEIGHT = renderer.getDeclaredMethod("a", VIEW, FLUID, POSITION);
            CORNER = renderer.getDeclaredMethod("a", VIEW, FLUID, float.class, float.class, float.class, POSITION);
            HEIGHT.setAccessible(true); CORNER.setAccessible(true);
            for (Field field : Class.forName("dga").getFields()) {
                if (field.getType() == BLOCK && Modifier.isStatic(field.getModifiers())) {
                    Object block = field.get(null);
                    BLOCKS.put(block.toString().replace("Block{", "").replace("}", ""), block);
                }
            }
            AIR = state("minecraft:air", "");
        } catch (Exception error) {
            throw new ExceptionInInitializerError(error);
        }
    }

    private static Object state(String name, String properties) throws Exception {
        Object block = Objects.requireNonNull(BLOCKS.get(name), name);
        Object definition = BLOCK.getMethod("l").invoke(block);
        for (Object state : (List<?>) definition.getClass().getMethod("a").invoke(definition)) {
            if (ExtractBlockSupport.properties(state).equals(properties)) return state;
        }
        throw new IllegalArgumentException(name + "[" + properties + "]");
    }

    private static String key(Object position) throws Exception {
        return X.invoke(position) + "," + Y.invoke(position) + "," + Z.invoke(position);
    }

    private static String propertiesJSON(Object state) {
        StringJoiner result = new StringJoiner(",", "{", "}");
        String properties = ExtractBlockSupport.properties(state);
        if (!properties.isEmpty()) for (String token : properties.split(",")) {
            String[] pair = token.split("=", 2);
            result.add(ExtractBlockSupport.quote(pair[0]) + ":" + ExtractBlockSupport.quote(pair[1]));
        }
        return result.toString();
    }

    private static String capture(String kind, int level, String wallName, String wallProperties, boolean above) throws Exception {
        Object fluidState = state("minecraft:" + kind, "level=" + level);
        Object wall = state(wallName, wallProperties);
        Object fluid = FLUID_TYPE.invoke(GET_FLUID.invoke(fluidState));
        Map<String, Object> cells = new HashMap<>();
        cells.put("0,0,0", fluidState);
        for (String point : List.of("-1,0,0", "1,0,0", "0,0,-1", "0,0,1")) cells.put(point, wall);
        if (above) cells.put("0,1,0", fluidState);
        Object view = Proxy.newProxyInstance(VIEW.getClassLoader(), new Class<?>[] {VIEW}, (proxy, method, args) -> {
            if (method.getDeclaringClass() == Object.class) {
                return switch (method.getName()) {
                    case "toString" -> "Native fluid corner fixture";
                    case "hashCode" -> System.identityHashCode(proxy);
                    case "equals" -> proxy == args[0];
                    default -> throw new UnsupportedOperationException(method.toString());
                };
            }
            if (method.getReturnType() == STATE && args != null && args.length == 1 && POSITION.isInstance(args[0])) {
                return cells.getOrDefault(key(args[0]), AIR);
            }
            throw new UnsupportedOperationException("Unexpected native world read: " + method);
        });
        Object zero = POS.newInstance(0, 0, 0);
        float own = (Float) HEIGHT.invoke(RENDERER, view, fluid, zero);
        StringJoiner heights = new StringJoiner(",", "[", "]");
        StringJoiner packed = new StringJoiner(",", "[", "]");
        for (int corner = 0; corner < 4; corner++) {
            int dx = (corner & 1) == 0 ? -1 : 1;
            int dz = (corner & 2) == 0 ? -1 : 1;
            float a = (Float) HEIGHT.invoke(RENDERER, view, fluid, POS.newInstance(dx, 0, 0));
            float b = (Float) HEIGHT.invoke(RENDERER, view, fluid, POS.newInstance(0, 0, dz));
            float height = (Float) CORNER.invoke(RENDERER, view, fluid, own, a, b, POS.newInstance(dx, 0, dz));
            if (!Float.isFinite(height) || height < 0 || height > 1) throw new IllegalStateException("Invalid native corner");
            heights.add(Float.toString(height));
            packed.add(Integer.toString(Math.round(height * 127)));
        }
        return "{\"kind\":" + ExtractBlockSupport.quote(kind) + ",\"level\":" + level
            + ",\"wall\":" + ExtractBlockSupport.quote(wallName) + ",\"properties\":" + propertiesJSON(wall)
            + ",\"solid\":" + STATE.getMethod("e").invoke(wall) + ",\"above\":" + above
            + ",\"heights\":" + heights + ",\"packed\":" + packed + "}";
    }

    public static void main(String[] args) throws Exception {
        String[][] walls = {
            {"minecraft:glass", ""}, {"minecraft:ice", ""}, {"minecraft:stone", ""},
            {"minecraft:oak_slab", "type=bottom,waterlogged=false"}, {"minecraft:snow", "layers=1"},
            {"minecraft:snow", "layers=8"}, {"minecraft:chest", "facing=north,type=single,waterlogged=false"}
        };
        StringJoiner rows = new StringJoiner(",", "[", "]");
        for (String kind : List.of("water", "lava")) for (int level : new int[] {0, 5, 8}) {
            for (String[] wall : walls) rows.add(capture(kind, level, wall[0], wall[1], false));
        }
        rows.add(capture("water", 0, "minecraft:glass", "", true));
        String json = "{\"minecraft\":\"1.21.1\",\"rows\":" + rows + "}";
        Class.forName("akt").getMethod("a", String.class).invoke(null, "FLUID_CORNERS=" + json);
    }
}
