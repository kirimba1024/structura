package dev.structura.tools;

import java.io.*;
import java.lang.reflect.*;
import java.nio.file.*;

public final class SavedLightFlagProbe {
    public static void main(String[] args) throws Exception {
        Class<?> compound = Class.forName("ub");
        Class<?> limit = Class.forName("uk");
        Method booleanValue = compound.getMethod("q", String.class);
        int checked = 0;
        try (var paths = Files.list(Path.of(args[0]))) {
            for (Path path : paths.filter(p -> p.toString().endsWith(".nbt")).sorted().toList()) {
                Object root;
                try (var stream = new DataInputStream(Files.newInputStream(path))) {
                    root = Class.forName("uo").getMethod("a", DataInput.class, limit).invoke(null, stream, limit.getMethod("a", long.class).invoke(null, 1048576L));
                }
                boolean expected = (boolean) booleanValue.invoke(root, "StructuraExpectedReady");
                boolean actual = (boolean) booleanValue.invoke(root, "isLightOn");
                if (actual != expected) throw new AssertionError(path.getFileName() + ": native readiness=" + actual + ", expected=" + expected);
                checked++;
                System.out.println("NATIVE_SAVED_LIGHT_FLAG=" + path.getFileName() + ";ready=" + actual);
            }
        }
        if (checked != 21) throw new AssertionError("Expected 21 saved-light flag inputs; got " + checked);
        System.out.println("VERIFIED_SAVED_LIGHT_FLAGS=" + checked);
    }
}
