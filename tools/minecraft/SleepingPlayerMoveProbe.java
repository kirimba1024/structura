package dev.structura.tools;

import java.io.*;
import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;

public final class SleepingPlayerMoveProbe {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> compound = Class.forName("ub");
        Class<?> list = Class.forName("uh");
        Class<?> limit = Class.forName("uk");
        Method contains = compound.getMethod("b", String.class, int.class);
        int checked = 0;
        int sleeping = 0;
        try (var paths = Files.list(Path.of(args[0]))) {
            for (Path path : paths.filter(p -> p.toString().endsWith(".nbt")).sorted().toList()) {
                String name = path.getFileName().toString();
                Object root;
                try (var stream = new DataInputStream(Files.newInputStream(path))) {
                    root = Class.forName("uo").getMethod("a", DataInput.class, limit).invoke(null, stream, limit.getMethod("a", long.class).invoke(null, 1048576L));
                }
                Object player = root;
                if ((boolean) contains.invoke(root, "Data", 10)) {
                    Object data = compound.getMethod("p", String.class).invoke(root, "Data");
                    player = compound.getMethod("p", String.class).invoke(data, "Player");
                }
                boolean old = name.endsWith("-baseline.nbt") || name.endsWith("-undo.nbt");
                boolean active = true;
                for (String key : List.of("SleepingX", "SleepingY", "SleepingZ")) {
                    boolean present = (boolean) contains.invoke(player, key, 99);
                    if (present != old) throw new AssertionError(name + ": invalid " + key);
                    active &= present;
                }
                if (active != old) throw new AssertionError(name + ": wrong native sleeping-position predicate");
                int timer = ((Number) compound.getMethod("g", String.class).invoke(player, "SleepTimer")).intValue();
                if (timer != (old ? 100 : 0)) throw new AssertionError(name + ": SleepTimer=" + timer);
                Object pos = compound.getMethod("c", String.class, int.class).invoke(player, "Pos", 6);
                if (((List<?>) pos).size() != 3) throw new AssertionError(name + ": invalid native Double position");
                double[] expected = old ? new double[]{8.5, 70.6875, -9.5} : new double[]{24.25, 80.5, 15.75};
                for (int axis = 0; axis < 3; axis++) {
                    double value = ((Number) list.getMethod("h", int.class).invoke(pos, axis)).doubleValue();
                    if (value != expected[axis]) throw new AssertionError(name + ": coordinate=" + value);
                }
                String dimension = (String) compound.getMethod("l", String.class).invoke(player, "Dimension");
                String expectedDimension = !old && name.contains("-nether-") ? "minecraft:the_nether" : "minecraft:overworld";
                if (!dimension.equals(expectedDimension)) throw new AssertionError(name + ": dimension=" + dimension);
                if (active) sleeping++;
                checked++;
                System.out.println("NATIVE_SLEEP_POSITION=" + name + ";active=" + active + ";timer=" + timer + ";dimension=" + dimension);
            }
        }
        if (checked != 17 || sleeping != 8) throw new AssertionError("Expected 17 profiles with 8 sleeping controls; got " + checked + "/" + sleeping);
        System.out.println("VERIFIED_SLEEP_MOVE_PROFILES=" + checked + ";sleeping_controls=" + sleeping);
    }
}
