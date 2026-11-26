package dev.structura.tools;

import java.io.*;
import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.GZIPInputStream;

public final class ExternalEntityPlacementProbe {
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        Class<?> compound = Class.forName("ub"), template = Class.forName("ent"), limit = Class.forName("uk");
        Object registry = Class.forName("lt").getField("e").get(null);
        Object lookup = Class.forName("jz").getMethod("q").invoke(registry);
        Method list = compound.getMethod("c", String.class, int.class), child = compound.getMethod("p", String.class);
        Method text = compound.getMethod("l", String.class), integer = compound.getMethod("h", String.class);
        Method longValue = compound.getMethod("i", String.class), ints = compound.getMethod("n", String.class);
        Method doubleAt = Class.forName("uh").getMethod("h", int.class);
        Map<String, String> identities = new HashMap<>();
        int checked = 0;
        try (var paths = Files.list(Path.of(args[0]))) {
            for (Path path : paths.filter(p -> p.toString().endsWith(".nbt")).sorted().toList()) {
                String name = path.getFileName().toString();
                Object root;
                try (var stream = new DataInputStream(new GZIPInputStream(Files.newInputStream(path)))) {
                    root = Class.forName("uo").getMethod("a", DataInput.class, limit).invoke(null, stream, limit.getMethod("a", long.class).invoke(null, 16L << 20));
                }
                Object structure = template.getConstructor().newInstance();
                template.getMethod("a", Class.forName("jn"), compound).invoke(structure, lookup, root);
                Object saved = template.getMethod("a", compound).invoke(structure, compound.getConstructor().newInstance());
                boolean undo = name.contains("_undo");
                List<?> blocks = (List<?>) list.invoke(saved, "blocks", 10), palette = (List<?>) list.invoke(saved, "palette", 10);
                int stone = 0, diamond = 0;
                for (Object block : blocks) {
                    int state = ((Number) integer.invoke(block, "state")).intValue();
                    String id = (String) text.invoke(palette.get(state), "Name");
                    if (id.equals("minecraft:stone")) stone++;
                    else if (id.equals("minecraft:diamond_block")) diamond++;
                    else if (!id.equals("minecraft:air")) throw new AssertionError(name + ": unexpected block=" + id);
                }
                if (stone != (undo ? 0 : 8) || diamond != 1) throw new AssertionError(name + ": changed blocks=" + stone + "/" + diamond);
                List<?> entities = (List<?>) list.invoke(saved, "entities", 10);
                if (entities.size() != (undo ? 0 : 1)) throw new AssertionError(name + ": entity roots=" + entities.size());
                if (!undo) {
                    String[] parts = name.split("_");
                    int x = Integer.parseInt(parts[1]);
                    int[] origin = (int[]) ints.invoke(root, "StructuraOrigin");
                    if (origin.length != 3) throw new AssertionError(name + ": missing document origin");
                    Object node = child.invoke(entities.get(0), "nbt");
                    List<?> passengers = (List<?>) list.invoke(node, "Passengers", 10);
                    if (passengers.size() != 1 || !text.invoke(node, "id").equals("minecraft:ocelot")
                            || !text.invoke(passengers.get(0), "id").equals("minecraft:chicken")) throw new AssertionError(name + ": lost passenger tree");
                    Object passenger = passengers.get(0);
                    for (Object entity : List.of(node, passenger)) {
                        Object pos = list.invoke(entity, "Pos", 6);
                        double[] expected = {x - 0.28125 - origin[0], (entity == node ? 1 : 1.75) - origin[1], (x < 0 ? -1 : 1) + 0.5 - origin[2]};
                        for (int axis = 0; axis < 3; axis++) {
                            double actual = ((Number) doubleAt.invoke(pos, axis)).doubleValue();
                            if (actual != expected[axis]) throw new AssertionError(name + ": wrong coordinate=" + actual + ", expected=" + expected[axis]);
                        }
                    }
                    if (((Number) longValue.invoke(node, "Foreign")).longValue() != 9007199254740993L
                            || ((Number) longValue.invoke(passenger, "Foreign")).longValue() != 42L) throw new AssertionError(name + ": changed typed data");
                    int[] rootID = (int[]) ints.invoke(node, "UUID"), passengerID = (int[]) ints.invoke(passenger, "UUID");
                    if (rootID.length != 4 || passengerID.length != 4 || Arrays.equals(rootID, passengerID)
                            || Arrays.equals(rootID, new int[]{0, 0, 0, 1}) || Arrays.equals(passengerID, new int[]{0, 0, 0, 2})) throw new AssertionError(name + ": invalid copied UUID");
                    String ids = Arrays.toString(rootID) + Arrays.toString(passengerID);
                    String previous = identities.putIfAbsent(parts[0] + "_" + parts[1], ids);
                    if (previous != null && !previous.equals(ids)) throw new AssertionError(name + ": Redo changed copied identities");
                }
                checked++;
                System.out.println("NATIVE_OUTSIDE_ENTITY=" + name + ";roots=" + entities.size() + ";stone=" + stone + ";diamond=" + diamond);
            }
        }
        if (checked != 27 || identities.size() != 9) throw new AssertionError("Expected 27 Save/Undo/Redo files for 9 placements; got " + checked + "/" + identities.size());
        System.out.println("VERIFIED_OUTSIDE_ENTITY_PLACEMENTS=" + checked);
    }
}
