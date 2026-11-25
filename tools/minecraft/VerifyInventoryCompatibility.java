package dev.structura.tools;

import java.nio.file.*;
import java.util.*;

public final class VerifyInventoryCompatibility {
    public static void main(String[] args) throws Exception {
        int game = Integer.parseInt(args[0]);
        boolean modern = game == 3955;
        if (!modern && game != 3700) throw new IllegalArgumentException("Unverified game version " + game);
        Class.forName(modern ? "ab" : "aa").getMethod("a").invoke(null);
        Class.forName(modern ? "akt" : "ahi").getMethod("a").invoke(null);
        Class<?> compound = Class.forName(modern ? "ub" : "sn");
        Class<?> parser = Class.forName(modern ? "uz" : "tl");
        Class<?> stack = Class.forName(modern ? "cuq" : "cmy");
        Class<?> provider = modern ? Class.forName("jo$a") : null;
        Class<?> tag = modern ? Class.forName("uy") : null;
        Object registries = modern ? Class.forName("ka").getMethod("a", Class.forName("jz")).invoke(null, Class.forName("lt").getField("aA").get(null)) : null;
        Class<?> types = modern ? Class.forName("azw") : null;
        Class<?> fixerType = modern ? Class.forName("com.mojang.datafixers.DataFixer") : null;
        Object fixer = modern ? Class.forName("azx").getMethod("a").invoke(null) : null;
        Object type = modern ? types.getMethod("valueOf", String.class).invoke(null, "PLAYER") : null;
        Object invalid = parser.getMethod("a", String.class).invoke(null, modern
            ? "{id:'minecraft:copper_nugget',count:64}"
            : "{id:'minecraft:heavy_core',Count:64b}");
        if (modern) {
            Optional<?> rejected = (Optional<?>) stack.getMethod("a", provider, tag).invoke(null, registries, invalid);
            if (rejected.isPresent() && !(Boolean) stack.getMethod("e").invoke(rejected.get())) throw new AssertionError("Native unknown-ID control was accepted");
        } else {
            Object rejected = stack.getMethod("a", compound).invoke(null, invalid);
            if (!(Boolean) stack.getMethod("b").invoke(rejected)) throw new AssertionError("Native unknown-ID control was accepted");
        }
        System.out.println("NATIVE_UNKNOWN_ID_REJECTED=" + game);
        List<Path> paths;
        try (var files = Files.list(Path.of(args[1]))) {
            paths = files.filter(path -> path.toString().endsWith(".snbt")).sorted().toList();
        }
        int checked = 0;
        for (Path path : paths) {
            Object record = parser.getMethod("a", String.class).invoke(null, Files.readString(path));
            int target = ((Number) compound.getMethod("h", String.class).invoke(record, "GameVersion")).intValue();
            if (target != game) continue;
            int source = ((Number) compound.getMethod("h", String.class).invoke(record, "SourceVersion")).intValue();
            String expected = (String) compound.getMethod("l", String.class).invoke(record, "Expected");
            Object item = compound.getMethod("p", String.class).invoke(record, "Item");
            if (modern && source != game) {
                Object inventory = parser.getMethod("a", String.class).invoke(null, "{Inventory:[" + item + "]}");
                Object fixed = types.getMethod("a", fixerType, compound, int.class, int.class).invoke(type, fixer, inventory, source, game);
                item = ((List<?>) compound.getMethod("c", String.class, int.class).invoke(fixed, "Inventory", 10)).get(0);
            }
            Object loaded;
            if (modern) {
                Optional<?> result = (Optional<?>) stack.getMethod("a", provider, tag).invoke(null, registries, item);
                loaded = result.orElseThrow(() -> new AssertionError("Native parser rejected " + path));
            } else {
                loaded = stack.getMethod("a", compound).invoke(null, item);
            }
            boolean empty = (Boolean) stack.getMethod(modern ? "e" : "b").invoke(loaded);
            if (empty) throw new AssertionError("Native ItemStack is empty: " + path);
            Object saved = modern
                ? stack.getMethod("b", provider, tag).invoke(loaded, registries, compound.getConstructor().newInstance())
                : stack.getMethod("b", compound).invoke(loaded, compound.getConstructor().newInstance());
            String actual = (String) compound.getMethod("l", String.class).invoke(saved, "id");
            int count = ((Number) compound.getMethod("h", String.class).invoke(saved, modern ? "count" : "Count")).intValue();
            if (empty || !actual.equals(expected) || count != 64) {
                throw new AssertionError(path + ": expected " + expected + " x64; native empty=" + empty + ", id=" + actual + ", count=" + count);
            }
            System.out.println(path.getFileName() + ": native_empty=false, id=" + actual + ", count=" + count);
            checked++;
        }
        if (checked == 0) throw new AssertionError("Missing saved inventory inputs for " + game);
        System.out.println("VERIFIED_GAME=" + game + ";STACKS=" + checked);
    }
}
