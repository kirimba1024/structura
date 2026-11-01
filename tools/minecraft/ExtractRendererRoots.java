import com.google.gson.*;
import java.lang.reflect.*;
import java.util.*;

class NativeRootPhantom extends ckf {
    int size; float pitch;
    NativeRootPhantom() { super(null, null); }
    @Override public int s() { return size; }
    @Override public float dG() { return pitch; }
    @Override public boolean cp() { return false; }
    @Override public bua at() { return bua.a; }
    @Override public boolean fn() { return false; }
    @Override public boolean ai() { return false; }
}

public class ExtractRendererRoots {
    static Method rotations, scale;

    static JsonArray chain(Object renderer, Object entity, float yaw) throws Exception {
        fbi stack = new fbi();
        rotations.invoke(renderer, entity, stack, 0f, yaw, 0f, 1f);
        stack.b(-1f, -1f, 1f);
        scale.invoke(renderer, entity, stack, 0f);
        stack.a(0f, -1.501f, 0f);
        stack.b(0.0625f, 0.0625f, 0.0625f);
        JsonArray values = new JsonArray();
        for (float value : stack.c().a().get(new float[16])) values.add(value);
        return values;
    }

    public static void main(String[] args) throws Exception {
        ab.a(); akt.a();
        JsonObject failures = new JsonObject();
        Map<String, Object> renderers = ExtractRendererScales.renderers(failures);
        rotations = glk.class.getDeclaredMethod("a", btn.class, fbi.class, float.class, float.class, float.class, float.class); rotations.setAccessible(true);
        scale = glk.class.getDeclaredMethod("a", btn.class, fbi.class, float.class); scale.setAccessible(true);
        float[] yaws = {0f, 90f, 237f};
        JsonObject out = new JsonObject(), roots = new JsonObject();
        for (Object[] squid : new Object[][]{{"minecraft:squid", cgd.class}, {"minecraft:glow_squid", bte.class}}) {
            Object renderer = renderers.get((String) squid[0]), entity = ExtractRendererScales.unsafe.allocateInstance((Class<?>) squid[1]);
            JsonObject values = new JsonObject();
            values.addProperty("renderer", renderer.getClass().getName());
            for (float yaw : yaws) values.add("yaw-" + (int) yaw, chain(renderer, entity, yaw));
            roots.add((String) squid[0], values);
        }
        Object phantomRenderer = renderers.get("minecraft:phantom");
        JsonObject phantom = new JsonObject();
        phantom.addProperty("renderer", phantomRenderer.getClass().getName());
        for (int size : new int[]{0, 5}) for (float pitch : new float[]{-90f, -30f, 0f, 45f, 90f}) for (float yaw : yaws) {
            NativeRootPhantom entity = (NativeRootPhantom) ExtractRendererScales.unsafe.allocateInstance(NativeRootPhantom.class);
            entity.size = size; entity.pitch = pitch;
            phantom.add("size-" + size + "-pitch-" + (int) pitch + "-yaw-" + (int) yaw, chain(phantomRenderer, entity, yaw));
        }
        roots.add("minecraft:phantom", phantom);
        out.addProperty("version", "1.21.1");
        out.add("roots", roots);
        out.add("failures", failures);
        akt.a("RENDERER_ROOTS=" + out);
    }
}
