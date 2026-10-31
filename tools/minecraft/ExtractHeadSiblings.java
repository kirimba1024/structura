package dev.structura.tools;

import java.lang.reflect.Field;
import java.lang.reflect.Method;

public final class ExtractHeadSiblings {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class<?> bootstrap = Class.forName("akt");
        bootstrap.getMethod("a").invoke(null);
        Field access = sun.misc.Unsafe.class.getDeclaredField("theUnsafe");
        access.setAccessible(true);
        sun.misc.Unsafe unsafe = (sun.misc.Unsafe)access.get(null);
        Class<?> partType = Class.forName("fyk"),stackType = Class.forName("fbi");
        String[][] models = {{"chicken","fuz","c","bsr","head","beak","red_thing"},
            {"rabbit","fwv","a","cfy","head","left_ear","right_ear","nose"}};
        StringBuilder out = new StringBuilder("HEAD_SIBLINGS={\"version\":\"1.21.1\",\"poses\":{");
        boolean first = true;
        for (String[] spec : models) for (int pitch : new int[]{-35,0,80}) {
            Class<?> type = Class.forName(spec[1]),entityType = Class.forName(spec[3]);
            Object definition = type.getMethod(spec[2]).invoke(null);
            Object root = definition.getClass().getMethod("a").invoke(definition);
            Object model = type.getConstructor(partType).newInstance(root);
            Object entity = spec[0].equals("rabbit") ? unsafe.allocateInstance(entityType) : null;
            type.getMethod("a",entityType,float.class,float.class,float.class,float.class,float.class)
                .invoke(model,entity,0f,0f,0f,0f,(float)pitch);
            if (!first) out.append(',');
            first = false;
            out.append('"').append(spec[0]).append('-').append(pitch).append("\":{");
            for (int index = 4; index < spec.length; index++) {
                if (index > 4) out.append(',');
                Object part = partType.getMethod("b",String.class).invoke(root,spec[index]);
                Object stack = stackType.getConstructor().newInstance();
                partType.getMethod("a",stackType).invoke(part,stack);
                Object pose = stackType.getMethod("c").invoke(stack);
                Object matrix = pose.getClass().getMethod("a").invoke(pose);
                float[] values = new float[16];
                matrix.getClass().getMethod("get",float[].class).invoke(matrix,(Object)values);
                out.append('"').append(spec[index]).append("\":[");
                for (int component = 0; component < values.length; component++) {
                    if (component > 0) out.append(',');
                    out.append(values[component]);
                }
                out.append(']');
            }
            out.append('}');
        }
        bootstrap.getMethod("a",String.class).invoke(null,out.append("}}").toString());
    }
}
