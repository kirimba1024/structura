package dev.structura.tools;

import java.lang.reflect.Field;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Modifier;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.Map;
import java.util.TreeMap;

public final class InspectRenderContracts {
    private static String quote(String value) {
        return "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n") + "\"";
    }

    private static void set(Object instance, String name, Object value) throws Exception {
        Field field = instance.getClass().getDeclaredField(name);
        field.setAccessible(true);
        field.set(instance, value);
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> block = Class.forName("dfy"), state = Class.forName("dtc"), layers = Class.forName("geu");
        layers.getMethod("a", boolean.class).invoke(null, true);
        TreeMap<String,String> contracts = new TreeMap<>();
        for (Field field : Class.forName("dga").getFields()) {
            if (!Modifier.isStatic(field.getModifiers()) || !block.isAssignableFrom(field.getType())) continue;
            Object value = field.get(null), defaults = block.getMethod("o").invoke(value);
            Object layer = layers.getMethod("a", state).invoke(null, defaults);
            contracts.put(value.toString(), layer.toString());
        }
        StringBuilder output = new StringBuilder("{\"blocks\":{");
        boolean first = true;
        for (Map.Entry<String,String> entry : contracts.entrySet()) {
            if (!first) output.append(',');
            first = false;
            output.append(quote(entry.getKey())).append(':').append(quote(entry.getValue()));
        }
        output.append("},\"crystals\":[");
        Class<?> rendererType = Class.forName("gkd"), entityType = Class.forName("chz"), pose = Class.forName("fbi"), consumer = Class.forName("fbm"), buffers = Class.forName("gez");
        Field unsafeField = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe");
        unsafeField.setAccessible(true);
        Object unsafe = unsafeField.get(null);
        Object renderer = unsafe.getClass().getMethod("allocateInstance", Class.class).invoke(unsafe, rendererType);
        Object definition = rendererType.getMethod("a").invoke(null);
        Object root = definition.getClass().getMethod("a").invoke(definition);
        for (String[] names : new String[][]{{"k","cube"},{"l","glass"},{"m","base"}}) {
            set(renderer, names[0], root.getClass().getMethod("b", String.class).invoke(root, names[1]));
        }
        for (int i = 0; i < 4; i++) {
            boolean bottom = i % 2 == 0;
            int age = i < 2 ? 0 : 37;
            Object entity = entityType.getConstructor(Class.forName("dcw"), double.class, double.class, double.class).newInstance(null,0,0,0);
            entityType.getField("b").setInt(entity,age);
            entityType.getMethod("a", boolean.class).invoke(entity,bottom);
            ArrayList<float[]> vertices = new ArrayList<>();
            Object sink = Proxy.newProxyInstance(consumer.getClassLoader(),new Class<?>[]{consumer},(proxy, method, arguments) -> {
                if (method.getName().equals("a") && arguments != null && arguments.length == 11) {
                    vertices.add(new float[]{(float)arguments[0],(float)arguments[1],(float)arguments[2],(float)arguments[4],(float)arguments[5]});
                    return null;
                }
                if (method.isDefault()) return InvocationHandler.invokeDefault(proxy,method,arguments);
                if (method.getReturnType().isInstance(proxy)) return proxy;
                throw new IllegalStateException("Unexpected vertex method: " + method);
            });
            Object source = Proxy.newProxyInstance(buffers.getClassLoader(),new Class<?>[]{buffers},(proxy, method, arguments) -> sink);
            String failure = "";
            try {
                rendererType.getMethod("a",entityType,float.class,float.class,pose,buffers,int.class).invoke(renderer,entity,0,0,pose.getConstructor().newInstance(),source,15728880);
            } catch (java.lang.reflect.InvocationTargetException error) {
                failure = error.getCause().toString();
            }
            int expected = bottom ? 96 : 72;
            if (vertices.size() != expected) throw new IllegalStateException("Expected " + expected + " vertices, got " + vertices.size() + ": " + failure);
            if (i > 0) output.append(',');
            output.append("{\"age\":").append(age).append(",\"show_bottom\":").append(bottom).append(",\"after_geometry\":").append(quote(failure)).append(",\"vertices\":[");
            for (int j = 0; j < vertices.size(); j++) {
                if (j > 0) output.append(',');
                output.append('[');
                float[] vertex = vertices.get(j);
                for (int k = 0; k < vertex.length; k++) {
                    if (k > 0) output.append(',');
                    output.append(vertex[k]);
                }
                output.append(']');
            }
            output.append("]}");
        }
        output.append("]}");
        Class.forName("akt").getMethod("a",String.class).invoke(null,output.toString());
    }
}
