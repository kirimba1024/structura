import com.google.gson.*;
import java.lang.reflect.*;
import java.util.*;

interface NativeSleeper { void configure(boolean baby, ji facing); }
class SleepingVillager extends cmk implements NativeSleeper { boolean baby; ji facing; SleepingVillager() { super(null, null); } public void configure(boolean b, ji f) { baby = b; facing = f; } @Override public boolean o_() { return baby; } @Override public bua at() { return bua.c; } @Override public ji fJ() { return facing; } @Override public boolean cp() { return false; } @Override public boolean fn() { return false; } @Override public boolean ai() { return false; } }
class SleepingZombie extends ckw implements NativeSleeper { boolean baby; ji facing; SleepingZombie() { super(null, null); } public void configure(boolean b, ji f) { baby = b; facing = f; } @Override public boolean o_() { return baby; } @Override public boolean gr() { return false; } @Override public bua at() { return bua.c; } @Override public ji fJ() { return facing; } @Override public boolean cp() { return false; } @Override public boolean fn() { return false; } @Override public boolean ai() { return false; } }
class SleepingCow extends cfl implements NativeSleeper { boolean baby; ji facing; SleepingCow() { super(null, null); } public void configure(boolean b, ji f) { baby = b; facing = f; } @Override public boolean o_() { return baby; } @Override public bua at() { return bua.c; } @Override public ji fJ() { return facing; } @Override public boolean cp() { return false; } @Override public boolean fn() { return false; } @Override public boolean ai() { return false; } }
class SleepingSpider extends cko implements NativeSleeper { boolean baby; ji facing; SleepingSpider() { super(null, null); } public void configure(boolean b, ji f) { baby = b; facing = f; } @Override public boolean o_() { return baby; } @Override public bua at() { return bua.c; } @Override public ji fJ() { return facing; } @Override public boolean cp() { return false; } @Override public boolean fn() { return false; } @Override public boolean ai() { return false; } }
class SleepingCat extends cfh implements NativeSleeper { boolean baby; ji facing; SleepingCat() { super(null, null); } public void configure(boolean b, ji f) { baby = b; facing = f; } @Override public boolean o_() { return baby; } @Override public bua at() { return bua.c; } @Override public ji fJ() { return facing; } @Override public boolean cp() { return false; } @Override public boolean fn() { return false; } @Override public boolean ai() { return false; } }
class SleepingShulker extends ckj implements NativeSleeper { boolean baby; ji facing; SleepingShulker() { super(null, null); } public void configure(boolean b, ji f) { baby = b; facing = f; } @Override public boolean o_() { return baby; } @Override public ji x() { return ji.a(0); } @Override public bua at() { return bua.c; } @Override public ji fJ() { return facing; } @Override public boolean cp() { return false; } @Override public boolean fn() { return false; } @Override public boolean ai() { return false; } }
class SleepingGhast extends cjx implements NativeSleeper { boolean baby; ji facing; SleepingGhast() { super(null, null); } public void configure(boolean b, ji f) { baby = b; facing = f; } @Override public boolean o_() { return baby; } @Override public bua at() { return bua.c; } @Override public ji fJ() { return facing; } @Override public boolean cp() { return false; } @Override public boolean fn() { return false; } @Override public boolean ai() { return false; } }
class BabyArmadillo extends cgn { BabyArmadillo() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyAxolotl extends cgq { BabyAxolotl() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyBee extends cff { BabyBee() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyCat extends cfh { BabyCat() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyChicken extends cfj { BabyChicken() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyCow extends cfl { BabyCow() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyDrowned extends cjr { BabyDrowned() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyFox extends cfo { BabyFox() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyFrog extends cgy { BabyFrog() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyGoat extends che { BabyGoat() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyHoglin extends clh { BabyHoglin() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyHorse extends chk { BabyHorse() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyHusk extends cka { BabyHusk() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyLlama extends chl { BabyLlama() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyMooshroom extends cfr { BabyMooshroom() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyOcelot extends cfs { BabyOcelot() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyPanda extends cft { BabyPanda() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyPig extends cfv { BabyPig() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyPiglin extends cln { BabyPiglin() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyPolarBear extends cfw { BabyPolarBear() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyRabbit extends cfy { BabyRabbit() { super(null, null); } @Override public boolean o_() { return true; } }
class BabySheep extends cga { BabySheep() { super(null, null); } @Override public boolean o_() { return true; } }
class BabySkeletonHorse extends cho { BabySkeletonHorse() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyStrider extends ckq { BabyStrider() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyTraderLlama extends chq { BabyTraderLlama() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyTurtle extends cgf { BabyTurtle() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyVillager extends cmk { BabyVillager() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyWolf extends cgh { BabyWolf() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyZoglin extends ckv { BabyZoglin() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyZombie extends ckw { BabyZombie() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyZombieHorse extends chs { BabyZombieHorse() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyZombieVillager extends ckx { BabyZombieVillager() { super(null, null); } @Override public boolean o_() { return true; } }
class BabyZombifiedPiglin extends cky { BabyZombifiedPiglin() { super(null, null); } @Override public boolean o_() { return true; } }

public class ExtractSleepingPose {
    static Method rotations, scale;
    static Field type;
    static Map<String, bsx<?>> types = new HashMap<>();

    static Object entity(Class<?> c, String id) throws Exception {
        Object value = ExtractRendererScales.unsafe.allocateInstance(c);
        type.set(value, types.get(id));
        return value;
    }

    static JsonArray chain(Object renderer, btn entity, ji facing, float yaw) throws Exception {
        fbi stack = new fbi();
        if (facing != null) { float n = entity.d(bua.a) - 0.1f; stack.a((float) -facing.j() * n, 0f, (float) -facing.l() * n); }
        float l = entity.eb();
        stack.b(l, l, l);
        rotations.invoke(renderer, entity, stack, 0f, yaw, 0f, l);
        stack.b(-1f, -1f, 1f);
        scale.invoke(renderer, entity, stack, 0f);
        stack.a(0f, -1.501f, 0f);
        stack.b(0.0625f, 0.0625f, 0.0625f);
        JsonArray values = new JsonArray();
        for (float value : stack.c().a().get(new float[16])) values.add(value);
        return values;
    }

    public static void main(String[] args) throws Exception {
        ab.a(); akt.a();
        JsonObject failures = new JsonObject();
        Map<String, Object> renderers = ExtractRendererScales.renderers(failures);
        rotations = glk.class.getDeclaredMethod("a", btn.class, fbi.class, float.class, float.class, float.class, float.class); rotations.setAccessible(true);
        scale = glk.class.getDeclaredMethod("a", btn.class, fbi.class, float.class); scale.setAccessible(true);
        type = ExtractRendererScales.field(bsr.class, bsx.class);
        for (bsx<?> value : lt.f) types.put(lt.f.b(value).toString(), value);
        JsonObject out = new JsonObject(), eyes = new JsonObject(), babies = new JsonObject(), poses = new JsonObject(), facings = new JsonObject();
        for (String id : new TreeSet<>(renderers.keySet())) if (!id.contains("#")) eyes.addProperty(id, types.get(id).n().c());
        Object[][] babyClasses = {{"minecraft:armadillo", BabyArmadillo.class}, {"minecraft:axolotl", BabyAxolotl.class}, {"minecraft:bee", BabyBee.class}, {"minecraft:cat", BabyCat.class}, {"minecraft:chicken", BabyChicken.class}, {"minecraft:cow", BabyCow.class}, {"minecraft:drowned", BabyDrowned.class}, {"minecraft:fox", BabyFox.class}, {"minecraft:frog", BabyFrog.class}, {"minecraft:goat", BabyGoat.class}, {"minecraft:hoglin", BabyHoglin.class}, {"minecraft:horse", BabyHorse.class}, {"minecraft:husk", BabyHusk.class}, {"minecraft:llama", BabyLlama.class}, {"minecraft:mooshroom", BabyMooshroom.class}, {"minecraft:ocelot", BabyOcelot.class}, {"minecraft:panda", BabyPanda.class}, {"minecraft:pig", BabyPig.class}, {"minecraft:piglin", BabyPiglin.class}, {"minecraft:polar_bear", BabyPolarBear.class}, {"minecraft:rabbit", BabyRabbit.class}, {"minecraft:sheep", BabySheep.class}, {"minecraft:skeleton_horse", BabySkeletonHorse.class}, {"minecraft:strider", BabyStrider.class}, {"minecraft:trader_llama", BabyTraderLlama.class}, {"minecraft:turtle", BabyTurtle.class}, {"minecraft:villager", BabyVillager.class}, {"minecraft:wolf", BabyWolf.class}, {"minecraft:zoglin", BabyZoglin.class}, {"minecraft:zombie", BabyZombie.class}, {"minecraft:zombie_horse", BabyZombieHorse.class}, {"minecraft:zombie_villager", BabyZombieVillager.class}, {"minecraft:zombified_piglin", BabyZombifiedPiglin.class}};
        for (Object[] baby : babyClasses) {
            try { babies.addProperty((String) baby[0], ((btn) entity((Class<?>) baby[1], (String) baby[0])).d(bua.a)); }
            catch (RuntimeException error) { failures.addProperty("baby-" + baby[0], error.toString()); }
        }
        for (ji facing : ji.values()) if (facing.k() == 0) facings.add(facing.toString(), new Gson().toJsonTree(new int[]{facing.j(), facing.l()}));
        Object[][] profiles = {{"villager", "minecraft:villager", SleepingVillager.class, false, false}, {"villager-baby", "minecraft:villager", SleepingVillager.class, true, false},
            {"zombie-baby", "minecraft:zombie", SleepingZombie.class, true, false}, {"cow", "minecraft:cow", SleepingCow.class, false, false}, {"spider", "minecraft:spider", SleepingSpider.class, false, false},
            {"cat", "minecraft:cat", SleepingCat.class, false, false}, {"ghast", "minecraft:ghast", SleepingGhast.class, false, false}, {"shulker", "minecraft:shulker", SleepingShulker.class, false, true}};
        List<ji> beds = new ArrayList<>();
        for (ji facing : ji.values()) if (facing.k() == 0) beds.add(facing);
        beds.add(null);
        for (Object[] profile : profiles) for (ji facing : beds) for (float yaw : new float[]{0f, 90f, 237f}) {
            btn sleeper = (btn) entity((Class<?>) profile[2], (String) profile[1]);
            ((NativeSleeper) sleeper).configure((Boolean) profile[3], facing);
            try { poses.add(profile[0] + "-" + (facing == null ? "none" : facing.toString()) + "-yaw-" + (int) yaw, chain(renderers.get((String) profile[1]), sleeper, facing, (Boolean) profile[4] ? 0f : yaw)); }
            catch (InvocationTargetException error) { failures.addProperty(profile[0] + "-" + facing, String.valueOf(error.getCause())); }
        }
        out.addProperty("version", "1.21.1");
        out.add("eyeHeights", eyes);
        out.add("babyEyeHeights", babies);
        out.add("facings", facings);
        out.add("poses", poses);
        out.add("failures", failures);
        akt.a("SLEEPING_POSE=" + out);
    }
}
