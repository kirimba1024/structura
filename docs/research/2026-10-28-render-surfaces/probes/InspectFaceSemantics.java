package dev.structura.tools;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.Map;
import java.util.TreeMap;

public final class InspectFaceSemantics {
    private static String quote(String value) {
        return "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n") + "\"";
    }

    private static Object field(Class<?> type, Object instance, String name) throws Exception {
        Field field = type.getDeclaredField(name);
        field.setAccessible(true);
        return field.get(instance);
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> block = Class.forName("dfy"), state = Class.forName("dtc"), direction = Class.forName("ji");
        Map<String,Object> blocks = new TreeMap<>();
        for (Field value : Class.forName("dga").getFields()) {
            if (Modifier.isStatic(value.getModifiers()) && block.isAssignableFrom(value.getType())) {
                Object instance = value.get(null);
                blocks.put(instance.toString(), instance);
            }
        }
        StringBuilder output = new StringBuilder("{\"crystal_render_type\":");
        output.append(quote(field(Class.forName("gkd"), null, "g").toString())).append(",\"fluids\":{");
        boolean first = true;
        for (Map.Entry<?,?> entry : ((Map<?,?>)field(Class.forName("geu"), null, "b")).entrySet()) {
            if (!first) output.append(',');
            first = false;
            output.append(quote(entry.getKey().toString())).append(':').append(quote(entry.getValue().toString()));
        }
        output.append("},\"skip_rendering\":[");
        Method skip = Class.forName("dtb").getDeclaredMethod("a", state, state, direction);
        skip.setAccessible(true);
        String[][] pairs = {{"oak_leaves","oak_leaves"},{"oak_leaves","birch_leaves"},{"oak_leaves","stone"},
                            {"glass","glass"},{"red_stained_glass","blue_stained_glass"},{"slime_block","slime_block"},
                            {"honey_block","honey_block"},{"frosted_ice","frosted_ice"},{"mangrove_roots","mangrove_roots"}};
        Object[] directions = direction.getEnumConstants();
        for (int i = 0; i < pairs.length; i++) {
            if (i > 0) output.append(',');
            Object a = blocks.get("Block{minecraft:" + pairs[i][0] + "}"), b = blocks.get("Block{minecraft:" + pairs[i][1] + "}");
            Object sa = block.getMethod("o").invoke(a), sb = block.getMethod("o").invoke(b);
            output.append("{\"pair\":[").append(quote(pairs[i][0])).append(',').append(quote(pairs[i][1])).append("],\"directions\":{");
            for (int j = 0; j < directions.length; j++) {
                if (j > 0) output.append(',');
                output.append(quote(directions[j].toString())).append(':').append(skip.invoke(a,sa,sb,directions[j]));
            }
            output.append("}}");
        }
        output.append("]}");
        Class.forName("akt").getMethod("a",String.class).invoke(null,output.toString());
    }
}
