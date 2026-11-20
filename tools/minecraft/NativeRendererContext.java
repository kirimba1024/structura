package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;

final class NativeRendererContext {
    static Class<?> type(String name) throws Exception { return Class.forName(name); }
    static Object allocate(String name) throws Exception { return ExtractEntityLocomotion.allocate.invoke(ExtractEntityLocomotion.memory, type(name)); }
    static Field field(Class<?> owner, Class<?> value) throws Exception {
        for (Class<?> current = owner; current != null; current = current.getSuperclass()) for (Field field : current.getDeclaredFields())
            if (!Modifier.isStatic(field.getModifiers()) && field.getType() == value) { field.setAccessible(true); return field; }
        throw new NoSuchFieldException(value.getName() + " in " + owner.getName());
    }
    static Object context() throws Exception {
        Object models = allocate("fyg"); field(type("fyg"), Map.class).set(models, type("fyh").getMethod("a").invoke(null));
        Constructor<?> constructor = type("gsl$a").getDeclaredConstructor(type("gqk"), type("akr")); constructor.setAccessible(true);
        Object entry = constructor.newInstance(allocate("gqk"), null);
        Map<Object, Object> anyAtlas = new HashMap<>() { @Override public Object get(Object key) { return entry; } };
        Object atlases = allocate("gsl"); field(type("gsl"), Map.class).set(atlases, anyAtlas);
        Object manager = allocate("gst"); field(type("gst"), type("gsl")).set(manager, atlases);
        Object shaper = allocate("gfs"); field(type("gfs"), type("gst")).set(shaper, manager);
        Object blocks = allocate("gft"); field(type("gft"), type("gfs")).set(blocks, shaper);
        return type("gkj$a").getConstructors()[0].newInstance(null, null, blocks, null, null, models, null);
    }
    static Map<String, Object> renderers(Set<String> ids) throws Exception {
        Object context = context(); Field ordinary = type("gkk").getDeclaredField("b"), players = type("gkk").getDeclaredField("c");
        ordinary.setAccessible(true); players.setAccessible(true);
        Map<?, ?> providers = (Map<?, ?>)ordinary.get(null), playerProviders = (Map<?, ?>)players.get(null);
        Map<String, Object> out = new HashMap<>();
        Method create = type("gkj").getMethod("create", type("gkj$a"));
        for (String id : ids) {
            Object provider;
            if (id.equals("player")) provider = playerProviders.entrySet().stream().filter(e -> e.getKey().toString().equalsIgnoreCase("wide")).findFirst().orElseThrow().getValue();
            else provider = providers.get(ExtractEquippedIdle.kind(id).value());
            if (provider == null) throw new IllegalStateException("Native renderer provider missing: " + id);
            out.put(id, create.invoke(provider, context));
        }
        return out;
    }
}
