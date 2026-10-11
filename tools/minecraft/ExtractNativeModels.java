package dev.structura.tools;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.List;
import java.util.Map;

public final class ExtractNativeModels {
    private static String quote(String value) {
        StringBuilder out = new StringBuilder("\"");
        for (int i = 0; i < value.length(); i++) {
            char ch = value.charAt(i);
            switch (ch) {
                case '\\' -> out.append("\\\\");
                case '"' -> out.append("\\\"");
                case '\n' -> out.append("\\n");
                case '\r' -> out.append("\\r");
                case '\t' -> out.append("\\t");
                default -> out.append(ch);
            }
        }
        return out.append('"').toString();
    }

    private static Field field(Class<?> type, String name) throws Exception {
        Field value = type.getDeclaredField(name);
        value.setAccessible(true);
        return value;
    }

    private static float number(Object target, String field) throws Exception {
        return field(target.getClass(), field).getFloat(target);
    }

    private static void vertex(StringBuilder out, Object vertex) throws Exception {
        Object pos = field(vertex.getClass(), "a").get(vertex);
        out.append('[').append(number(pos,"x")).append(',').append(number(pos,"y")).append(',').append(number(pos,"z")).append(',')
            .append(number(vertex,"b")).append(',').append(number(vertex,"c")).append(']');
    }

    private static void cube(StringBuilder out, Object cube) throws Exception {
        Object[] polygons = (Object[]) field(cube.getClass(), "g").get(cube);
        out.append('{').append("\"quads\":[");
        for (int p = 0; p < polygons.length; p++) {
            if (p > 0) out.append(',');
            Object polygon = polygons[p];
            Object[] vertices = (Object[]) field(polygon.getClass(), "a").get(polygon);
            out.append('[');
            for (int v = 0; v < vertices.length; v++) {
                if (v > 0) out.append(',');
                vertex(out, vertices[v]);
            }
            out.append(']');
        }
        out.append("]}");
    }

    @SuppressWarnings("unchecked")
    static void part(StringBuilder out, Object part) throws Exception {
        Class<?> type = part.getClass();
        out.append('{').append("\"visible\":").append(field(type,"k").getBoolean(part)).append(",\"transform\":[")
            .append(number(part, "b")).append(',')
            .append(number(part, "c")).append(',')
            .append(number(part, "d")).append(',')
            .append(number(part, "e")).append(',')
            .append(number(part, "f")).append(',')
            .append(number(part, "g")).append(',')
            .append(number(part, "h")).append(',')
            .append(number(part, "i")).append(',')
            .append(number(part, "j")).append("],\"cubes\":[");

        List<Object> cubes = (List<Object>) field(type, "m").get(part);
        for (int i = 0; i < cubes.size(); i++) {
            if (i > 0) out.append(',');
            cube(out, cubes.get(i));
        }

        out.append("],\"children\":{");
        Map<String, Object> children = (Map<String, Object>) field(type, "n").get(part);
        boolean first = true;
        for (Map.Entry<String, Object> entry : children.entrySet()) {
            if (!first) out.append(',');
            first = false;
            out.append(quote(entry.getKey())).append(':');
            part(out, entry.getValue());
        }
        out.append("}}");
    }

    public static void main(String[] args) throws Exception {
        if (args.length >= 2 && (args[0].equals("--layer") || args[0].equals("--layers"))) {
            if (args[0].equals("--layer") && args.length != 2) {
                throw new IllegalArgumentException("--layer accepts exactly one field");
            }
            Class.forName("ab")
                .getMethod("a").invoke(null);
            Class<?> bootstrap = Class.forName("akt");
            bootstrap.getMethod("a").invoke(null);
            Class<?> locations = Class.forName("fyj");
            Class<?> definitions = Class.forName("fyh");
            @SuppressWarnings("unchecked")
            Map<Object, Object> roots = (Map<Object, Object>)
                definitions.getMethod("a").invoke(null);
            StringBuilder out = new StringBuilder(128 * 1024);
            out.append("{\"version\":\"1.21.1\",\"layers\":{");
            for (int i = 1; i < args.length; i++) {
                Object location = locations.getField(args[i].split("=")[1]).get(null);
                Object layer = roots.get(location);
                if (layer == null) {
                    throw new IllegalArgumentException(
                        "no definition for ModelLayers." + args[i]
                    );
                }
                if (i > 1) out.append(',');
                out.append(quote(args[i].split("=")[0])).append(':');
                Object root = layer.getClass().getMethod("a").invoke(layer);
                part(out, root);
            }
            for (Map.Entry<Object,Object> entry : roots.entrySet()) {
                String key = entry.getKey().toString();
                if (!key.contains("/")) continue;
                out.append(',').append(quote(key)).append(':');
                part(out, entry.getValue().getClass().getMethod("a").invoke(entry.getValue()));
            }
            String result = out.append("}}").toString();
            bootstrap.getMethod("a", String.class).invoke(null, result);
            return;
        }
        if (args.length < 1 || args.length > 2) {
            throw new IllegalArgumentException(
                "usage: ExtractEntityModel CLASS [FACTORY] | --layer MODEL_LAYER_FIELD"
            );
        }
        Class<?> model = Class.forName(args[0]);
        String factoryName = args.length == 2 ? args[1] : "createBodyLayer";
        Method factory = model.getDeclaredMethod(factoryName);
        if (!Modifier.isStatic(factory.getModifiers()) || factory.getParameterCount() != 0) {
            throw new IllegalArgumentException("factory must be a static no-argument method");
        }
        factory.setAccessible(true);
        Object layer = factory.invoke(null);
        Object root = layer.getClass().getMethod("a").invoke(layer);
        StringBuilder out = new StringBuilder(64 * 1024);
        out.append("{\"class\":").append(quote(args[0]))
            .append(",\"factory\":").append(quote(factoryName)).append(",\"root\":");
        part(out, root);
        System.out.println(out.append('}'));
    }
}
