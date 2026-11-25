package dev.structura.tools;

import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;

public final class ExtractItemRegistry {
    public static void main(String[] args) throws Exception {
        Class.forName(args[0]).getMethod(args[1]).invoke(null);
        Class.forName(args[2]).getMethod(args[3]).invoke(null);
        Field field = Class.forName(args[4]).getField(args[5]);
        Object registry = field.get(null);
        SortedSet<String> names = new TreeSet<>();
        for (Method method : field.getType().getMethods()) {
            if (method.getParameterCount() != 0 || method.getReturnType() != Set.class) continue;
            Set<?> keys = (Set<?>) method.invoke(registry);
            SortedSet<String> candidate = new TreeSet<>();
            for (Object key : keys) candidate.add(key.toString());
            if (candidate.contains("minecraft:diamond") && candidate.stream().allMatch(name -> name.matches("minecraft:[a-z0-9_/]+"))) {
                names = candidate;
                break;
            }
        }
        if (names.size() < 1000 || !names.containsAll(List.of("minecraft:air", "minecraft:diamond", "minecraft:debug_stick", "minecraft:barrier"))) {
            throw new AssertionError("Incomplete native item registry: " + names.size());
        }
        StringJoiner json = new StringJoiner(",", "[", "]\n");
        for (String name : names) json.add("\"" + name + "\"");
        Files.writeString(Path.of(args[6]), json.toString());
        System.out.println("EXTRACTED_NATIVE_ITEMS=" + names.size());
    }
}
