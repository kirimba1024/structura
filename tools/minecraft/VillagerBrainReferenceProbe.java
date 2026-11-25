package dev.structura.tools;

import java.lang.reflect.*;
import java.io.*;
import java.nio.file.*;
import java.util.*;

public final class VillagerBrainReferenceProbe {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> villager = Class.forName("cmk");
        Field memories = villager.getDeclaredField("cH");
        Field sensors = villager.getDeclaredField("cI");
        memories.setAccessible(true);
        sensors.setAccessible(true);
        Class<?> brainClass = Class.forName("buq");
        Class<?> memoryClass = Class.forName("ccs");
        Object provider = brainClass.getMethod("a", Collection.class, Collection.class).invoke(null, memories.get(null), sensors.get(null));
        Class<?> opsClass = Class.forName("com.mojang.serialization.DynamicOps");
        Class<?> dynamicClass = Class.forName("com.mojang.serialization.Dynamic");
        Object ops = Class.forName("up").getField("a").get(null);
        Class<?> compound = Class.forName("ub");
        String[] keys = {"home", "job_site", "potential_job_site", "meeting_point"};
        String[] fields = {"b", "c", "d", "e"};
        int[][] world = {{5, 1, 4}, {4, 1, 3}, {4, 1, 3}, {4, 1, 5}};
        int checked = 0;
        try (var paths = Files.list(Path.of(args[0]))) {
            for (Path path : paths.filter(p -> p.toString().endsWith(".nbt")).sorted().toList()) {
                String name = path.getFileName().toString();
                int[][] expected = new int[4][3];
                for (int i = 0; i < 4; i++) {
                    if (name.startsWith("vector-")) expected[i] = new int[]{11, 2, 3};
                    else if (name.startsWith("nether")) {
                        expected[i] = i == 1 ? new int[]{100, 60, 100} : new int[]{world[i][0] - 2, world[i][1], world[i][2] - 2};
                    }
                    else {
                        expected[i] = world[i].clone();
                        if (name.startsWith("area-")) expected[i][0] += 32;
                        if (name.startsWith("isolate")) { expected[i][0] -= 2; expected[i][1] -= 1; expected[i][2] -= 2; }
                    }
                }
                Object root;
                try (var input = new DataInputStream(Files.newInputStream(path))) {
                    Class<?> limit = Class.forName("uk");
                    root = Class.forName("uo").getMethod("a", DataInput.class, limit).invoke(null, input, limit.getMethod("a", long.class).invoke(null, 1048576L));
                }
                Object tag = compound.getMethod("p", String.class).invoke(root, "Brain");
                Object dynamic = dynamicClass.getConstructor(opsClass, Object.class).newInstance(ops, tag);
                Object brain = provider.getClass().getMethod("a", dynamicClass).invoke(provider, dynamic);
                for (int i = 0; i < keys.length; i++) {
                    Object memory = memoryClass.getField(fields[i]).get(null);
                    Optional<?> loaded = (Optional<?>) brainClass.getMethod("c", memoryClass).invoke(brain, memory);
                    Object global = loaded.orElseThrow(() -> new AssertionError("Missing native memory"));
                    Object point = Class.forName("jl").getMethod("b").invoke(global);
                    Object want = Class.forName("jd").getConstructor(int.class, int.class, int.class).newInstance(expected[i][0], expected[i][1], expected[i][2]);
                    if (!want.equals(point)) throw new AssertionError(path + ": " + keys[i] + "=" + global);
                    if (!Class.forName("jl").getMethod("a").invoke(global).toString().contains(name.startsWith("nether") ? "minecraft:the_nether" : "minecraft:overworld")) throw new AssertionError("Wrong dimension");
                    System.out.println("VILLAGER_MEMORY=" + path.getFileName() + ";key=" + keys[i] + ";loaded=" + global);
                }
                checked++;
            }
        }
        if (checked != 16) throw new AssertionError("Expected 16 real inputs, got " + checked);
        System.out.println("VERIFIED_NATIVE_VILLAGER_BRAINS=" + checked);
    }
}
