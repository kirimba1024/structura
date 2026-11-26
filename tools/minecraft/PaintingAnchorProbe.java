package dev.structura.tools;

import com.google.gson.*;
import java.io.*;
import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.GZIPInputStream;

public final class PaintingAnchorProbe {
    static Class<?> type(String name) throws Exception { return Class.forName(name); }

    public static void main(String[] args) throws Exception {
        type("ab").getMethod("a").invoke(null);
        type("akt").getMethod("a").invoke(null);
        Field unsafeField = type("sun.misc.Unsafe").getDeclaredField("theUnsafe");
        unsafeField.setAccessible(true);
        Object memory = unsafeField.get(null);
        Method allocate = memory.getClass().getMethod("allocateInstance", Class.class);
        Class<?> paintingType = type("cjc"), keyType = type("ajw"), itemType = type("aka$b"), compound = type("ub"), limit = type("uk");
        Field keyField = paintingType.getDeclaredField("h"); keyField.setAccessible(true);
        Object key = keyField.get(null);
        int index = (Integer)keyType.getMethod("a").invoke(key);
        Constructor<?> itemConstructor = itemType.getConstructor(keyType, Object.class);
        Constructor<?> dataConstructor = type("aka").getDeclaredConstructor(type("ajz"), Array.newInstance(itemType, 0).getClass());
        dataConstructor.setAccessible(true);
        Field entityData = type("bsr").getDeclaredField("ao"); entityData.setAccessible(true);
        Method bounds = paintingType.getDeclaredMethod("a", type("jd"), type("ji")); bounds.setAccessible(true);
        Method list = compound.getMethod("c", String.class, int.class), text = compound.getMethod("l", String.class);
        Method integer = compound.getMethod("h", String.class), child = compound.getMethod("p", String.class);
        Method intAt = type("uh").getMethod("e", int.class), doubleAt = type("uh").getMethod("h", int.class);
        int files = 0, paintings = 0, supportCells = 0;
        try (var paths = Files.list(Path.of(args[0]))) {
            for (Path path : paths.filter(p -> p.toString().endsWith(".nbt")).sorted().toList()) {
                Object root;
                try (var stream = new DataInputStream(new GZIPInputStream(Files.newInputStream(path)))) {
                    root = type("uo").getMethod("a", DataInput.class, limit).invoke(null, stream, limit.getMethod("a", long.class).invoke(null, 16L << 20));
                }
                List<?> palette = (List<?>)list.invoke(root, "palette", 10);
                Set<List<Integer>> stone = new HashSet<>();
                for (Object block : (List<?>)list.invoke(root, "blocks", 10)) {
                    if (!text.invoke(palette.get((Integer)integer.invoke(block, "state")), "Name").equals("minecraft:stone")) continue;
                    Object pos = list.invoke(block, "pos", 3);
                    stone.add(List.of((Integer)intAt.invoke(pos, 0), (Integer)intAt.invoke(pos, 1), (Integer)intAt.invoke(pos, 2)));
                }
                for (Object wrapper : (List<?>)list.invoke(root, "entities", 10)) {
                    Object node = child.invoke(wrapper, "nbt");
                    if (!text.invoke(node, "id").equals("minecraft:painting")) throw new AssertionError(path + ": unexpected entity");
                    String variant = (String)text.invoke(node, "variant");
                    String[] resource = variant.split(":", 2);
                    String asset = "data/" + resource[0] + "/painting_variant/" + resource[1] + ".json";
                    JsonObject definition;
                    try (InputStream stream = PaintingAnchorProbe.class.getClassLoader().getResourceAsStream(asset)) {
                        if (stream == null) throw new IllegalStateException("Missing native painting definition: " + asset);
                        definition = JsonParser.parseReader(new InputStreamReader(stream)).getAsJsonObject();
                    }
                    int width = definition.get("width").getAsInt(), height = definition.get("height").getAsInt();
                    Object id = type("akr").getMethod("a", String.class).invoke(null, variant);
                    Object nativeVariant = type("cjd").getConstructor(int.class, int.class, type("akr")).newInstance(width, height, id);
                    Object holder = type("jm").getMethod("a", Object.class).invoke(null, nativeVariant);
                    Object painting = allocate.invoke(memory, paintingType), items = Array.newInstance(itemType, index + 1);
                    Array.set(items, index, itemConstructor.newInstance(key, holder));
                    entityData.set(painting, dataConstructor.newInstance(painting, items));
                    Object point = type("jd").getConstructor(int.class, int.class, int.class).newInstance(
                        integer.invoke(node, "TileX"), integer.invoke(node, "TileY"), integer.invoke(node, "TileZ"));
                    int facing = ((Byte)compound.getMethod("f", String.class).invoke(node, "facing")).intValue();
                    Object direction = type("ji").getMethod("b", int.class).invoke(null, facing);
                    Object box = bounds.invoke(painting, point, direction), center = type("ewx").getMethod("f").invoke(box);
                    Object position = list.invoke(node, "Pos", 6);
                    double[] coordinates = new double[3], minimum = new double[3], maximum = new double[3];
                    for (int axis = 0; axis < 3; axis++) {
                        coordinates[axis] = type("exc").getField(new String[]{"c", "d", "e"}[axis]).getDouble(center);
                        if (coordinates[axis] != (Double)doubleAt.invoke(position, axis)) throw new AssertionError(path + ": Pos disagrees with native painting center");
                        minimum[axis] = type("ewx").getField(new String[]{"a", "b", "c"}[axis]).getDouble(box);
                        maximum[axis] = type("ewx").getField(new String[]{"d", "e", "f"}[axis]).getDouble(box);
                    }
                    int normalAxis = facing % 2 == 0 ? 2 : 0, tangentAxis = normalAxis == 2 ? 0 : 2;
                    int normalSign = facing == 0 || facing == 3 ? 1 : -1;
                    int plane = (int)Math.floor(coordinates[normalAxis] - normalSign * 0.53125);
                    for (int y = (int)Math.floor(minimum[1]); y < (int)Math.ceil(maximum[1]); y++) {
                        for (int t = (int)Math.floor(minimum[tangentAxis]); t < (int)Math.ceil(maximum[tangentAxis]); t++) {
                            List<Integer> cell = normalAxis == 2 ? List.of(t, y, plane) : List.of(plane, y, t);
                            if (!stone.contains(cell)) throw new AssertionError(path + ": native painting has no support at " + cell);
                            supportCells++;
                        }
                    }
                    paintings++;
                }
                files++;
            }
        }
        if (files != 144 || paintings != 192) throw new AssertionError("Expected 144 files and 192 paintings; got " + files + "/" + paintings);
        System.out.println("VERIFIED_PAINTING_FILES=" + files + ";native_centers=" + paintings + ";native_support_cells=" + supportCells);
    }
}
