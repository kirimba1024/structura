package dev.structura.tools;

import com.google.gson.*;
import java.lang.reflect.*;
import java.util.*;
import org.joml.*;

public final class ExtractExperienceOrb {
    static final class Captured extends RuntimeException {}
    static JsonArray vertices;
    static JsonObject vertex;

    static Object consume(Object proxy, Method method, Object[] args) throws Exception {
        Class<?>[] types = method.getParameterTypes();
        if (method.getName().equals("a") && types.length == 4 && types[0].getName().equals("fbi$a")) {
            Object matrix = types[0].getMethod("a").invoke(args[0]);
            Vector4f point = ((Matrix4f)matrix).transform(new Vector4f((Float)args[1], (Float)args[2], (Float)args[3], 1));
            vertex = new JsonObject(); vertex.add("point", new Gson().toJsonTree(new float[]{point.x, point.y, point.z}));
        } else if (method.getName().equals("a") && Arrays.equals(types, new Class<?>[]{int.class,int.class,int.class,int.class})) {
            vertex.add("rgba", new Gson().toJsonTree(args));
        } else if (method.getName().equals("a") && Arrays.equals(types, new Class<?>[]{float.class,float.class})) {
            vertex.add("uv", new Gson().toJsonTree(args));
        } else if (method.getName().equals("b") && types.length == 4 && types[0].getName().equals("fbi$a")) {
            vertices.add(vertex); if (vertices.size() == 4) throw new Captured();
        }
        return proxy;
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        Object memory = access.get(null); Method allocate = memory.getClass().getMethod("allocateInstance", Class.class);
        Class<?> entityType = Class.forName("btc"), rendererType = Class.forName("gkn"), pose = Class.forName("fbi"), consumer = Class.forName("fbm"), buffers = Class.forName("gez");
        Object entity = allocate.invoke(memory, entityType), renderer = allocate.invoke(memory, rendererType), dispatcher = allocate.invoke(memory, Class.forName("gkh"));
        Field camera = dispatcher.getClass().getDeclaredField("k"); camera.setAccessible(true); camera.set(dispatcher, new Quaternionf());
        Field dispatch = Class.forName("gki").getDeclaredField("d"); dispatch.setAccessible(true); dispatch.set(renderer, dispatcher);
        Field value = entityType.getDeclaredField("i"); value.setAccessible(true);
        Field age = Class.forName("bsr").getDeclaredField("ai"); age.setAccessible(true);
        Object output = Proxy.newProxyInstance(consumer.getClassLoader(), new Class<?>[]{consumer}, ExtractExperienceOrb::consume);
        Object source = Proxy.newProxyInstance(buffers.getClassLoader(), new Class<?>[]{buffers}, (proxy, method, inputs) -> output);
        Method render = rendererType.getMethod("a", entityType, float.class, float.class, pose, buffers, int.class);
        JsonArray samples = new JsonArray();
        for (int xp : new int[]{-32768,0,1,2,3,6,7,16,17,36,37,72,73,148,149,306,307,616,617,1236,1237,2476,2477,32767})
            for (int ticks : new int[]{0,1,5,20,200}) for (float partial : new float[]{0,0.25f,0.75f}) {
                value.setInt(entity, xp); age.setInt(entity, ticks); vertices = new JsonArray();
                try { render.invoke(renderer, entity, 0f, partial, pose.getConstructor().newInstance(), source, 0xf000f0); }
                catch (InvocationTargetException error) { if (!(error.getCause() instanceof Captured)) throw error; }
                if (vertices.size() != 4) throw new IllegalStateException("Incomplete native quad");
                JsonObject sample = new JsonObject(); sample.addProperty("value", xp); sample.addProperty("ticks", ticks); sample.addProperty("partial", partial);
                sample.addProperty("icon", (Integer)entityType.getMethod("s").invoke(entity)); sample.add("vertices", vertices); samples.add(sample);
            }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1"); result.add("samples", samples);
        System.out.println("STRUCTURA_EXPERIENCE_ORB=" + result);
    }
}
