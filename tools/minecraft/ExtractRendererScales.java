import com.google.gson.*;
import java.lang.reflect.*;
import java.util.*;

class NativeScaledVillager extends cmk { boolean baby; NativeScaledVillager() { super(null, null); } @Override public boolean o_() { return baby; } }
class NativeScaledStrider extends ckq { boolean baby; NativeScaledStrider() { super(null, null); } @Override public boolean o_() { return baby; } }
class NativeScaledWither extends ciu { int invulnerable; NativeScaledWither() { super(null, null); } @Override public int x() { return invulnerable; } }
class NativeScaledPhantom extends ckf { int size; NativeScaledPhantom() { super(null, null); } @Override public int s() { return size; } }
class NativeScaledSlime extends ckm { int size; NativeScaledSlime() { super(null, null); } @Override public int gl() { return size; } }
class NativeScaledMagmaCube extends ckc { int size; NativeScaledMagmaCube() { super(null, null); } @Override public int gl() { return size; } }

public class ExtractRendererScales {
    static sun.misc.Unsafe unsafe;
    static final Map<Class<?>, Class<?>> concrete = Map.of(chi.class, chk.class, cjk.class, cks.class, gdy.class, geb.class);

    static Field field(Class<?> type, Class<?> valueType) throws Exception {
        for (Class<?> c = type; c != null; c = c.getSuperclass())
            for (Field f : c.getDeclaredFields())
                if (!Modifier.isStatic(f.getModifiers()) && f.getType() == valueType) { f.setAccessible(true); return f; }
        throw new NoSuchFieldException(valueType.getName() + " in " + type.getName());
    }

    static Object allocate(Class<?> type) throws Exception { return unsafe.allocateInstance(concrete.getOrDefault(type, type)); }

    static Class<?> scaledEntity(Class<?> renderer) {
        for (Class<?> c = renderer; c != glk.class; c = c.getSuperclass())
            for (Method m : c.getDeclaredMethods())
                if (m.getName().equals("a") && !m.isBridge() && m.getReturnType() == void.class && m.getParameterCount() == 3
                    && m.getParameterTypes()[1] == fbi.class && m.getParameterTypes()[2] == float.class && btn.class.isAssignableFrom(m.getParameterTypes()[0])) return m.getParameterTypes()[0];
        return null;
    }

    static JsonArray matrix(Method scale, Object renderer, Object entity) throws Exception {
        fbi stack = new fbi();
        scale.invoke(renderer, entity, stack, 0f);
        JsonArray values = new JsonArray();
        for (float value : stack.c().a().get(new float[16])) values.add(value);
        return values;
    }

    static List<Object[]> variants(String path, Class<?> entity) throws Exception {
        List<Object[]> result = new ArrayList<>();
        switch (path) {
            case "villager" -> { for (boolean baby : new boolean[]{false, true}) { NativeScaledVillager v = (NativeScaledVillager) allocate(NativeScaledVillager.class); v.baby = baby; result.add(new Object[]{baby ? "baby" : "adult", v}); } }
            case "strider" -> { for (boolean baby : new boolean[]{false, true}) { NativeScaledStrider v = (NativeScaledStrider) allocate(NativeScaledStrider.class); v.baby = baby; result.add(new Object[]{baby ? "baby" : "adult", v}); } }
            case "wither" -> { for (int value : new int[]{0, 1, 110, 220}) { NativeScaledWither v = (NativeScaledWither) allocate(NativeScaledWither.class); v.invulnerable = value; result.add(new Object[]{"invul-" + value, v}); } }
            case "phantom" -> { for (int value : new int[]{0, 1, 5, 64}) { NativeScaledPhantom v = (NativeScaledPhantom) allocate(NativeScaledPhantom.class); v.size = value; result.add(new Object[]{"size-" + value, v}); } }
            case "slime" -> { for (int value : new int[]{1, 2, 4, 127}) { NativeScaledSlime v = (NativeScaledSlime) allocate(NativeScaledSlime.class); v.size = value; result.add(new Object[]{"size-" + value, v}); } }
            case "magma_cube" -> { for (int value : new int[]{1, 2, 4, 127}) { NativeScaledMagmaCube v = (NativeScaledMagmaCube) allocate(NativeScaledMagmaCube.class); v.size = value; result.add(new Object[]{"size-" + value, v}); } }
            default -> result.add(new Object[]{"default", entity == null ? null : allocate(entity)});
        }
        return result;
    }

    static gkj.a context() throws Exception {
        Field access = sun.misc.Unsafe.class.getDeclaredField("theUnsafe"); access.setAccessible(true); unsafe = (sun.misc.Unsafe) access.get(null);
        fyg models = (fyg) unsafe.allocateInstance(fyg.class);
        field(fyg.class, Map.class).set(models, fyh.a());
        Class<?> entryType = Class.forName("gsl$a");
        Constructor<?> entryConstructor = entryType.getDeclaredConstructor(gqk.class, akr.class); entryConstructor.setAccessible(true);
        Object entry = entryConstructor.newInstance(unsafe.allocateInstance(gqk.class), null);
        Map<Object, Object> anyAtlas = new HashMap<>() { @Override public Object get(Object key) { return entry; } };
        Object atlases = unsafe.allocateInstance(gsl.class); field(gsl.class, Map.class).set(atlases, anyAtlas);
        Object manager = unsafe.allocateInstance(gst.class); field(gst.class, gsl.class).set(manager, atlases);
        Object shaper = unsafe.allocateInstance(gfs.class); field(gfs.class, gst.class).set(shaper, manager);
        Object blocks = unsafe.allocateInstance(gft.class); field(gft.class, gfs.class).set(blocks, shaper);
        return new gkj.a(null, null, (gft) blocks, null, null, models, null);
    }

    static Map<String, Object> renderers(JsonObject failures) throws Exception {
        gkj.a context = context();
        Field providersField = gkk.class.getDeclaredField("b"); providersField.setAccessible(true);
        Field playersField = gkk.class.getDeclaredField("c"); playersField.setAccessible(true);
        List<Object[]> providers = new ArrayList<>();
        for (Map.Entry<?, ?> provider : ((Map<?, ?>) providersField.get(null)).entrySet())
            providers.add(new Object[]{lt.f.b((bsx<?>) provider.getKey()).toString(), provider.getValue()});
        for (Map.Entry<?, ?> provider : ((Map<?, ?>) playersField.get(null)).entrySet())
            providers.add(new Object[]{"minecraft:player#" + provider.getKey().toString().toLowerCase(Locale.ROOT), provider.getValue()});
        Map<String, Object> result = new LinkedHashMap<>();
        for (Object[] item : providers) {
            try {
                Object renderer = ((gkj<?>) item[1]).create(context);
                if (renderer instanceof glk) result.put((String) item[0], renderer);
            } catch (Throwable error) { failures.addProperty((String) item[0], error.toString()); }
        }
        return result;
    }

    public static void main(String[] args) throws Exception {
        ab.a(); akt.a();
        Method scale = glk.class.getDeclaredMethod("a", btn.class, fbi.class, float.class); scale.setAccessible(true);
        JsonObject out = new JsonObject(), types = new JsonObject(), failures = new JsonObject();
        for (Map.Entry<String, Object> item : renderers(failures).entrySet()) {
            String id = item.getKey();
            Object renderer = item.getValue();
            Class<?> entity = scaledEntity(renderer.getClass());
            JsonObject record = new JsonObject(), values = new JsonObject();
            record.addProperty("renderer", renderer.getClass().getName());
            record.addProperty("overridesScale", entity != null);
            String path = id.substring(id.indexOf(':') + 1).split("#")[0];
            for (Object[] variant : variants(path, entity)) {
                if (variant[1] == null) { values.add((String) variant[0], new Gson().toJsonTree(new float[]{1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1})); continue; }
                try { values.add((String) variant[0], matrix(scale, renderer, variant[1])); }
                catch (InvocationTargetException error) { failures.addProperty(id + "#" + variant[0], String.valueOf(error.getCause())); }
            }
            record.add("scale", values);
            types.add(id, record);
        }
        out.addProperty("version", "1.21.1");
        out.add("types", types);
        out.add("failures", failures);
        akt.a("RENDERER_SCALES=" + out);
    }
}
