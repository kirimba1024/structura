package dev.structura.tools;

import java.lang.invoke.MethodHandles;
import java.lang.reflect.*;
import java.util.*;
import jdk.internal.org.objectweb.asm.*;
import jdk.internal.org.objectweb.asm.Type;
import sun.misc.Unsafe;

public final class ExtractCircuitShapes {
    static final Map<Object, Object> world = new HashMap<>();
    static Object air;
    public static Object read(Object position) { return world.getOrDefault(position, air); }
    public static boolean write(Object position, Object state) { world.put(position, state); return true; }
    static String quote(Object value) { return "\"" + value.toString().replace("\\", "\\\\").replace("\"", "\\\"") + "\""; }
    static String properties(Object state) {
        String value = state.toString();
        if (!value.contains("[")) return "";
        String[] parts = value.substring(value.indexOf('[') + 1, value.length() - 1).split(",");
        Arrays.sort(parts);
        return String.join(",", parts);
    }
    static String value(Object state, String key) {
        return Arrays.stream(properties(state).split(",")).filter(part -> part.startsWith(key + "=")).findFirst().orElseThrow().split("=")[1];
    }
    static Object select(List<?> states, String... properties) {
        return states.stream().filter(state -> Arrays.stream(properties).allMatch(property -> Arrays.asList(properties(state).split(",")).contains(property))).findFirst().orElseThrow();
    }
    static Method method(Class<?> type, String name, Class<?>... parameters) throws Exception {
        for (Class<?> current = type; current != null; current = current.getSuperclass()) {
            try { Method result = current.getDeclaredMethod(name, parameters); result.setAccessible(true); return result; }
            catch (NoSuchMethodException ignored) { }
        }
        throw new NoSuchMethodException(name);
    }
    static Object level(Class<?> type, Class<?> position, Class<?> state) throws Exception {
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        writer.visit(Opcodes.V17, Opcodes.ACC_PUBLIC, "StructuraCircuitLevel", null, Type.getInternalName(type), null);
        for (Method method : type.getMethods()) {
            boolean read = method.getReturnType() == state && Arrays.equals(method.getParameterTypes(), new Class<?>[] {position});
            boolean write = method.getReturnType() == boolean.class && Arrays.equals(method.getParameterTypes(), new Class<?>[] {position, state, int.class});
            if (!read && !write) continue;
            MethodVisitor code = writer.visitMethod(Opcodes.ACC_PUBLIC, method.getName(), Type.getMethodDescriptor(method), null, null);
            code.visitCode();
            code.visitVarInsn(Opcodes.ALOAD, 1);
            if (write) code.visitVarInsn(Opcodes.ALOAD, 2);
            code.visitMethodInsn(Opcodes.INVOKESTATIC, Type.getInternalName(ExtractCircuitShapes.class), read ? "read" : "write",
                read ? "(Ljava/lang/Object;)Ljava/lang/Object;" : "(Ljava/lang/Object;Ljava/lang/Object;)Z", false);
            if (read) code.visitTypeInsn(Opcodes.CHECKCAST, Type.getInternalName(state));
            code.visitInsn(read ? Opcodes.ARETURN : Opcodes.IRETURN);
            code.visitMaxs(0, 0); code.visitEnd();
        }
        writer.visitEnd();
        Class<?> generated = MethodHandles.privateLookupIn(type, MethodHandles.lookup()).defineClass(writer.toByteArray());
        Field field = Unsafe.class.getDeclaredField("theUnsafe"); field.setAccessible(true);
        return ((Unsafe) field.get(null)).allocateInstance(generated);
    }
    public static void main(String[] args) throws Exception {
        String[] names = args[0].split(",");
        Class.forName(names[0]).getMethod("a").invoke(null);
        Class.forName(names[1]).getMethod("a").invoke(null);
        Class<?> block = Class.forName(names[2]), state = Class.forName(names[4]), position = Class.forName(names[5]);
        Map<String, Object> blocks = new TreeMap<>();
        Map<String, List<?>> states = new TreeMap<>();
        for (Field field : Class.forName(names[3]).getFields()) if (field.getType() == block && Modifier.isStatic(field.getModifiers())) {
            Object object = field.get(null);
            String name = object.toString().replace("Block{", "").replace("}", "");
            blocks.put(name, object);
            Object definition = block.getMethod(names[8]).invoke(object);
            states.put(name, (List<?>) definition.getClass().getMethod("a").invoke(definition));
        }
        air = block.getMethod("o").invoke(blocks.get("minecraft:air"));
        Constructor<?> pos = position.getConstructor(int.class, int.class, int.class);
        Object zero = pos.newInstance(0, 0, 0), empty = Class.forName(names[6]).getField("a").get(null);
        Object wire = blocks.get("minecraft:redstone_wire"), rail = blocks.get("minecraft:rail");
        Method connect = Arrays.stream(wire.getClass().getDeclaredMethods()).filter(method -> Modifier.isStatic(method.getModifiers())
            && method.getReturnType() == boolean.class && method.getParameterCount() == 2 && method.getParameterTypes()[0] == state).findFirst().orElseThrow();
        connect.setAccessible(true);
        Class<?> direction = connect.getParameterTypes()[1];
        String[] directions = {"north", "east", "south", "west", "up", "down"};
        Object[] sides = new Object[6];
        for (Object side : direction.getEnumConstants()) for (int n = 0; n < 6; n++) if (side.toString().equals(directions[n])) sides[n] = side;
        Method support = state.getMethod("d", Arrays.stream(state.getMethods()).filter(method -> method.getName().equals("g") && method.getReturnType() == boolean.class
            && method.getParameterCount() == 2 && method.getParameterTypes()[1] == position).findFirst().orElseThrow().getParameterTypes()[0], position, direction);
        Class<?> getter = support.getParameterTypes()[0];
        Method connectingSide = Arrays.stream(wire.getClass().getDeclaredMethods()).filter(method -> method.getReturnType().isEnum()
            && Arrays.equals(method.getParameterTypes(), new Class<?>[] {getter, position, direction, boolean.class})).findFirst().orElseThrow();
        Set<String> climbingNames = new HashSet<>();
        new ClassReader(wire.getClass().getResourceAsStream("/" + wire.getClass().getName() + ".class")).accept(new ClassVisitor(Opcodes.ASM8) {
            public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
                if (!name.equals(connectingSide.getName()) || !descriptor.equals(Type.getMethodDescriptor(connectingSide))) return null;
                return new MethodVisitor(Opcodes.ASM8) {
                    public void visitTypeInsn(int opcode, String type) { if (opcode == Opcodes.INSTANCEOF) climbingNames.add(type); }
                };
            }
        }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
        if (climbingNames.size() != 1) throw new IllegalStateException("Unknown native wire climbing classes");
        Class<?> climbing = Class.forName(climbingNames.iterator().next());
        Method conductor = state.getMethod("g", getter, position);
        Method signalSource = state.getMethod("m");
        Method canStand = Arrays.stream(wire.getClass().getDeclaredMethods()).filter(method -> method.getReturnType() == boolean.class
            && Arrays.equals(method.getParameterTypes(), new Class<?>[] {getter, position, state})).findFirst().orElseThrow();
        canStand.setAccessible(true);
        Method weak = method(block, "a", state, getter, position, direction), direct = method(block, "b", state, getter, position, direction);
        boolean[] reads = {false};
        Object probe = Proxy.newProxyInstance(getter.getClassLoader(), new Class<?>[] {getter}, (proxy, method, arguments) -> {
            reads[0] = true;
            return method.invoke(empty, arguments);
        });
        StringJoiner profiles = new StringJoiner(",", "{", "}");
        int count = 0;
        for (var entry : blocks.entrySet()) {
            Map<String, Long> masks = new TreeMap<>();
            Object defaultState = block.getMethod("o").invoke(entry.getValue());
            long defaultMask = -1;
            for (Object candidate : states.get(entry.getKey())) {
                long mask = 0;
                for (int side = 0; side < 4; side++) if ((Boolean) connect.invoke(null, candidate, sides[side])) mask |= 1L << side;
                if ((Boolean) connect.invoke(null, candidate, (Object) null)) mask |= 1L << 4;
                if ((Boolean) signalSource.invoke(candidate)) mask |= 1L << 25;
                reads[0] = false;
                if ((Boolean) conductor.invoke(candidate, probe, zero)) mask |= 1L << 5;
                if (climbing.isInstance(entry.getValue()) || (Boolean) canStand.invoke(wire, probe, zero, candidate)) mask |= 1L << 6;
                for (int side = 0; side < 4; side++) if ((Boolean) support.invoke(candidate, probe, zero, sides[(side + 2) % 4])) mask |= 1L << (7 + side);
                if (reads[0]) mask |= 1L << 11;
                reads[0] = false;
                try {
                    for (int side = 0; side < 6; side++) {
                        if ((Integer) weak.invoke(entry.getValue(), candidate, probe, zero, sides[side]) > 0) mask |= 1L << (12 + side);
                        if ((Integer) direct.invoke(entry.getValue(), candidate, probe, zero, sides[side]) > 0) mask |= 1L << (18 + side);
                    }
                } catch (InvocationTargetException error) { reads[0] = true; }
                if (reads[0]) mask |= 1L << 24;
                masks.put(properties(candidate), mask);
                if (candidate.equals(defaultState)) defaultMask = mask;
                count++;
            }
            StringJoiner variants = new StringJoiner(",", "{", "}");
            for (var variant : masks.entrySet()) if (variant.getValue() != defaultMask) variants.add(quote(variant.getKey()) + ":" + variant.getValue());
            profiles.add(quote(entry.getKey()) + ":{\"mask\":" + defaultMask + ",\"variants\":" + variants + "}");
        }
        Class.forName(names[1]).getMethod("a", String.class).invoke(null, "CIRCUIT_PROFILE={\"states\":" + count + ",\"blocks\":" + profiles + "}");
        Method wireShape = wire.getClass().getDeclaredMethod("a", getter, state, position); wireShape.setAccessible(true);
        Object view = Proxy.newProxyInstance(getter.getClassLoader(), new Class<?>[] {getter}, (proxy, method, arguments) -> {
            if (method.getReturnType() == state && arguments.length == 1) return read(arguments[0]);
            throw new IllegalStateException("Unexpected wire context: " + method);
        });
        StringJoiner wireCases = new StringJoiner(",", "[", "]");
        Object dot = select(states.get("minecraft:redstone_wire"), "north=none", "east=none", "south=none", "west=none", "power=7");
        Object cross = select(states.get("minecraft:redstone_wire"), "north=side", "east=side", "south=side", "west=side", "power=7");
        Object stone = block.getMethod("o").invoke(blocks.get("minecraft:stone"));
        for (String name : List.of("air", "stone", "glass", "glowstone", "hopper", "redstone_wire", "repeater", "observer", "lever", "redstone_torch", "oak_slab", "oak_stairs", "oak_trapdoor", "iron_trapdoor")) {
            for (Object neighbour : states.get("minecraft:" + name)) {
                if (name.equals("redstone_wire") && neighbour != dot && neighbour != cross) continue;
                for (int side = 0; side < 4; side++) for (int layout = 0; layout < 8; layout++) for (Object target : List.of(dot, cross)) {
                    int[] x = {0, 1, 0, -1}, z = {-1, 0, 1, 0};
                    world.clear(); world.put(zero, target);
                    world.put(pos.newInstance(x[side], 0, z[side]), neighbour);
                    if ((layout & 1) != 0) world.put(pos.newInstance(x[side], 1, z[side]), dot);
                    if ((layout & 2) != 0) world.put(pos.newInstance(x[side], -1, z[side]), dot);
                    if ((layout & 4) != 0) world.put(pos.newInstance(0, 1, 0), stone);
                    wireCases.add("[" + quote("minecraft:" + name + "[" + properties(neighbour) + "]") + "," + side + "," + layout + "," + (target == dot ? 0 : 1) + "," + quote(properties(wireShape.invoke(wire, view, target, zero))) + "]");
                }
            }
        }
        Class.forName(names[1]).getMethod("a", String.class).invoke(null, "WIRE_CASES=" + wireCases);
        Class<?> baseRail = rail.getClass().getSuperclass();
        List<String> railNames = List.of("minecraft:rail", "minecraft:powered_rail", "minecraft:detector_rail", "minecraft:activator_rail");
        Object railTag = null;
        for (Field field : Class.forName(names[7]).getFields()) if (Modifier.isStatic(field.getModifiers()) && String.valueOf(field.get(null)).endsWith("/ minecraft:rails]")) railTag = field.get(null);
        if (railTag == null) throw new IllegalStateException("Rails tag missing");
        Method holder = Arrays.stream(block.getMethods()).filter(method -> method.getParameterCount() == 0
            && Arrays.stream(method.getReturnType().getDeclaredMethods()).anyMatch(candidate -> Arrays.equals(candidate.getParameterTypes(), new Class<?>[] {Collection.class}))).findFirst().orElseThrow();
        for (String name : railNames) {
            Object handle = holder.invoke(blocks.get(name));
            Method bind = Arrays.stream(handle.getClass().getDeclaredMethods()).filter(method -> Arrays.equals(method.getParameterTypes(), new Class<?>[] {Collection.class})).findFirst().orElseThrow();
            bind.setAccessible(true); bind.invoke(handle, List.of(railTag));
        }
        String[] railStateName = {null};
        new ClassReader(baseRail.getResourceAsStream("/" + baseRail.getName() + ".class")).accept(new ClassVisitor(Opcodes.ASM8) {
            public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
                return new MethodVisitor(Opcodes.ASM8) {
                    public void visitMethodInsn(int opcode, String owner, String name, String descriptor, boolean iface) {
                        if (name.equals("<init>") && descriptor.endsWith(Type.getDescriptor(position) + Type.getDescriptor(state) + ")V")) railStateName[0] = owner;
                    }
                };
            }
        }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
        Class<?> railState = Class.forName(railStateName[0]);
        Constructor<?> railConstructor = railState.getConstructors()[0];
        Class<?> levelType = railConstructor.getParameterTypes()[0];
        Object level = level(levelType, position, state);
        Method place = Arrays.stream(railState.getMethods()).filter(method -> method.getReturnType() == railState
            && method.getParameterCount() == 3 && method.getParameterTypes()[0] == boolean.class).findFirst().orElseThrow();
        List<String> shapes = List.of("north_south", "east_west", "ascending_east", "ascending_west", "ascending_north", "ascending_south", "south_east", "south_west", "north_west", "north_east");
        List<Object> choices = new ArrayList<>(); choices.add(air);
        for (String shape : List.of("north_south", "east_west", "north_east", "south_west")) choices.add(select(states.get("minecraft:rail"), "shape=" + shape, "waterlogged=false"));
        choices.add(choices.get(1)); choices.add(choices.get(2));
        int[] heights = {0, 0, 0, 0, 0, 1, -1}, x = {0, 1, 0, -1}, z = {-1, 0, 1, 0};
        StringJoiner railTargets = new StringJoiner(",", "[", "]");
        StringBuilder railResults = new StringBuilder();
        for (String name : railNames) for (String initial : shapes) {
            Object target = states.get(name).stream().filter(candidate -> value(candidate, "shape").equals(initial) && properties(candidate).contains("waterlogged=false")
                && (!properties(candidate).contains("powered=") || properties(candidate).contains("powered=false"))).findFirst().orElse(null);
            if (target == null) continue;
            railTargets.add(quote(name + "[" + properties(target) + "]"));
            for (boolean powered : List.of(false, true)) for (int code = 0; code < 2401; code++) {
                world.clear(); world.put(zero, target);
                Object[] points = new Object[4]; int remaining = code;
                for (int side = 0; side < 4; side++) {
                    int option = remaining % 7; remaining /= 7;
                    points[side] = pos.newInstance(x[side], heights[option], z[side]);
                    if (option != 0) world.put(points[side], choices.get(option));
                }
                Object shape = Arrays.stream(place.getParameterTypes()[2].getEnumConstants()).filter(candidate -> candidate.toString().equals(initial)).findFirst().orElseThrow();
                place.invoke(railConstructor.newInstance(level, zero, target), powered, true, shape);
                for (Object point : new Object[] {zero, points[0], points[1], points[2], points[3]}) {
                    Object result = read(point);
                    railResults.append(result == air ? '-' : (char) ('a' + shapes.indexOf(value(result, "shape"))));
                }
            }
        }
        Class.forName(names[1]).getMethod("a", String.class).invoke(null, "RAIL_CASES={\"targets\":" + railTargets + ",\"results\":" + quote(railResults) + "}");
        String[] signalName = {null};
        new ClassReader(baseRail.getResourceAsStream("/" + baseRail.getName() + ".class")).accept(new ClassVisitor(Opcodes.ASM8) {
            public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
                return new MethodVisitor(Opcodes.ASM8) {
                    public void visitMethodInsn(int opcode, String owner, String name, String descriptor, boolean iface) {
                        if (owner.equals(levelType.getName()) && descriptor.equals("(" + Type.getDescriptor(position) + ")Z")) signalName[0] = name;
                    }
                };
            }
        }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
        Method signal = levelType.getMethod(signalName[0], position);
        StringJoiner signalCases = new StringJoiner(",", "[", "]");
        int[] sx = {0, 1, 0, -1, 0, 0}, sy = {0, 0, 0, 0, 1, -1}, sz = {-1, 0, 1, 0, 0, 0};
        for (String name : List.of("redstone_block", "lever", "redstone_wire", "repeater", "observer", "redstone_torch", "redstone_wall_torch", "target", "stone_button", "oak_pressure_plate", "light_weighted_pressure_plate", "detector_rail", "sculk_sensor")) {
            for (Object source : states.get("minecraft:" + name)) {
                if (name.equals("redstone_wire") && source != dot && source != cross) continue;
                for (int side = 0; side < 6; side++) for (int through = 0; through < 2; through++) {
                    world.clear();
                    if (through == 1) world.put(pos.newInstance(sx[side], sy[side], sz[side]), stone);
                    int distance = through + 1;
                    world.put(pos.newInstance(sx[side] * distance, sy[side] * distance, sz[side] * distance), source);
                    signalCases.add("[" + quote("minecraft:" + name + "[" + properties(source) + "]") + "," + side + "," + through + "," + signal.invoke(level, zero) + "]");
                }
            }
        }
        Class.forName(names[1]).getMethod("a", String.class).invoke(null, "SIGNAL_CASES=" + signalCases);
    }
}
