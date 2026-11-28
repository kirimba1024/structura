package dev.structura.tools;

import com.google.gson.*;
import java.lang.reflect.*;
import java.util.*;

public final class ExtractDragonFlap {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        Object memory = access.get(null);
        Method allocate = memory.getClass().getMethod("allocateInstance", Class.class);
        ExtractEntityLocomotion.memory = memory; ExtractEntityLocomotion.allocate = allocate;
        Class<?> entityType = Class.forName("cia"), part = Class.forName("fyk"), pose = Class.forName("fbi"), consumer = Class.forName("fbm");
        Map<?, ?> layers = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Object location = Class.forName("fyj").getField("aa").get(null);
        Object root = layers.get(location).getClass().getMethod("a").invoke(layers.get(location));
        Class<?> modelType = Class.forName("gke$a"); Object model = modelType.getConstructor(part).newInstance(root);
        Method prepare = modelType.getMethod("a", entityType, float.class, float.class, float.class);
        Method render = modelType.getMethod("a", pose, consumer, int.class, int.class, int.class);
        JsonArray samples = new JsonArray();
        for (int phase : new int[]{0,5,6,7}) {
            Object entity = ExtractEntityLocomotion.entity(entityType, "ender_dragon", 0, false);
            ExtractEntityLocomotion.field(entityType, "c").set(entity, new double[64][3]);
            Class<?> controllerType = Class.forName("cir"), phaseType = Class.forName("ciq");
            Object controller = allocate.invoke(memory, controllerType);
            Object definition = phaseType.getMethod("a", int.class).invoke(null, phase);
            Object current = phaseType.getMethod("a", entityType).invoke(definition, entity);
            ExtractEntityLocomotion.field(controllerType, "d").set(controller, current);
            ExtractEntityLocomotion.field(entityType, "cy").set(entity, controller);
            for (float flap : new float[]{0,0.0625f,0.125f,0.25f,0.5f,0.75f,1}) {
                ExtractEntityLocomotion.field(entityType, "cb").setFloat(entity, flap);
                ExtractEntityLocomotion.field(entityType, "cc").setFloat(entity, flap);
                ArrayList<float[]> vertices = new ArrayList<>();
                Object sink = Proxy.newProxyInstance(consumer.getClassLoader(), new Class<?>[]{consumer}, (proxy, method, values) -> {
                    if (method.getName().equals("a") && Arrays.equals(method.getParameterTypes(), new Class<?>[]{float.class,float.class,float.class})) {
                        vertices.add(new float[]{(Float)values[0],(Float)values[1],(Float)values[2]}); return proxy;
                    }
                    if (method.isDefault()) return InvocationHandler.invokeDefault(proxy, method, values);
                    return proxy;
                });
                prepare.invoke(model, entity, 0f, 0f, 0.25f);
                Object stack = pose.getConstructor().newInstance(); pose.getMethod("a", float.class,float.class,float.class).invoke(stack, 0f,0f,1f);
                render.invoke(model, stack, sink, 0xf000f0, 0, -1);
                if (vertices.size() != 390 * 4) throw new IllegalStateException("Native dragon vertex count: " + vertices.size());
                JsonArray centers = new JsonArray();
                for (int i = 0; i < vertices.size(); i += 4) {
                    JsonArray point = new JsonArray();
                    for (int axis = 0; axis < 3; axis++) {
                        float center = 0; for (int j = 0; j < 4; j++) center += vertices.get(i+j)[axis] / 4;
                        point.add(center * 16);
                    }
                    centers.add(point);
                }
                JsonObject sample = new JsonObject(); sample.addProperty("phase", phase); sample.addProperty("flap", flap);
                sample.add("centers", centers); samples.add(sample);
            }
        }
        JsonObject result = new JsonObject(); result.addProperty("version", "1.21.1"); result.add("samples", samples);
        System.out.println("STRUCTURA_DRAGON_FLAP=" + result);
    }
}
