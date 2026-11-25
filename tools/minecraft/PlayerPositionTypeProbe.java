package dev.structura.tools;

import java.nio.file.*;
import java.io.*;
import java.util.*;

public final class PlayerPositionTypeProbe {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> compound = Class.forName("ub");
        Class<?> listClass = Class.forName("uh");
        int checked = 0;
        try (var paths = Files.list(Path.of(args[0]))) {
            for (Path path : paths.filter(p -> p.toString().endsWith(".nbt")).sorted().toList()) {
                String name = path.getFileName().toString();
                Object root;
                try (var stream = new DataInputStream(Files.newInputStream(path))) {
                    Class<?> limit = Class.forName("uk");
                    root = Class.forName("uo").getMethod("a", DataInput.class, limit).invoke(null, stream, limit.getMethod("a", long.class).invoke(null, 1048576L));
                }
                Object player = root;
                if (name.endsWith("-nested.nbt")) {
                    Object data = compound.getMethod("p", String.class).invoke(root, "Data");
                    player = compound.getMethod("p", String.class).invoke(data, "Player");
                }
                Object pos = compound.getMethod("c", String.class, int.class).invoke(player, "Pos", 6);
                int size = ((List<?>) pos).size();
                double[] point = new double[3];
                for (int i = 0; i < point.length; i++) point[i] = ((Number) listClass.getMethod("h", int.class).invoke(pos, i)).doubleValue();
                double[] expected = name.startsWith("double-") ? new double[]{100, 70, 200} : new double[]{8.25, 70.5, -9.75};
                if (!Arrays.equals(point, expected) || size != 3) throw new AssertionError(name + ": " + Arrays.toString(point) + ", size=" + size);
                System.out.println("NATIVE_PLAYER_POSITION=" + name + ";double_list_size=" + size + ";position=" + Arrays.toString(point));
                checked++;
            }
        }
        if (checked != 6) throw new AssertionError("Expected 6 real saved profiles, got " + checked);
        System.out.println("VERIFIED_SAVED_PLAYER_POSITIONS=" + checked);
    }
}
