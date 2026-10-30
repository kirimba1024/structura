package dev.structura.tools;

import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.List;

public final class ExtractSpecialSurfaces {
    private static String quote(String value) {
        return "\""+value.replace("\\","\\\\").replace("\"","\\\"").replace("\n","\\n")+"\"";
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> part = Class.forName("fyk"),stack = Class.forName("fbi"),consumer = Class.forName("fbm");
        List<float[]> vertices = new ArrayList<>();
        Object sink = Proxy.newProxyInstance(consumer.getClassLoader(),new Class<?>[]{consumer},(proxy,method,values) -> {
            if (method.getName().equals("a") && values != null && values.length == 11) {
                vertices.add(new float[]{(Float)values[0],(Float)values[1],(Float)values[2],(Float)values[4],(Float)values[5]});
                return null;
            }
            if (method.isDefault()) return InvocationHandler.invokeDefault(proxy,method,values);
            if (method.getReturnType() == consumer) return proxy;
            if (method.getName().equals("toString")) return "StructuraVertexCapture";
            if (method.getName().equals("hashCode")) return System.identityHashCode(proxy);
            if (method.getName().equals("equals")) return proxy == values[0];
            throw new IllegalStateException("Unexpected consumer call: "+method);
        });
        Method render = part.getMethod("a",stack,consumer,int.class,int.class);
        StringBuilder out = new StringBuilder("{\"version\":\"1.21.1\",\"client_sha1\":\"30c73b1c5da787909b2f73340419fdf13b9def88\",\"decorated_pot\":{");
        Class<?> location = Class.forName("akr");
        Object texture = location.getMethod("b",String.class).invoke(null,"textures/atlas/decorated_pot.png");
        Object material = Class.forName("gfh").getMethod("c",location).invoke(null,texture);
        out.append("\"render_type\":").append(quote(material.toString())).append(",\"orientation\":\"north; no wobble; final ModelPart render at identity block transform\",\"parts\":[");
        String[][] groups = {{"b","neck","top","bottom"},{"c","front","back","left","right"}};
        boolean first = true;
        for (String[] group : groups) {
            Object layer = Class.forName("ghh").getMethod(group[0]).invoke(null);
            Object root = layer.getClass().getMethod("a").invoke(layer);
            for (int index = 1;index < group.length;index++) {
                vertices.clear();
                Object child = part.getMethod("b",String.class).invoke(root,group[index]);
                render.invoke(child,stack.getConstructor().newInstance(),sink,0xf000f0,0);
                if (vertices.size()%4 != 0) throw new IllegalStateException("Incomplete native quads");
                if (!first) out.append(',');
                first = false;
                out.append("{\"name\":").append(quote(group[index])).append(",\"vertices\":[");
                for (int i = 0;i < vertices.size();i++) {
                    if (i > 0) out.append(',');
                    float[] v = vertices.get(i);
                    out.append('[').append(v[0]).append(',').append(v[1]).append(',').append(v[2]).append(',').append(v[3]).append(',').append(v[4]).append(']');
                }
                out.append("]}");
            }
        }
        out.append("]}}");
        Class.forName("akt").getMethod("a",String.class).invoke(null,out.toString());
    }
}
