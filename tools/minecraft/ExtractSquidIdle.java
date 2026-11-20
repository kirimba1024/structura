package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;

public final class ExtractSquidIdle {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        ExtractEntityIdle.part = Class.forName("fyk");
        ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Method setup = Class.forName("fxm").getMethod("a", Class.forName("bsr"), float.class, float.class, float.class, float.class, float.class);
        Method sine = Class.forName("ayo").getMethod("a", float.class);
        JsonArray samples = new JsonArray();
        float pi = (float)Math.PI;
        for (String layer : new String[]{"squid", "glow_squid"}) {
            for (float seconds : new float[]{0f, 0.25f, 1f, 1.3f, 1.8f, 2.399f, 2.4f, 5f}) {
                Object root = ExtractEntityIdle.root(layer);
                Object model = Class.forName("fxm").getConstructor(ExtractEntityIdle.part).newInstance(root);
                float phase = seconds * 20 * (2 * pi / 48) % (2 * pi);
                float portion = phase / pi;
                float angle = phase < pi ? (Float)sine.invoke(null, portion * portion * pi) * pi * 0.25f : 0;
                setup.invoke(model, null, 0f, 0f, angle, 0f, 0f);
                JsonObject sample = new JsonObject(), parts = new JsonObject();
                sample.addProperty("layer", layer.toUpperCase(Locale.ROOT));
                sample.addProperty("seconds", seconds);
                sample.addProperty("angle", angle);
                ExtractEntityIdle.capture(root, "", parts);
                sample.add("parts", parts);
                samples.add(sample);
            }
        }
        JsonObject result = new JsonObject();
        result.addProperty("version", "1.21.1");
        result.addProperty("period_ticks", 48);
        result.add("samples", samples);
        System.out.println("STRUCTURA_SQUID_IDLE=" + result);
    }
}
