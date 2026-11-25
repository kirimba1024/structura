package dev.structura.tools;

import java.io.*;
import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;

public final class StructureContainerProbe {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> compound = Class.forName("ub");
        Class<?> template = Class.forName("ent");
        Class<?> limit = Class.forName("uk");
        Object registry = Class.forName("lt").getField("e").get(null);
        Object lookup = Class.forName("jz").getMethod("q").invoke(registry);
        Method list = compound.getMethod("c", String.class, int.class);
        Method child = compound.getMethod("p", String.class);
        Method text = compound.getMethod("l", String.class);
        int checked = 0;
        try (var paths = Files.list(Path.of(args[0]))) {
            for (Path path : paths.filter(p -> p.toString().endsWith(".nbt")).sorted().toList()) {
                Object root;
                try (var stream = new DataInputStream(Files.newInputStream(path))) {
                    root = Class.forName("uo").getMethod("a", DataInput.class, limit).invoke(null, stream, limit.getMethod("a", long.class).invoke(null, 1048576L));
                }
                Object structure = template.getConstructor().newInstance();
                template.getMethod("a", Class.forName("jn"), compound).invoke(structure, lookup, root);
                Object saved = template.getMethod("a", compound).invoke(structure, compound.getConstructor().newInstance());
                List<?> blocks = (List<?>) list.invoke(saved, "blocks", 10);
                List<?> palette = (List<?>) list.invoke(saved, "palette", 10);
                if (blocks.size() != 1 || palette.size() != 1 || !text.invoke(palette.get(0), "Name").equals("minecraft:barrel")) {
                    throw new AssertionError(path.getFileName() + ": native template changed the barrel");
                }
                Object barrel = child.invoke(blocks.get(0), "nbt");
                List<?> items = (List<?>) list.invoke(barrel, "Items", 10);
                if (items.size() != 1 || !text.invoke(items.get(0), "id").equals("minecraft:diamond")) {
                    throw new AssertionError(path.getFileName() + ": native template lost the diamonds");
                }
                int count = ((Number) compound.getMethod("h", String.class).invoke(items.get(0), "count")).intValue();
                if (count != 64) throw new AssertionError(path.getFileName() + ": native diamond count=" + count);
                checked++;
                System.out.println("NATIVE_JAVA_STRUCTURE=" + path.getFileName() + ";blocks=1;barrel_diamonds=" + count);
            }
        }
        if (checked != 36) throw new AssertionError("Expected 36 source/Save/copy structures; got " + checked);
        System.out.println("VERIFIED_JAVA_STRUCTURE_CONTAINERS=" + checked);
    }
}
