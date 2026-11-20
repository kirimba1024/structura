package dev.structura.tools;

import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;
import org.joml.Matrix4f;
import org.joml.Matrix4fc;
import org.joml.Vector3f;
import org.joml.Vector4f;

public final class ExtractSpecialRoots {
    static Class<?> entityType, living, pose, vertex;
    static Class<?> type(String name) { try { return Class.forName(name); } catch (Exception e) { throw new IllegalStateException(e); } }
    static Field field(Class<?> owner, String name) throws Exception { return ExtractEntityLocomotion.field(owner, name); }
    static Object allocate(Class<?> owner) throws Exception { return ExtractEntityLocomotion.allocate.invoke(ExtractEntityLocomotion.memory, owner); }
    static JsonArray values(Matrix4f matrix) { JsonArray out = new JsonArray(); for (float value : matrix.get(new float[16])) out.add(value); return out; }
    static Matrix4f matrix(Object stack) throws Exception {
        Object last = pose.getMethod("c").invoke(stack);
        return new Matrix4f((Matrix4fc)last.getClass().getMethod("a").invoke(last));
    }
    static Object stack(Object renderer, Object entity, float yaw) throws Exception {
        Object stack = pose.getConstructor().newInstance();
        Method rotations = type("glk").getDeclaredMethod("a", living, pose, float.class, float.class, float.class, float.class);
        rotations.setAccessible(true); rotations.invoke(renderer, entity, stack, 0f, yaw, 0f, 1f);
        pose.getMethod("b", float.class, float.class, float.class).invoke(stack, -1f, -1f, 1f);
        Method scale = type("glk").getDeclaredMethod("a", living, pose, float.class); scale.setAccessible(true); scale.invoke(renderer, entity, stack, 0f);
        pose.getMethod("a", float.class, float.class, float.class).invoke(stack, 0f, -1.501f, 0f);
        return stack;
    }
    static void hide(Object part, Object head, boolean inside) throws Exception {
        inside |= part == head; field(part.getClass(), "l").setBoolean(part, !inside);
        for (Object child : ((Map<?, ?>)field(part.getClass(), "n").get(part)).values()) hide(child, head, inside);
    }
    static List<Vector3f> render(Object model, Object stack) throws Exception {
        List<Vector3f> vertices = new ArrayList<>();
        Object sink = Proxy.newProxyInstance(vertex.getClassLoader(), new Class<?>[]{vertex}, (proxy, method, args) -> {
            if (method.getName().equals("a") && args != null && args.length == 11) {
                vertices.add(new Vector3f((Float)args[0], (Float)args[1], (Float)args[2])); return null;
            }
            if (method.isDefault()) return InvocationHandler.invokeDefault(proxy, method, args);
            if (method.getReturnType().isInstance(proxy)) return proxy;
            throw new IllegalStateException("Unexpected vertex method: " + method);
        });
        model.getClass().getMethod("a", pose, vertex, int.class, int.class, int.class).invoke(model, stack, sink, 0, 0, -1);
        if (vertices.size() < 24) throw new IllegalStateException("Missing native head cube: " + model.getClass().getName());
        return vertices;
    }
    static Matrix4f basis(List<Vector3f> vertices, int[] indices) {
        Vector3f origin = vertices.get(indices[0]); Matrix4f matrix = new Matrix4f();
        for (int i = 0; i < 3; i++) matrix.setColumn(i, new Vector4f(new Vector3f(vertices.get(indices[i + 1])).sub(origin), 0));
        return matrix.setColumn(3, new Vector4f(origin, 1));
    }
    static Matrix4f headMatrix(Object model, Object head, Object stack) throws Exception {
        List<Vector3f> world = render(model, stack);
        String[] names = {"b", "c", "d", "e", "f", "g", "h", "i", "j"}; float[] original = new float[9];
        for (int i = 0; i < names.length; i++) { Field field = field(head.getClass(), names[i]); original[i] = field.getFloat(head); field.setFloat(head, i < 6 ? 0 : 1); }
        List<Vector3f> local = render(head, pose.getConstructor().newInstance());
        for (Vector3f value : local) value.mul(16);
        for (int i = 0; i < names.length; i++) field(head.getClass(), names[i]).setFloat(head, original[i]);
        int[] indices = {0, 0, 0, 0};
        search: for (int a = 1; a < 24; a++) for (int b = a + 1; b < 24; b++) for (int c = b + 1; c < 24; c++) {
            indices = new int[]{0, a, b, c}; if (Math.abs(basis(local, indices).determinant()) > .001f) break search;
        }
        Matrix4f result = basis(world, indices).mul(basis(local, indices).invert());
        for (int i = 0; i < 24; i++) if (result.transformPosition(new Vector3f(local.get(i))).distance(world.get(i)) > .00001f)
            throw new IllegalStateException("Native head affine reconstruction mismatch");
        return result;
    }
    public static void main(String[] args) throws Exception {
        type("ab").getMethod("a").invoke(null); type("akt").getMethod("a").invoke(null);
        entityType = type("bsr"); living = type("btn"); pose = type("fbi"); vertex = type("fbm");
        Method nativeDimensions = living.getDeclaredMethod("e", type("bua")); nativeDimensions.setAccessible(true);
        ExtractEntityIdle.part = type("fyk"); ExtractEntityIdle.definitions = (Map<?, ?>)type("fyh").getMethod("a").invoke(null);
        Field access = type("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true);
        ExtractEntityLocomotion.memory = access.get(null); ExtractEntityLocomotion.allocate = ExtractEntityLocomotion.memory.getClass().getMethod("allocateInstance", Class.class);
        JsonObject profiles = new JsonObject(); JsonArray samples = new JsonArray();
        for (String kind : new String[]{"camel", "shulker"}) for (int state = 0; state < (kind.equals("camel") ? 2 : 6); state++)
            for (boolean baby : kind.equals("camel") ? new boolean[]{false, true} : new boolean[]{false})
            for (float yaw : new float[]{-120, 0, 120}) for (float pitch : kind.equals("camel") ? new float[]{30} : new float[]{-35, 0, 80})
            for (boolean inverted : new boolean[]{false, true}) for (String vehicleKind : new String[]{"none", "boat", "horse"})
            for (int peek : kind.equals("camel") ? new int[]{0} : new int[]{0, 65}) {
                ExtractEquippedIdle.Kind registered = ExtractEquippedIdle.kind(kind); Class<?> modelType = type(kind.equals("camel") ? "fuu" : "fxd");
                Object entity = ExtractEntityLocomotion.entity(registered.entity(), kind, 0, false);
                for (Field field : entityType.getDeclaredFields()) if (!Modifier.isStatic(field.getModifiers()) && field.getType() == type("bsx")) {
                    field.setAccessible(true); field.set(entity, registered.value());
                }
                if (entityType.getMethod("am").invoke(entity) != registered.value()) throw new IllegalStateException("EntityType mismatch");
                if (kind.equals("camel")) field(type("bsl"), "c").setInt(entity, baby ? -100 : 0);
                if ((Boolean)living.getMethod("o_").invoke(entity) != baby) throw new IllegalStateException("Native age mismatch");
                Object dimensions = nativeDimensions.invoke(entity, type("bua").getField(kind.equals("camel") && state == 1 ? "k" : "a").get(null));
                field(entityType, "bd").set(entity, dimensions);
                if (inverted) entityType.getMethod("b", type("wz")).invoke(entity, type("wz").getMethod("b", String.class).invoke(null, "Dinnerbone"));
                boolean nativeInverted = (Boolean)type("glk").getMethod("e", living).invoke(null, entity);
                if (nativeInverted != inverted) throw new IllegalStateException("Native name mismatch");
                float vehicleYaw = 25;
                Object vehicle = vehicleKind.equals("none") ? null : allocate(ExtractEquippedIdle.kind(vehicleKind).entity());
                if (vehicle != null && living.isInstance(vehicle)) for (String name : new String[]{"aY", "aZ"}) field(living, name).setFloat(vehicle, vehicleYaw);
                field(entityType, "q").set(entity, vehicle);
                boolean riding = (Boolean)entityType.getMethod("bS").invoke(entity);
                if (riding != (vehicle != null) || entityType.getMethod("dc").invoke(entity) != vehicle) throw new IllegalStateException("Native passenger mismatch");
                float savedBody = kind.equals("shulker") ? 0 : yaw;
                for (String name : new String[]{"aY", "aZ"}) field(living, name).setFloat(entity, savedBody);
                for (String name : new String[]{"ba", "bb"}) field(living, name).setFloat(entity, yaw);
                for (String name : new String[]{"P", "aE"}) field(entityType, name).setFloat(entity, pitch);
                Object root = ExtractEntityIdle.root(kind), model = modelType.getConstructor(ExtractEntityIdle.part).newInstance(root);
                modelType.getField("e").setBoolean(model, baby); modelType.getField("d").setBoolean(model, riding);
                Object head;
                if (kind.equals("camel")) {
                    registered.entity().getMethod("a", long.class).invoke(entity, state == 1 ? -1234L : 1234L);
                    for (String name : state == 1 ? new String[]{"cl", "cj"} : new String[]{"cl"}) {
                        Object animation = field(registered.entity(), name).get(entity); type("bsm").getMethod("a", int.class).invoke(animation, name.equals("cj") ? -64 : 0);
                    }
                    head = ExtractEntityIdle.part.getMethod("b", String.class).invoke(ExtractEntityIdle.part.getMethod("b", String.class).invoke(root, "body"), "head");
                } else {
                    Object data = field(entityType, "ao").get(entity), key = field(registered.entity(), "b").get(null);
                    Method item = type("aka").getDeclaredMethod("b", type("ajw")); item.setAccessible(true);
                    Object entry = item.invoke(data, key), direction = type("ji").getEnumConstants()[state]; field(entry.getClass(), "b").set(entry, direction);
                    if (registered.entity().getMethod("x").invoke(entity) != direction) throw new IllegalStateException("Native attachment mismatch");
                    for (String name : new String[]{"cm", "cn"}) field(registered.entity(), name).setFloat(entity, peek / 100f);
                    head = ExtractEntityIdle.part.getMethod("b", String.class).invoke(root, "head");
                }
                float bodyYaw = vehicle != null && living.isInstance(vehicle) ? ExtractRidingPose.body(yaw, vehicleYaw) : savedBody;
                float headYaw = yaw - bodyYaw;
                ExtractEntityLocomotion.method(modelType, 4).invoke(model, entity, 0f, 0f, 0f);
                ExtractEntityLocomotion.method(modelType, 6).invoke(model, entity, 0f, 0f, 0f, nativeInverted ? -headYaw : headYaw, nativeInverted ? -pitch : pitch);
                Object renderer = allocate(type(kind.equals("camel") ? "gjq" : "gmj")), stack = stack(renderer, entity, bodyYaw);
                JsonObject profile = new JsonObject(); profile.addProperty("kind", kind); profile.addProperty("state", state); profile.addProperty("baby", baby);
                profile.addProperty("yaw", yaw); profile.addProperty("pitch", pitch); profile.addProperty("inverted", inverted); profile.addProperty("vehicle", vehicleKind);
                profile.addProperty("vehicleYaw", vehicleYaw); profile.addProperty("bodyYaw", bodyYaw); profile.addProperty("peek", peek);
                profile.addProperty("width", (Float)type("bsu").getMethod("a").invoke(dimensions)); profile.addProperty("height", (Float)type("bsu").getMethod("b").invoke(dimensions));
                profile.addProperty("standingEyeHeight", (Float)type("bsu").getMethod("c").invoke(nativeDimensions.invoke(entity, type("bua").getField("a").get(null))));
                String id = Integer.toString(profiles.size()); profiles.add(id, profile);
                JsonObject sample = new JsonObject(); sample.addProperty("profile", id); sample.add("root", values(matrix(stack).scale(1f / 16)));
                hide(root, head, false); sample.add("head", values(headMatrix(kind.equals("shulker") ? head : model, head, stack))); samples.add(sample);
            }
        JsonObject out = new JsonObject(); out.addProperty("version", "1.21.1"); out.add("profiles", profiles); out.add("samples", samples);
        System.out.println("STRUCTURA_SPECIAL_ROOTS=" + out);
    }
}
