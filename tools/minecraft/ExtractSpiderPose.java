package dev.structura.tools;

import com.google.gson.*;
import java.lang.reflect.*;
import java.util.*;

public final class ExtractSpiderPose {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityIdle.part = Class.forName("fyk");
        ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Class<?> modelType = Class.forName("fxl");
        JsonObject result = new JsonObject(), poses = new JsonObject();
        result.addProperty("version", "1.21.1");
        for (String layer : new String[]{"spider", "cave_spider"}) {
            Object root = ExtractEntityIdle.root(layer);
            Object model = modelType.getConstructor(ExtractEntityIdle.part).newInstance(root);
            modelType.getMethod("a", Class.forName("bsr"), float.class, float.class, float.class, float.class, float.class)
                .invoke(model, null, 0f, 0f, 0f, 0f, 0f);
            JsonObject transforms = new JsonObject();
            ExtractEntityIdle.capture(root, "", transforms);
            poses.add(layer, transforms);
        }
        result.add("poses", poses);
        Class.forName("akt").getMethod("a", String.class).invoke(null, "STRUCTURA_SPIDER="+result);
    }
}
