import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.List;
import java.util.Map;

public final class ExtractEntityModel {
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

    private static Object call(Object target, String method) throws Exception {
        return target.getClass().getMethod(method).invoke(target);
    }

    private static float number(Object target, String field) throws Exception {
        return target.getClass().getField(field).getFloat(target);
    }

    private static void vertex(StringBuilder out, Object vertex) throws Exception {
        out.append('[')
            .append(call(vertex, "x")).append(',')
            .append(call(vertex, "y")).append(',')
            .append(call(vertex, "z")).append(',')
            .append(call(vertex, "u")).append(',')
            .append(call(vertex, "v")).append(']');
    }

    private static void cube(StringBuilder out, Object cube) throws Exception {
        Object[] polygons = (Object[]) cube.getClass().getField("polygons").get(cube);
        out.append('{').append("\"quads\":[");
        for (int p = 0; p < polygons.length; p++) {
            if (p > 0) out.append(',');
            Object polygon = polygons[p];
            Object[] vertices = (Object[]) call(polygon, "vertices");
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
    private static void part(StringBuilder out, Object part) throws Exception {
        Class<?> type = part.getClass();
        out.append('{').append("\"transform\":[")
            .append(number(part, "x")).append(',')
            .append(number(part, "y")).append(',')
            .append(number(part, "z")).append(',')
            .append(number(part, "xRot")).append(',')
            .append(number(part, "yRot")).append(',')
            .append(number(part, "zRot")).append(',')
            .append(number(part, "xScale")).append(',')
            .append(number(part, "yScale")).append(',')
            .append(number(part, "zScale")).append("],\"cubes\":[");

        List<Object> cubes = (List<Object>) field(type, "cubes").get(part);
        for (int i = 0; i < cubes.size(); i++) {
            if (i > 0) out.append(',');
            cube(out, cubes.get(i));
        }

        out.append("],\"children\":{");
        Map<String, Object> children = (Map<String, Object>) field(type, "children").get(part);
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
            Class.forName("net.minecraft.SharedConstants")
                .getMethod("tryDetectVersion").invoke(null);
            Class<?> bootstrap = Class.forName("net.minecraft.server.Bootstrap");
            bootstrap.getMethod("bootStrap").invoke(null);
            Class<?> locations = Class.forName("net.minecraft.client.model.geom.ModelLayers");
            Class<?> definitions = Class.forName("net.minecraft.client.model.geom.LayerDefinitions");
            @SuppressWarnings("unchecked")
            Map<Object, Object> roots = (Map<Object, Object>)
                definitions.getMethod("createRoots").invoke(null);
            StringBuilder out = new StringBuilder(128 * 1024);
            out.append("{\"version\":\"26.2\",\"layers\":{");
            for (int i = 1; i < args.length; i++) {
                Object location = locations.getField(args[i]).get(null);
                Object layer = roots.get(location);
                if (layer == null) {
                    throw new IllegalArgumentException(
                        "no definition for ModelLayers." + args[i]
                    );
                }
                if (i > 1) out.append(',');
                out.append(quote(args[i])).append(':');
                Object root = layer.getClass().getMethod("bakeRoot").invoke(layer);
                part(out, root);
            }
            String result = out.append("}}").toString();
            bootstrap.getMethod("realStdoutPrintln", String.class).invoke(null, result);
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
        Object root = layer.getClass().getMethod("bakeRoot").invoke(layer);
        StringBuilder out = new StringBuilder(64 * 1024);
        out.append("{\"class\":").append(quote(args[0]))
            .append(",\"factory\":").append(quote(factoryName)).append(",\"root\":");
        part(out, root);
        System.out.println(out.append('}'));
    }
}
