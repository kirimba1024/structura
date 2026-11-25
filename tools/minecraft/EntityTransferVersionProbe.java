package dev.structura.tools;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

public final class EntityTransferVersionProbe {
    private static Class<?> COMPOUND;
    private static Class<?> PROVIDER;
    private static Class<?> STACK;
    private static Class<?> TAG;

    private static int count(Object entity, Object registries) throws Exception {
        List<Object> items = new ArrayList<>();
        if ((Boolean) COMPOUND.getMethod("b", String.class, int.class).invoke(entity, "Item", 10)) {
            items.add(COMPOUND.getMethod("p", String.class).invoke(entity, "Item"));
        }
        items.addAll((List<?>) COMPOUND.getMethod("c", String.class, int.class).invoke(entity, "Items", 10));
        int result = 0;
        for (Object item : items) {
            Optional<?> parsed = (Optional<?>) STACK.getMethod("a", PROVIDER, TAG).invoke(null, registries, item);
            if (parsed.isEmpty()) throw new AssertionError("Native ItemStack rejected " + item);
            Object saved = STACK.getMethod("b", PROVIDER, TAG).invoke(parsed.get(), registries, COMPOUND.getConstructor().newInstance());
            result += ((Number) COMPOUND.getMethod("h", String.class).invoke(saved, "count")).intValue();
        }
        for (Object child : (List<?>) COMPOUND.getMethod("c", String.class, int.class).invoke(entity, "Passengers", 10)) {
            result += count(child, registries);
        }
        return result;
    }

    public static void main(String[] arguments) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        COMPOUND = Class.forName("ub");
        PROVIDER = Class.forName("jo$a");
        STACK = Class.forName("cuq");
        TAG = Class.forName("uy");
        Class<?> fixerType = Class.forName("com.mojang.datafixers.DataFixer");
        Class<?> types = Class.forName("azw");
        Object registries = Class.forName("ka").getMethod("a", Class.forName("jz")).invoke(null, Class.forName("lt").getField("aA").get(null));
        Object fixer = Class.forName("azx").getMethod("a").invoke(null);
        Object type = types.getMethod("valueOf", String.class).invoke(null, "ENTITY_CHUNK");
        List<Path> paths;
        try (var files = Files.list(Path.of(arguments[0]))) {
            paths = files.filter(path -> path.toString().endsWith(".snbt")).sorted().toList();
        }
        if (paths.size() < 20) throw new AssertionError("Missing saved container inputs: " + paths.size());
        for (Path path : paths) {
            Object input = Class.forName("uz").getMethod("a", String.class).invoke(null, Files.readString(path));
            int version = ((Number) COMPOUND.getMethod("h", String.class).invoke(input, "DataVersion")).intValue();
            Object fixed = types.getMethod("a", fixerType, COMPOUND, int.class, int.class).invoke(type, fixer, input, version, 3955);
            int actual = 0;
            for (Object entity : (List<?>) COMPOUND.getMethod("c", String.class, int.class).invoke(fixed, "Entities", 10)) {
                actual += count(entity, registries);
            }
            if (actual != 64) throw new AssertionError(path + ": expected 64, loaded " + actual);
            System.out.println(path.getFileName() + ": header=" + version + ", native_count=" + actual);
        }
        System.out.println("VERIFIED_ENTITY_CONTAINERS=" + paths.size());
    }
}
