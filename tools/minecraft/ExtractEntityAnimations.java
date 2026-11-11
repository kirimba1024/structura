package dev.structura.tools;

import com.google.gson.*;
import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;

public final class ExtractEntityAnimations {
    static JsonObject classes;
    static Class<?> part;
    static Map<?, ?> layers;

    static JsonObject spec(String name) { return classes.getAsJsonObject("net.minecraft.client." + name); }
    static Class<?> type(String name) throws Exception { return Class.forName(spec(name).get("class").getAsString()); }
    static Object call(Object object, String owner, String name) throws Exception {
        String method = spec(owner).getAsJsonObject("methods").get(name + "#0").getAsString();
        return type(owner).getMethod(method).invoke(object);
    }
    static Object constant(String owner, String name) throws Exception {
        return type(owner).getField(spec(owner).getAsJsonObject("fields").get(name).getAsString()).get(null);
    }
    static Object root(String kind) throws Exception {
        for (Map.Entry<?, ?> entry : layers.entrySet()) {
            if (entry.getKey().toString().equals("minecraft:" + kind + "#main"))
                return entry.getValue().getClass().getMethod("a").invoke(entry.getValue());
        }
        throw new IllegalArgumentException("Missing model layer: " + kind);
    }
    static JsonArray vector(Object value) throws Exception {
        JsonArray result = new JsonArray();
        for (String axis : new String[]{"x", "y", "z"}) result.add(value.getClass().getField(axis).getFloat(value));
        return result;
    }
    static JsonObject definition(Object animation) throws Exception {
        JsonObject result = new JsonObject(), bones = new JsonObject();
        result.addProperty("length", (Float)call(animation, "animation.AnimationDefinition", "lengthInSeconds"));
        result.addProperty("looping", (Boolean)call(animation, "animation.AnimationDefinition", "looping"));
        for (Map.Entry<?, ?> entry : ((Map<?, ?>)call(animation, "animation.AnimationDefinition", "boneAnimations")).entrySet()) {
            JsonArray channels = new JsonArray();
            for (Object channel : (List<?>)entry.getValue()) {
                Object target = call(channel, "animation.AnimationChannel", "target");
                int index = target == constant("animation.AnimationChannel$Targets", "POSITION") ? 0
                    : target == constant("animation.AnimationChannel$Targets", "ROTATION") ? 1
                    : target == constant("animation.AnimationChannel$Targets", "SCALE") ? 2 : -1;
                if (index < 0) throw new IllegalStateException("Unknown animation target");
                JsonObject track = new JsonObject(); track.addProperty("target", index);
                JsonArray frames = new JsonArray();
                for (Object frame : (Object[])call(channel, "animation.AnimationChannel", "keyframes")) {
                    JsonObject keyframe = new JsonObject();
                    keyframe.addProperty("time", (Float)call(frame, "animation.Keyframe", "timestamp"));
                    keyframe.add("value", vector(call(frame, "animation.Keyframe", "target")));
                    Object interpolation = call(frame, "animation.Keyframe", "interpolation");
                    int interpolationIndex = interpolation == constant("animation.AnimationChannel$Interpolations", "LINEAR") ? 0
                        : interpolation == constant("animation.AnimationChannel$Interpolations", "CATMULLROM") ? 1 : -1;
                    if (interpolationIndex < 0) throw new IllegalStateException("Unknown animation interpolation");
                    keyframe.addProperty("interpolation", interpolationIndex); frames.add(keyframe);
                }
                track.add("frames", frames); channels.add(track);
            }
            bones.add(entry.getKey().toString(), channels);
        }
        result.add("bones", bones); return result;
    }
    static void capture(Object node, String name, JsonObject result) throws Exception {
        JsonArray values = new JsonArray();
        for (String field : new String[]{"b", "c", "d", "e", "f", "g", "h", "i", "j"})
            values.add(part.getField(field).getFloat(node));
        result.add(name.isEmpty() ? "root" : name, values);
        Field children = part.getDeclaredField("n"); children.setAccessible(true);
        for (Map.Entry<?, ?> child : ((Map<?, ?>)children.get(node)).entrySet())
            capture(child.getValue(), child.getKey().toString(), result);
    }
    public static void main(String[] args) throws Exception {
        classes = JsonParser.parseString(Files.readString(Path.of(args[0]))).getAsJsonObject();
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        part = Class.forName("fyk"); layers = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        JsonObject clips = new JsonObject(); JsonArray samples = new JsonArray();
        Class<?> animator = type("animation.KeyframeAnimations");
        String animateName = spec("animation.KeyframeAnimations").getAsJsonObject("methods").get("animate#5").getAsString();
        Method animate = Arrays.stream(animator.getMethods()).filter(m -> m.getName().equals(animateName) && m.getParameterCount() == 5).findFirst().orElseThrow();
        for (String qualified : new TreeSet<>(classes.keySet())) {
            if (!qualified.startsWith("net.minecraft.client.animation.definitions.") || qualified.contains("$")) continue;
            String simple = qualified.substring(qualified.lastIndexOf('.') + 1);
            String kind = simple.replaceFirst("Animation$", "").toLowerCase(Locale.ROOT);
            JsonObject group = new JsonObject();
            JsonObject fields = classes.getAsJsonObject(qualified).getAsJsonObject("fields");
            for (String name : new TreeSet<>(fields.keySet())) {
                Field field = Class.forName(classes.getAsJsonObject(qualified).get("class").getAsString()).getDeclaredField(fields.get(name).getAsString());
                if (field.getType() != type("animation.AnimationDefinition") || !Modifier.isStatic(field.getModifiers())) continue;
                field.setAccessible(true); Object animation = field.get(null);
                String id = name.toLowerCase(Locale.ROOT).replaceFirst("^" + kind + "_", "");
                JsonObject definition = definition(animation); group.add(id, definition);
                double length = definition.get("length").getAsDouble();
                for (double seconds : new double[]{0, 0.137, length * 0.51, length * 0.87, length + 0.25}) {
                    Object root = root(kind);
                    Object model = type("model." + simple.replaceFirst("Animation$", "Model")).getConstructor(part).newInstance(root);
                    animate.invoke(null, model, animation, (long)(seconds * 1000), 1f, Class.forName("org.joml.Vector3f").getConstructor().newInstance());
                    JsonObject sample = new JsonObject(), transforms = new JsonObject();
                    sample.addProperty("kind", kind); sample.addProperty("clip", id); sample.addProperty("seconds", seconds);
                    capture(root, "", transforms); sample.add("parts", transforms); samples.add(sample);
                }
            }
            if (group.size() > 0) clips.add(kind, group);
        }
        JsonObject result = new JsonObject(); result.add("clips", clips); result.add("samples", samples);
        Class.forName("akt").getMethod("a", String.class).invoke(null, "STRUCTURA_ANIMATIONS=" + result);
    }
}
