package dev.structura.tools;

import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Proxy;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Map;

public final class ExtractYoungModels {
    private static Object field(Class<?> type,Object instance,String name) throws Exception {
        Field field = type.getDeclaredField(name);
        field.setAccessible(true);
        return field.get(instance);
    }

    private static String partName(Object root,Object target) throws Exception {
        Map<?,?> children = (Map<?,?>)field(root.getClass(),root,"n");
        for (Map.Entry<?,?> entry : children.entrySet()) {
            if (entry.getValue() == target) return (String)entry.getKey();
            String nested = partName(entry.getValue(),target);
            if (nested != null) return nested;
        }
        return null;
    }

    private static void group(StringBuilder output,Object model,Object root,Class<?> ageable,String method,float scale,float y,float z) throws Exception {
        Method parts = ageable.getDeclaredMethod(method);
        parts.setAccessible(true);
        output.append("{\"transform\":[0,").append(y*scale).append(',').append(z*scale)
            .append(",0,0,0,").append(scale).append(',').append(scale).append(',').append(scale).append("],\"cubes\":[],\"children\":{");
        boolean first = true;
        for (Object part : (Iterable<?>)parts.invoke(model)) {
            String name = partName(root,part);
            if (name == null) throw new IllegalStateException("Unnamed young model part");
            if (!first) output.append(',');
            first = false;
            output.append('"').append(name).append("\":");
            ExtractNativeModels.part(output,part);
        }
        output.append("}}");
    }

    private static void llamaGroup(StringBuilder output,Object root,float x,float y,float z,float offsetY,float offsetZ,String... names) throws Exception {
        output.append("{\"transform\":[0,").append(offsetY*16*y).append(',').append(offsetZ*16*z)
            .append(",0,0,0,").append(x).append(',').append(y).append(',').append(z).append("],\"cubes\":[],\"children\":{");
        Map<?,?> children = (Map<?,?>)field(root.getClass(),root,"n");
        for (int i=0;i<names.length;i++) {
            if (i>0) output.append(',');
            output.append('"').append(names[i]).append("\":");
            ExtractNativeModels.part(output,children.get(names[i]));
        }
        output.append("}}");
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Map<?,?> layers = (Map<?,?>) Class.forName("fyh").getMethod("a").invoke(null);
        Class<?> part = Class.forName("fyk"), consumer = Class.forName("fbm"), pose = Class.forName("fbi");
        StringBuilder output = new StringBuilder("{\"models\":{");
        StringBuilder hierarchies = new StringBuilder();
        boolean first = true;
        for (String argument : args) {
            String[] value = argument.split("=");
            Class<?> type = Class.forName(value[1]);
            Object location = Class.forName("fyj").getField(value[2]).get(null);
            Object definition = layers.get(location);
            Object root = definition.getClass().getMethod("a").invoke(definition);
            Object model;
            try {
                model = type.getConstructor(part).newInstance(root);
            } catch (NoSuchMethodException ignored) {
                System.err.println("No simple constructor: " + argument);
                continue;
            }
            type.getField("e").setBoolean(model,true);
            if (value[0].equals("TURTLE_BABY")) {
                Object belly = field(type,model,"k");
                belly.getClass().getField("k").setBoolean(belly,false);
            }
            ArrayList<float[]> vertices = new ArrayList<>();
            Object sink = Proxy.newProxyInstance(consumer.getClassLoader(),new Class<?>[]{consumer},(proxy, method, arguments) -> {
                if (method.getName().equals("a") && arguments != null && arguments.length == 11) {
                    vertices.add(new float[]{(float)arguments[0]*16,(float)arguments[1]*16,(float)arguments[2]*16,(float)arguments[4],(float)arguments[5]});
                    return null;
                }
                if (method.isDefault()) return InvocationHandler.invokeDefault(proxy,method,arguments);
                if (method.getReturnType().isInstance(proxy)) return proxy;
                throw new IllegalStateException("Unexpected vertex method: " + method);
            });
            type.getMethod("a",pose,consumer,int.class,int.class,int.class).invoke(model,pose.getConstructor().newInstance(),sink,0,0,-1);
            if (vertices.isEmpty() || vertices.size()%4 != 0) throw new IllegalStateException("Invalid young model: " + argument);
            if (!first) output.append(',');
            first = false;
            output.append('"').append(value[0]).append("\":[");
            for (int i=0;i<vertices.size();i++) {
                if (i%4 == 0) { if (i>0) output.append(','); output.append('['); }
                else output.append(',');
                float[] vertex = vertices.get(i);
                output.append('[');
                for (int c=0;c<vertex.length;c++) { if (c>0) output.append(','); output.append(vertex[c]); }
                output.append(']');
                if (i%4 == 3) output.append(']');
            }
            output.append(']');
            Class<?> ageable = Class.forName("fuf");
            if (ageable.isInstance(model)) {
                if (!hierarchies.isEmpty()) hierarchies.append(',');
                hierarchies.append('"').append(value[0]).append("\":{\"transform\":[0,0,0,0,0,0,1,1,1],\"cubes\":[],\"children\":{\"young_head\":");
                float headScale = (boolean)field(ageable,model,"a") ? 1.5f/(float)field(ageable,model,"g") : 1;
                group(hierarchies,model,root,ageable,"a",headScale,(float)field(ageable,model,"b"),(float)field(ageable,model,"f"));
                hierarchies.append(",\"young_body\":");
                group(hierarchies,model,root,ageable,"b",1/(float)field(ageable,model,"h"),(float)field(ageable,model,"i"),0);
                hierarchies.append("}}");
            } else if (Class.forName("fue").isInstance(model) || value[0].equals("CAMEL_BABY")) {
                if (!hierarchies.isEmpty()) hierarchies.append(',');
                Class<?> young = Class.forName("fue");
                float scale = value[0].equals("CAMEL_BABY") ? 0.45f : (float)field(young,model,"a");
                float offset = value[0].equals("CAMEL_BABY") ? 1.834375f*16 : (float)field(young,model,"b");
                hierarchies.append('"').append(value[0]).append("\":{\"transform\":[0,").append(scale*offset)
                    .append(",0,0,0,0,").append(scale).append(',').append(scale).append(',').append(scale)
                    .append("],\"cubes\":[],\"children\":{\"young\":");
                ExtractNativeModels.part(hierarchies,root);
                hierarchies.append("}}");
            } else if (value[0].equals("LLAMA_BABY") || value[0].equals("TRADER_LLAMA_BABY")) {
                if (!hierarchies.isEmpty()) hierarchies.append(',');
                hierarchies.append('"').append(value[0]).append("\":{\"transform\":[0,0,0,0,0,0,1,1,1],\"cubes\":[],\"children\":{\"young_head\":");
                llamaGroup(hierarchies,root,0.71428573f,0.64935064f,0.7936508f,1.3125f,0.22f,"head");
                hierarchies.append(",\"young_body\":");
                llamaGroup(hierarchies,root,0.625f,0.45454544f,0.45454544f,2.0625f,0,"body");
                hierarchies.append(",\"young_legs\":");
                llamaGroup(hierarchies,root,0.45454544f,0.41322312f,0.45454544f,2.0625f,0,
                    "left_front_leg","right_front_leg","left_hind_leg","right_hind_leg","left_chest","right_chest");
                hierarchies.append("}}");
            }
        }
        String result = output.append("},\"parts\":{").append(hierarchies).append("}}").toString();
        Class.forName("akt").getMethod("a",String.class).invoke(null,result);
    }
}
