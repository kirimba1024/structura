package dev.structura.tools;

import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;

public final class PackInventoryLoadProbe {
    private final int version;
    private final String[] names;
    private final Class<?> tag;
    private final Class<?> types;
    private final Class<?> level;
    private final Object world;
    private final Field factory;
    private final Field inventory;

    private PackInventoryLoadProbe(int version) throws Exception {
        this.version = version;
        names = switch (version) {
            case 3700 -> "aa ahi blz ctp and sn tl bzw bzx bkj iu it kd as J bC cp Count".split(" ");
            case 3837 -> "aa alh btb dbz arf us vq chj chk bre jw jv lp aw I bF cs count".split(" ");
            case 3955 -> "ab akt bsx dcw aqu ub uz chh chi bra ka jz lt aA I bF cw count".split(" ");
            default -> throw new IllegalArgumentException("Unsupported native profile: " + version);
        };
        Class.forName(names[0]).getMethod("a").invoke(null);
        Class.forName(names[1]).getMethod("a").invoke(null);
        types = Class.forName(names[2]);
        level = Class.forName(names[3]);
        tag = Class.forName(names[5]);
        Class<?> unsafeClass = Class.forName("sun.misc.Unsafe");
        Field access = unsafeClass.getDeclaredField("theUnsafe");
        access.setAccessible(true);
        world = unsafeClass.getMethod("allocateInstance", Class.class).invoke(access.get(null), Class.forName(names[4]));
        Object registries = Class.forName(names[10]).getMethod("a", Class.forName(names[11]))
            .invoke(null, Class.forName(names[12]).getField(names[13]).get(null));
        Field registry = level.getDeclaredField(names[14]);
        registry.setAccessible(true);
        registry.set(world, registries);
        factory = types.getDeclaredField(names[15]);
        factory.setAccessible(true);
        inventory = Class.forName(names[8]).getDeclaredField(names[16]);
        inventory.setAccessible(true);
    }

    private Object parse(String text) throws Exception {
        return Class.forName(names[6]).getMethod("a", String.class).invoke(null, text);
    }

    private record Loaded(Object saved, int internalSize) {}

    private Loaded load(Object input) throws Exception {
        String id = (String) tag.getMethod("l", String.class).invoke(input, "id");
        Object type = ((Optional<?>) types.getMethod("a", String.class).invoke(null, id)).orElseThrow();
        Object entity = Class.forName(names[2] + "$b").getMethod("create", types, level).invoke(factory.get(type), type, world);
        Class.forName(names[7]).getMethod("a", tag).invoke(entity, input);
        Object saved = tag.getConstructor().newInstance();
        Class.forName(names[7]).getMethod("b", tag).invoke(entity, saved);
        int capacity = ((Number) Class.forName(names[9]).getMethod("b").invoke(inventory.get(entity))).intValue();
        return new Loaded(saved, capacity);
    }

    private List<?> items(Object input) throws Exception {
        return (List<?>) tag.getMethod("c", String.class, int.class).invoke(input, "Items", 10);
    }

    private int amount(Object input) throws Exception {
        int count = 0;
        for (Object item : items(input)) {
            if (!tag.getMethod("l", String.class).invoke(item, "id").equals("minecraft:diamond")) throw new AssertionError(item);
            count += ((Number) tag.getMethod("h", String.class).invoke(item, names[17])).intValue();
        }
        return count;
    }

    private void profiles() throws Exception {
        int checked = 0;
        for (String kind : List.of("donkey", "mule", "llama", "trader_llama")) {
            int[] strengths = kind.endsWith("llama") ? new int[] {Integer.MIN_VALUE, -1, 0, 1, 2, 3, 4, 5, 6} : new int[] {Integer.MIN_VALUE};
            for (int chest : new int[] {-1, 0, 1}) for (int strength : strengths) {
                List<Integer> slots = new ArrayList<>();
                int capacity = -1;
                for (int slot = -2; slot <= 26; slot++) {
                    String text = "{id:\"minecraft:" + kind + "\",UUID:[I;0,0,0,42],Pos:[0.25d,0.0d,0.25d],Tame:1b,Age:0,Health:20.0f"
                        + (chest < 0 ? "" : ",ChestedHorse:" + chest + "b")
                        + (strength == Integer.MIN_VALUE ? "" : ",Strength:" + strength)
                        + ",Items:[{Slot:" + slot + "b,id:\"minecraft:diamond\"," + names[17] + ":64" + (version == 3700 ? "b" : "") + "}]}";
                    Loaded loaded = load(parse(text));
                    capacity = loaded.internalSize;
                    int count = amount(loaded.saved);
                    if (count != 0 && count != 64) throw new AssertionError(loaded.saved);
                    if (count == 64) {
                        if (items(loaded.saved).size() != 1) throw new AssertionError(loaded.saved);
                        int actual = ((Number) tag.getMethod("f", String.class).invoke(items(loaded.saved).get(0), "Slot")).intValue();
                        if (actual != slot) throw new AssertionError("Native changed slot " + slot + " to " + actual);
                        slots.add(slot);
                    }
                    checked++;
                }
                System.out.println("PACK_PROFILE=" + version + ";id=" + kind + ";chest=" + chest + ";strength="
                    + (strength == Integer.MIN_VALUE ? "missing" : strength) + ";native_internal_size=" + capacity + ";native_capacity=" + slots.size() + ";slots=" + slots);
            }
        }
        if (checked != 1740) throw new AssertionError("Unexpected profile count: " + checked);
        System.out.println("VERIFIED_PACK_PROFILE_INPUTS=" + checked);
    }

    private Object upgrade(Object entity, int source) throws Exception {
        if (source == version) return entity;
        if (version != 3955) throw new IllegalArgumentException("Missing native upgrade profile: " + source + " -> " + version);
        Object input = Class.forName(names[6]).getMethod("a", String.class).invoke(null, "{Entities:[" + entity + "]}");
        Class<?> fixers = Class.forName("azw"), fixer = Class.forName("com.mojang.datafixers.DataFixer");
        Object type = fixers.getMethod("valueOf", String.class).invoke(null, "ENTITY_CHUNK");
        Object upgraded = fixers.getMethod("a", fixer, tag, int.class, int.class)
            .invoke(type, Class.forName("azx").getMethod("a").invoke(null), input, source, version);
        return ((List<?>) tag.getMethod("c", String.class, int.class).invoke(upgraded, "Entities", 10)).get(0);
    }

    private void saved(Path folder) throws Exception {
        int checked = 0;
        List<Path> paths;
        try (var files = Files.list(folder)) { paths = files.filter(p -> p.toString().endsWith(".snbt")).sorted().toList(); }
        for (Path path : paths) {
            Object record = Class.forName(names[6]).getMethod("a", String.class).invoke(null, Files.readString(path));
            if (((Number) tag.getMethod("h", String.class).invoke(record, "GameVersion")).intValue() != version) continue;
            int source = ((Number) tag.getMethod("h", String.class).invoke(record, "SourceVersion")).intValue();
            int expected = ((Number) tag.getMethod("h", String.class).invoke(record, "ExpectedCount")).intValue();
            int capacity = ((Number) tag.getMethod("h", String.class).invoke(record, "ExpectedCapacity")).intValue();
            int slot = ((Number) tag.getMethod("h", String.class).invoke(record, "ExpectedSlot")).intValue();
            Object entity = tag.getMethod("p", String.class).invoke(record, "Entity");
            Loaded loaded = load(upgrade(entity, source));
            int count = amount(loaded.saved);
            int actualCapacity = loaded.internalSize - (version == 3700 ? 2 : 1);
            if (count != expected || actualCapacity != capacity || items(loaded.saved).size() != (expected == 0 ? 0 : 1)) {
                throw new AssertionError(path + ": expected count/capacity=" + expected + "/" + capacity
                    + ", native=" + count + "/" + actualCapacity + ", saved=" + loaded.saved);
            }
            if (expected != 0 && ((Number) tag.getMethod("f", String.class).invoke(items(loaded.saved).get(0), "Slot")).intValue() != slot) {
                throw new AssertionError(path + ": native slot changed, saved=" + loaded.saved);
            }
            System.out.println("PACK_SAVED_FILE=" + path.getFileName() + ";native_count=" + count + ";native_capacity=" + actualCapacity);
            checked++;
        }
        if (checked == 0) throw new AssertionError("Missing saved animal inputs for " + version);
        System.out.println("VERIFIED_PACK_SAVED_FILES=" + checked);
    }

    public static void main(String[] args) throws Exception {
        PackInventoryLoadProbe probe = new PackInventoryLoadProbe(Integer.parseInt(args[0]));
        if (args.length == 1) probe.profiles(); else probe.saved(Path.of(args[1]));
    }
}
