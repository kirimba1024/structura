package dev.structura.tools;

import java.lang.reflect.*;
import java.nio.file.*;
import java.io.*;
import java.util.*;

public final class MovingPistonLoadProbe {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> compound = Class.forName("ub");
        Class<?> stateClass = Class.forName("dtc");
        Class<?> positionClass = Class.forName("jd");
        Class<?> pistonClass = Class.forName("dsy");
        Class<?> directionClass = Class.forName("ji");
        Class<?> providerClass = Class.forName("jo$a");
        Class<?> utility = Class.forName("uq");
        Object blockRegistry = Class.forName("lt").getField("e").get(null);
        Object lookup = blockRegistry.getClass().getMethod("q").invoke(blockRegistry);
        Object registries = Class.forName("ka").getMethod("a", Class.forName("jz")).invoke(null, Class.forName("lt").getField("aA").get(null));
        Method load = pistonClass.getDeclaredMethod("a", compound, providerClass);
        load.setAccessible(true);
        int checked = 0;
        try (var paths = Files.list(Path.of(args[0]))) {
            for (Path path : paths.filter(p -> p.toString().endsWith(".nbt")).sorted().toList()) {
                Object input;
                try (var stream = new DataInputStream(Files.newInputStream(path))) {
                    Class<?> limit = Class.forName("uk");
                    input = Class.forName("uo").getMethod("a", DataInput.class, limit).invoke(null, stream, limit.getMethod("a", long.class).invoke(null, 1048576L));
                }
                Object tag = compound.getMethod("p", String.class).invoke(input, "data");
                Object stateTag = compound.getMethod("p", String.class).invoke(input, "state");
                Object state = utility.getMethod("a", Class.forName("jn"), compound).invoke(null, lookup, stateTag);
                int x = ((Number) compound.getMethod("h", String.class).invoke(tag, "x")).intValue();
                int y = ((Number) compound.getMethod("h", String.class).invoke(tag, "y")).intValue();
                int z = ((Number) compound.getMethod("h", String.class).invoke(tag, "z")).intValue();
                Object point = positionClass.getConstructor(int.class, int.class, int.class).newInstance(x, y, z);
                Object piston = pistonClass.getConstructor(positionClass, stateClass).newInstance(point, state);
                load.invoke(piston, tag, registries);
                Object carried = pistonClass.getMethod("j").invoke(piston);
                Object carriedTag = utility.getMethod("a", stateClass).invoke(null, carried);
                Object wanted = compound.getMethod("p", String.class).invoke(tag, "blockState");
                if (!wanted.equals(carriedTag)) throw new AssertionError("Native pushed state mismatch: " + path + ": " + carriedTag);
                Object direction = pistonClass.getMethod("c").invoke(piston);
                int facing = ((Number) directionClass.getMethod("d").invoke(direction)).intValue();
                int savedFacing = ((Number) compound.getMethod("h", String.class).invoke(tag, "facing")).intValue();
                if (savedFacing != facing) throw new AssertionError("Native direction mismatch");
                float progress = ((Number) pistonClass.getMethod("a", float.class).invoke(piston, 1.0f)).floatValue();
                if (progress != 0.5f) throw new AssertionError("Motion data did not load");
                System.out.println("NATIVE_MOVING_PISTON=" + path.getFileName() + ";direction=" + direction + ";progress=" + progress + ";pushed_state=" + carriedTag);
                checked++;
            }
        }
        if (checked != 18) throw new AssertionError("Expected 18 saved moving pistons, got " + checked);
        System.out.println("VERIFIED_MOVING_PISTONS=" + checked);
    }
}
