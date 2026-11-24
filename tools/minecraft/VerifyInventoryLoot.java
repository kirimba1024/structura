package dev.structura.tools;

import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;

public final class VerifyInventoryLoot {
    private static Class<?> compound;
    private static Class<?> provider;
    private static Object registries;

    private static Object block(Object data, String id) throws Exception {
        Class<?> types = Class.forName("dqj");
        Field valid = Arrays.stream(types.getDeclaredFields()).filter(field -> field.getType() == Set.class).findFirst().orElseThrow();
        valid.setAccessible(true);
        for (Field field : types.getFields()) {
            if (field.getType() != types || !Modifier.isStatic(field.getModifiers())) continue;
            Object type = field.get(null);
            if (!types.getMethod("a", types).invoke(null, type).toString().equals(id)) continue;
            Object block = ((Set<?>) valid.get(type)).iterator().next();
            Object state = Class.forName("dfy").getMethod("o").invoke(block);
            Class<?> position = Class.forName("jd");
            Object zero = position.getConstructor(int.class, int.class, int.class).newInstance(0, 0, 0);
            return Class.forName("dqh").getMethod("a", position, Class.forName("dtc"), compound, provider).invoke(null, zero, state, data, registries);
        }
        throw new IllegalArgumentException(id);
    }

    private static Object vehicle(Object data, String id) throws Exception {
        Class<?> types = Class.forName("bsx");
        for (Field field : types.getFields()) {
            if (field.getType() != types || !Modifier.isStatic(field.getModifiers())) continue;
            Object type = field.get(null);
            if (!types.getMethod("a", types).invoke(null, type).toString().equals(id)) continue;
            Class<?> entityClass = Class.forName(id.equals("minecraft:chest_minecart") ? "cpa" : "cpd");
            Object entity = entityClass.getConstructor(types, Class.forName("dcw")).newInstance(type, null);
            Class.forName("cox").getMethod("b", compound, provider).invoke(entity, data, registries);
            return entity;
        }
        throw new IllegalArgumentException(id);
    }

    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        compound = Class.forName("ub");
        provider = Class.forName("jo$a");
        registries = Class.forName("ka").getMethod("a", Class.forName("jz")).invoke(null, Class.forName("lt").getField("aA").get(null));
        int checked = 0;
        for (String argument : args) {
            Object data = Class.forName("uz").getMethod("a", String.class).invoke(null, Files.readString(Path.of(argument)));
            String id = (String) compound.getMethod("l", String.class).invoke(data, "id");
            String loot = (String) compound.getMethod("l", String.class).invoke(data, "LootTable");
            boolean vehicle = id.endsWith("minecart");
            Object loaded = vehicle ? vehicle(data, id) : block(data, id);
            Object saved;
            if (vehicle) {
                saved = compound.getConstructor().newInstance();
                Class.forName("cox").getMethod("a", compound, provider).invoke(loaded, saved, registries);
            } else {
                saved = Class.forName("dqh").getMethod("b", provider).invoke(loaded, registries);
            }
            Object expected = compound.getMethod("c", String.class, int.class).invoke(data, "Items", 10);
            Object actual = compound.getMethod("c", String.class, int.class).invoke(saved, "Items", 10);
            String retained = (String) compound.getMethod("l", String.class).invoke(saved, "LootTable");
            if (!loot.equals(retained) || (loot.isEmpty() ? !actual.equals(expected) : !((List<?>) actual).isEmpty())) {
                throw new AssertionError(argument + ": native inventory changed; expected " + expected + ", saved " + saved);
            }
            System.out.println("VERIFIED_INVENTORY=" + Path.of(argument).getFileName() + ";mode=" + (loot.isEmpty() ? "items" : "loot") + ";items=" + ((List<?>) actual).size());
            checked++;
        }
        if (checked != 36) throw new AssertionError("Expected 36 saved inventory phases, got " + checked);
        System.out.println("VERIFIED_INVENTORIES=" + checked);
    }
}
