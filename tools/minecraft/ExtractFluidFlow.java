package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;

public final class ExtractFluidFlow {
    private static final Map<String, Object> BLOCKS = new TreeMap<>();
    private static Class<?> STATE, POSITION, VIEW, FLUID;
    private static Method X, Y, Z, GET_FLUID;
    private static Constructor<?> POS;
    private static Object AIR;

    private static Object state(String name, String properties) throws Exception {
        Object block = Objects.requireNonNull(BLOCKS.get(name), name);
        Object definition = block.getClass().getMethod("l").invoke(block);
        for (Object value : (List<?>) definition.getClass().getMethod("a").invoke(definition)) {
            if (ExtractBlockSupport.properties(value).equals(properties)) return value;
        }
        throw new IllegalArgumentException(name + "[" + properties + "]");
    }

    private static String key(Object position) throws Exception {
        return X.invoke(position) + "," + Y.invoke(position) + "," + Z.invoke(position);
    }

    private static String capture(String kind, String name) throws Exception {
        Map<String, Object> cells = new TreeMap<>();
        int level = name.equals("still_5") ? 5 : name.equals("still_8") ? 8 : 0;
        Object own = state("minecraft:" + kind, "level=" + level);
        cells.put("0,0,0", own);
        if (!name.startsWith("still")) {
            for (String point : List.of("-1,0,0", "1,0,0", "0,0,-1", "0,0,1")) cells.put(point, own);
            String direction = switch (name) {
                case "west" -> "-1,0,0";
                case "north" -> "0,0,-1";
                case "south" -> "0,0,1";
                default -> "1,0,0";
            };
            if (name.startsWith("drop_")) {
                Object wall = switch (name) {
                    case "drop_glass" -> state("minecraft:glass", "");
                    case "drop_snow" -> state("minecraft:snow", "layers=1");
                    case "drop_cobweb" -> state("minecraft:cobweb", "");
                    case "drop_bamboo" -> state("minecraft:bamboo_sapling", "");
                    case "drop_slab" -> state("minecraft:oak_slab", "type=bottom,waterlogged=false");
                    default -> AIR;
                };
                cells.put(direction, wall);
                cells.put("1,-1,0", own);
            } else if (name.equals("different_fluid")) {
                cells.put(direction, state("minecraft:" + (kind.equals("water") ? "lava" : "water"), "level=7"));
            } else if (name.equals("waterlogged")) {
                cells.put(direction, state("minecraft:oak_slab", "type=bottom,waterlogged=true"));
            } else {
                cells.put(direction, state("minecraft:" + kind, "level=7"));
                if (name.equals("diagonal")) cells.put("0,0,-1", state("minecraft:" + kind, "level=5"));
            }
        }
        Object view = Proxy.newProxyInstance(VIEW.getClassLoader(), new Class<?>[] {VIEW}, (proxy, method, args) -> {
            if (method.getDeclaringClass() == Object.class) {
                return switch (method.getName()) {
                    case "toString" -> "Native fluid flow fixture";
                    case "hashCode" -> System.identityHashCode(proxy);
                    case "equals" -> proxy == args[0];
                    default -> throw new UnsupportedOperationException(method.toString());
                };
            }
            if (args != null && args.length == 1 && POSITION.isInstance(args[0])) {
                Object block = cells.getOrDefault(key(args[0]), AIR);
                if (method.getReturnType() == STATE) return block;
                if (method.getReturnType() == FLUID) return GET_FLUID.invoke(block);
            }
            throw new UnsupportedOperationException("Unexpected native world read: " + method);
        });
        Object vector = FLUID.getMethod("c", Class.forName("dcc"), POSITION).invoke(GET_FLUID.invoke(own), view, POS.newInstance(0, 0, 0));
        double x = vector.getClass().getField("c").getDouble(vector), z = vector.getClass().getField("e").getDouble(vector);
        StringJoiner serialized = new StringJoiner(",", "[", "]");
        for (Map.Entry<String, Object> entry : cells.entrySet()) {
            StringJoiner properties = new StringJoiner(",", "{", "}");
            String raw = ExtractBlockSupport.properties(entry.getValue());
            if (!raw.isEmpty()) for (String token : raw.split(",")) {
                String[] pair = token.split("=", 2);
                properties.add(ExtractBlockSupport.quote(pair[0]) + ":" + ExtractBlockSupport.quote(pair[1]));
            }
            String position = "[" + entry.getKey() + "]";
            String id = entry.getValue().toString().split("\\[", 2)[0].replace("Block{", "").replace("}", "");
            if (!BLOCKS.containsKey(id)) throw new IllegalStateException("Unknown native state " + id);
            serialized.add("{\"position\":" + position + ",\"name\":" + ExtractBlockSupport.quote(id) + ",\"properties\":" + properties + "}");
        }
        return "{\"kind\":" + ExtractBlockSupport.quote(kind) + ",\"name\":" + ExtractBlockSupport.quote(name)
            + ",\"flow\":[" + x + "," + z + "],\"cells\":" + serialized + "}";
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> block = Class.forName("dfy");
        STATE = Class.forName("dtc"); POSITION = Class.forName("jd"); VIEW = Class.forName("dbz"); FLUID = Class.forName("epe");
        POS = POSITION.getConstructor(int.class, int.class, int.class);
        X = POSITION.getMethod("u"); Y = POSITION.getMethod("v"); Z = POSITION.getMethod("w"); GET_FLUID = STATE.getMethod("u");
        for (Field field : Class.forName("dga").getFields()) {
            if (field.getType() == block && Modifier.isStatic(field.getModifiers())) {
                Object value = field.get(null);
                String id = value.toString().replace("Block{", "").replace("}", "");
                BLOCKS.put(id, value);
            }
        }
        AIR = state("minecraft:air", "");
        StringJoiner rows = new StringJoiner(",", "[", "]");
        for (String kind : List.of("water", "lava")) for (String name : List.of(
            "still_0", "still_5", "still_8", "east", "west", "north", "south", "diagonal", "different_fluid",
            "drop_air", "drop_glass", "drop_snow", "drop_slab", "drop_cobweb", "drop_bamboo", "waterlogged")) rows.add(capture(kind, name));
        System.out.println("FLUID_FLOW={\"minecraft\":\"1.21.1\",\"rows\":" + rows + "}");
    }
}
