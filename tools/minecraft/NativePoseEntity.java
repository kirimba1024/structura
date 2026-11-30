package dev.structura.tools;

import java.lang.reflect.*;
import java.lang.invoke.MethodHandles;
import java.util.*;

public final class NativePoseEntity {
    static Object memory;
    static Method allocate;

    static Field field(Class<?> type, String name) throws Exception {
        for (Class<?> current = type; current != null; current = current.getSuperclass()) {
            try { Field value = current.getDeclaredField(name); value.setAccessible(true); return value; }
            catch (NoSuchFieldException ignored) {}
        }
        throw new NoSuchFieldException(name);
    }
    static Object entity(Class<?> type) throws Exception {
        return entity(type, type);
    }
    static Object entity(Class<?> type, Class<?> definitions) throws Exception {
        Object entity = allocate.invoke(memory, type);
        field(Class.forName("bsr"), "r").set(entity, allocate.invoke(memory, Class.forName("aqu")));
        Object emptyStack = null;
        for (Field value : Class.forName("cuq").getFields()) {
            if (Modifier.isStatic(value.getModifiers()) && value.getType() == Class.forName("cuq")) { emptyStack = value.get(null); break; }
        }
        for (Class<?> current = type; current != null; current = current.getSuperclass()) for (Field value : current.getDeclaredFields()) {
            if (Modifier.isStatic(value.getModifiers()) || value.getType().isPrimitive()) continue;
            value.setAccessible(true); Class<?> target = value.getType();
            if (target == float[].class) value.set(entity, new float[3]);
            else if (target.getName().equals("com.google.common.collect.ImmutableList")) value.set(entity, com.google.common.collect.ImmutableList.of());
            else if (target == Map.class) value.set(entity, new HashMap<>());
            else if (target.getName().equals("exc")) value.set(entity, target.getConstructor(double.class, double.class, double.class).newInstance(0d, 0d, 0d));
            else if (target.getName().equals("cuq")) value.set(entity, emptyStack);
            else if (target.getName().equals("jv")) value.set(entity, target.getMethod("a", int.class, Object.class).invoke(null, 4, emptyStack));
            else if (target.getName().equals("bsm")) value.set(entity, target.getConstructor().newInstance());
        }
        Class<?> builderType = Class.forName("aka$a"); Object builder = builderType.getConstructors()[0].newInstance(entity);
        Method add = builderType.getMethod("a", Class.forName("ajw"), Object.class);
        String[] keys = {"ap", "aP", "aQ", "aR", "aS", "aT", "at", "aU"};
        Object[] defaults = {(byte)0, 300, Optional.empty(), false, false, false, Class.forName("bua").getEnumConstants()[0], 0};
        for (int i = 0; i < keys.length; i++) add.invoke(builder, field(Class.forName("bsr"), keys[i]).get(null), defaults[i]);
        for (Class<?> current = definitions; current != null; current = current.getSuperclass()) {
            try {
                Method define = current.getDeclaredMethod("a", builderType); define.setAccessible(true);
                if (definitions == type) define.invoke(entity, builder);
                else {
                    try { MethodHandles.privateLookupIn(current, MethodHandles.lookup()).unreflectSpecial(define, current).bindTo(entity).invokeWithArguments(builder); }
                    catch (Throwable error) { throw new ReflectiveOperationException("Native base data definition failed", error); }
                }
                break;
            }
            catch (NoSuchMethodException ignored) {}
        }
        if (definitions != type) {
            Object[] values = (Object[])field(builderType, "b").get(builder);
            for (Class<?> current = type; current != null; current = current.getSuperclass()) for (Field key : current.getDeclaredFields()) {
                if (!Modifier.isStatic(key.getModifiers()) || key.getType() != Class.forName("ajw")) continue;
                key.setAccessible(true); Object accessor = key.get(null);
                int index = (Integer)key.getType().getMethod("a").invoke(accessor);
                if (values[index] != null) continue;
                Type target = ((ParameterizedType)key.getGenericType()).getActualTypeArguments()[0];
                if (target instanceof ParameterizedType parameter) target = parameter.getRawType();
                Object value = null;
                if (target == Byte.class) value = (byte)0;
                else if (target == Integer.class) value = 0;
                else if (target == Boolean.class) value = false;
                else if (target == Float.class) value = 0f;
                else if (target == Optional.class) value = Optional.empty();
                add.invoke(builder, accessor, value);
            }
        }
        field(Class.forName("bsr"), "ao").set(entity, builderType.getMethod("a").invoke(builder));
        return entity;
    }
    static Method method(Class<?> type, int count) {
        return Arrays.stream(type.getMethods()).filter(m -> m.getName().equals("a") && m.getParameterCount() == count && !m.isBridge()
            && !m.getParameterTypes()[0].isPrimitive() && m.getParameterTypes()[1] == float.class).findFirst().orElseThrow();
    }
}
