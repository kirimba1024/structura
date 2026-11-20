package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;
import org.joml.Matrix4f;

public final class ExtractNamedRoots {
    record State(String kind, String type, String value) {}
    static void value(Object entity, Class<?> owner, String name, Object value) throws Exception { ExtractEntityLocomotion.field(owner, name).set(entity, value); }
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        Class<?> base = Class.forName("bsr"), living = Class.forName("btn"), pose = Class.forName("fbi");
        ExtractSpecialRoots.entityType = base; ExtractSpecialRoots.living = living; ExtractSpecialRoots.pose = pose; ExtractSpecialRoots.vertex = Class.forName("fbm");
        ExtractEntityIdle.part = Class.forName("fyk"); ExtractEntityIdle.definitions = (Map<?, ?>)Class.forName("fyh").getMethod("a").invoke(null);
        Field access = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null); ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        Set<String> kinds = Set.of("pufferfish", "slime", "magma_cube", "phantom", "wither");
        Map<String, Object> renderers = NativeRendererContext.renderers(kinds);
        List<State> states = new ArrayList<>();
        for (String kind : new TreeSet<>(kinds)) {
            int[] numbers = kind.equals("pufferfish") ? new int[]{-1, 0, 1, 2} : kind.equals("phantom") ? new int[]{0, 1, 5, 64}
                : kind.equals("wither") ? new int[]{0, 1, 110, 220, 440, 881} : new int[]{0, 1, 3, 126};
            for (int number : numbers) states.add(new State(kind, "int", Integer.toString(number)));
            if (!kind.equals("wither")) {
                states.add(new State(kind, "long", "9007199254740993")); states.add(new State(kind, "double", "1.75"));
                if (kind.equals("slime") || kind.equals("magma_cube")) states.add(new State(kind, "int", "2147483647"));
            }
        }
        Method dimensions = living.getDeclaredMethod("e", Class.forName("bua")); dimensions.setAccessible(true);
        JsonObject profiles = new JsonObject(); JsonArray samples = new JsonArray();
        for (State state : states) for (boolean named : new boolean[]{false, true}) for (boolean rider : new boolean[]{false, true}) for (float pitch : new float[]{-35, 30, 80}) {
            var registered = ExtractEquippedIdle.kind(state.kind()); Object entity = ExtractEntityLocomotion.entity(registered.entity(), state.kind(), 0, false);
            for (Field field : base.getDeclaredFields()) if (!Modifier.isStatic(field.getModifiers()) && field.getType() == Class.forName("bsx")) { field.setAccessible(true); field.set(entity, registered.value()); }
            String key = state.kind().equals("pufferfish") ? "PuffState" : state.kind().equals("wither") ? "Invul" : "Size";
            Object tag = NativeNumericInputs.tag(state.type(), state.value(), key);
            int raw = (Integer)Class.forName("ub").getMethod("h", String.class).invoke(tag, key), nativeState;
            if (state.kind().equals("pufferfish")) {
                ExtractDeathRoots.stored(entity, registered.entity(), "e", raw); nativeState = (Integer)registered.entity().getMethod("gm").invoke(entity);
            } else if (state.kind().equals("slime") || state.kind().equals("magma_cube")) {
                int size = Math.max(1, Math.min(127, raw + 1)); ExtractDeathRoots.stored(entity, Class.forName("ckm"), "cd", size);
                nativeState = (Integer)Class.forName("ckm").getMethod("gl").invoke(entity);
            } else if (state.kind().equals("phantom")) {
                ExtractDeathRoots.stored(entity, registered.entity(), "d", Math.max(0, Math.min(64, raw))); nativeState = (Integer)registered.entity().getMethod("s").invoke(entity);
            } else {
                ExtractDeathRoots.stored(entity, registered.entity(), "cc", raw); nativeState = (Integer)registered.entity().getMethod("x").invoke(entity);
            }
            if (base.getMethod("am").invoke(entity) != registered.value()) throw new IllegalStateException("EntityType mismatch");
            Object size = dimensions.invoke(entity, Class.forName("bua").getField("a").get(null)); value(entity, base, "bd", size);
            if (named) ExtractDeathRoots.stored(entity, base, "aQ", Optional.of(Class.forName("wz").getMethod("b", String.class).invoke(null, "Dinnerbone")));
            boolean inverted = (Boolean)Class.forName("glk").getMethod("e", living).invoke(null, entity);
            if (inverted != named) throw new IllegalStateException("Native named root mismatch");
            Object vehicle = rider ? ExtractEntityLocomotion.allocate.invoke(ExtractEntityLocomotion.memory, ExtractEquippedIdle.kind("horse").entity()) : null;
            value(entity, base, "q", vehicle);
            if ((Boolean)base.getMethod("bS").invoke(entity) != rider) throw new IllegalStateException("Native passenger mismatch");
            String modelKey = state.kind().equals("pufferfish") ? "pufferfish_" + (nativeState == 0 ? "small" : nativeState == 1 ? "medium" : "big") : state.kind();
            Object renderer = renderers.get(state.kind()), model = Class.forName("glk").getMethod("a").invoke(renderer);
            Object root;
            if (state.kind().equals("slime")) {
                Object layer = Class.forName("fyj").getField("bt").get(null); root = ExtractEntityIdle.definitions.get(layer).getClass().getMethod("a").invoke(ExtractEntityIdle.definitions.get(layer));
            } else root = ExtractEntityIdle.root(modelKey);
            Class<?> modelType = state.kind().equals("pufferfish") ? Class.forName(nativeState == 0 ? "fwt" : nativeState == 1 ? "fws" : "fwr") : model.getClass();
            model = modelType.getConstructor(ExtractEntityIdle.part).newInstance(root); modelType.getField("e").setBoolean(model, false); modelType.getField("d").setBoolean(model, rider);
            JsonObject input = new JsonObject(); input.addProperty("kind", state.kind()); input.addProperty("field", key); input.addProperty("type", state.type()); input.addProperty("value", state.value());
            input.addProperty("state", nativeState); input.addProperty("named", named); input.addProperty("rider", rider); input.addProperty("pitch", pitch); input.addProperty("modelKey", modelKey);
            input.addProperty("width", (Float)Class.forName("bsu").getMethod("a").invoke(size)); input.addProperty("height", (Float)Class.forName("bsu").getMethod("b").invoke(size));
            input.addProperty("eye", (Float)Class.forName("bsu").getMethod("c").invoke(size));
            String id = Integer.toString(profiles.size()); profiles.add(id, input);
            for (float yaw : new float[]{0, 137}) for (int death : new int[]{0, 4}) {
                value(entity, living, "aQ", death);
                for (String name : new String[]{"aY", "aZ", "ba", "bb"}) value(entity, living, name, yaw);
                for (String name : new String[]{"P", "aE"}) value(entity, base, name, pitch);
                float body = rider ? ExtractRidingPose.body(yaw, 25) : yaw, head = yaw - body;
                ExtractEntityLocomotion.method(modelType, 4).invoke(model, entity, 0f, 0f, 0f);
                ExtractEntityLocomotion.method(modelType, 6).invoke(model, entity, 0f, 0f, 0f, inverted ? -head : head, inverted ? -pitch : pitch);
                Matrix4f matrix = ExtractSpecialRoots.matrix(ExtractSpecialRoots.stack(renderer, entity, body)).scale(1f / 16);
                if (!(Math.abs(matrix.determinant()) > 1e-12f)) throw new IllegalStateException("Singular native named matrix: " + state);
                JsonObject all = new JsonObject(), heads = new JsonObject(); ExtractEntityIdle.capture(root, "", all);
                for (var entry : all.entrySet()) if (entry.getKey().matches(".*(^|/)(head|center_head|left_head|right_head)$")) heads.add(entry.getKey(), entry.getValue());
                JsonObject sample = new JsonObject(); sample.addProperty("profile", id); sample.addProperty("yaw", yaw); sample.addProperty("death", death);
                sample.add("root", ExtractSpecialRoots.values(matrix)); sample.add("heads", heads); samples.add(sample);
            }
        }
        JsonObject out = new JsonObject(); out.addProperty("version", "1.21.1"); out.add("profiles", profiles); out.add("samples", samples); out.add("numeric_inputs", NativeNumericInputs.capture());
        System.out.println("STRUCTURA_NAMED_ROOTS=" + out);
    }
}
