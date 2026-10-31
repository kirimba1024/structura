import java.lang.reflect.*;
import java.util.*;

class NativePoseCat extends cfh {
    boolean sitting;
    NativePoseCat() { super(null,null); }
    @Override public boolean x() { return sitting; }
    @Override public boolean cb() { return false; }
    @Override public boolean cc() { return false; }
    @Override public float H(float value) { return 0; }
    @Override public float I(float value) { return 0; }
    @Override public float J(float value) { return 0; }
}
class NativePoseFox extends cfo {
    int pose;
    NativePoseFox() { super(null,null); }
    @Override public boolean x() { return pose == 1; }
    @Override public boolean fH() { return pose == 2; }
    @Override public boolean cb() { return pose == 3; }
    @Override public boolean gk() { return false; }
    @Override public float H(float value) { return 0; }
    @Override public float I(float value) { return pose == 3 ? 3 : 0; }
}
class NativePoseBat extends cez {
    boolean resting;
    NativePoseBat() { super(null,null); }
    @Override public boolean t() { return resting; }
}
class NativePoseHumanoid extends NativePoseCat {
    @Override public int fB() { return 0; }
    @Override public boolean ce() { return false; }
    @Override public btg fq() { return btg.b; }
    @Override public boolean fr() { return false; }
    @Override public bqq fs() { return bqq.a; }
}
class NativePoseEnderman extends cjt {
    NativePoseEnderman() { super(null,null); }
    @Override public dtc gk() { return dga.b.o(); }
}
class NativePoseBlockRenderer extends gft {
    float[] matrix;
    NativePoseBlockRenderer() { super(null,null,null); }
    @Override public void a(dtc state,fbi stack,gez buffers,int light,int overlay) { matrix=stack.c().a().get(new float[16]); }
}
class NativePoseShulker extends ckj {
    float peek;
    int face;
    NativePoseShulker() { super(null,null); }
    @Override public float H(float partial) { return peek; }
    @Override public ji x() { return ji.a(face); }
    @Override public bua at() { return bua.a; }
    @Override public boolean fn() { return false; }
    @Override public boolean ai() { return false; }
    @Override public boolean cp() { return false; }
}
public class ExtractSavedPoses {
    static sun.misc.Unsafe unsafe;
    static Object allocate(Class<?> type) throws Exception { return unsafe.allocateInstance(type); }
    static Field field(Class<?> type,String name) throws Exception {
        for (Class<?> current=type;current!=null;current=current.getSuperclass()) {
            try { Field f=current.getDeclaredField(name);f.setAccessible(true);return f; } catch (NoSuchFieldException ignored) {}
        }
        throw new NoSuchFieldException(name);
    }
    static void parts(StringBuilder out,Object part) throws Exception {
        out.append("{\"transform\":[");
        String[] fields={"b","c","d","e","f","g","h","i","j"};
        for(int i=0;i<fields.length;i++) { if(i>0)out.append(',');out.append(field(part.getClass(),fields[i]).getFloat(part)); }
        out.append("],\"visible\":").append(field(part.getClass(),"k").getBoolean(part)).append(",\"children\":{");
        boolean first=true;
        for(Map.Entry<?,?> entry:((Map<?,?>)field(part.getClass(),"n").get(part)).entrySet()) {
            if(!first)out.append(',');first=false;out.append('"').append(entry.getKey()).append("\":");parts(out,entry.getValue());
        }
        out.append("}}");
    }
    static Object[] model(String type,String key) throws Exception {
        Map<?,?> definitions=(Map<?,?>)Class.forName("fyh").getMethod("a").invoke(null);
        Object layer=definitions.get(Class.forName("fyj").getField(key).get(null));
        Object root=layer.getClass().getMethod("a").invoke(layer);
        Object model=Class.forName(type).getConstructor(Class.forName("fyk")).newInstance(root);
        return new Object[]{model,root};
    }
    static void shulker(StringBuilder out) throws Exception {
        out.append("{\"poses\":{");
        for(int peek=0;peek<=100;peek++) {
            Object[] values=model("fxd","bl");
            NativePoseShulker entity=(NativePoseShulker)allocate(NativePoseShulker.class);entity.peek=peek*0.01f;
            ((fxd)values[0]).a(entity,0f,0f,0f,0f,0f);
            if(peek>0)out.append(',');out.append('"').append(peek).append("\":");parts(out,values[1]);
        }
        out.append("},\"headPoses\":{");
        boolean first=true;
        for(int pitch:new int[]{-35,0,80}) {
            Object[] values=model("fxd","bl");
            NativePoseShulker entity=(NativePoseShulker)allocate(NativePoseShulker.class);entity.peek=0.65f;entity.ba=137f;entity.aY=0f;
            ((fxd)values[0]).a(entity,0f,0f,0f,0f,(float)pitch);
            if(!first)out.append(',');first=false;out.append('"').append(pitch).append("\":");parts(out,values[1]);
        }
        out.append("},\"headYaws\":{");first=true;
        for(int yaw:new int[]{0,90,237}) {
            Object[] values=model("fxd","bl");
            NativePoseShulker entity=(NativePoseShulker)allocate(NativePoseShulker.class);entity.peek=0.65f;entity.ba=yaw;entity.aY=0f;
            ((fxd)values[0]).a(entity,0f,0f,0f,0f,0f);
            if(!first)out.append(',');first=false;out.append('"').append(yaw).append("\":");parts(out,values[1]);
        }
        out.append("},\"placements\":{");first=true;
        gmj renderer=(gmj)allocate(gmj.class);
        Method rotate=gmj.class.getDeclaredMethod("a",ckj.class,fbi.class,float.class,float.class,float.class,float.class);rotate.setAccessible(true);
        for(int face=0;face<6;face++)for(int yaw:new int[]{0,90,237}) {
            NativePoseShulker entity=(NativePoseShulker)allocate(NativePoseShulker.class);entity.face=face;entity.ba=yaw;entity.aY=0f;
            fbi stack=new fbi();rotate.invoke(renderer,entity,stack,0f,entity.aY,0f,1f);stack.b(-1f,-1f,1f);stack.a(0f,-1.501f,0f);stack.b(0.0625f,0.0625f,0.0625f);
            float[] matrix=stack.c().a().get(new float[16]);
            if(!first)out.append(',');first=false;out.append('"').append(face).append('-').append(yaw).append("\":[");
            for(int i=0;i<16;i++) { if(i>0)out.append(',');out.append(matrix[i]); }out.append(']');
        }
        out.append("}}");
    }
    public static void main(String[] args) throws Exception {
        Field f=sun.misc.Unsafe.class.getDeclaredField("theUnsafe");f.setAccessible(true);unsafe=(sun.misc.Unsafe)f.get(null);
        Class.forName("ab").getMethod("a").invoke(null);
        Class.forName("akt").getMethod("a").invoke(null);
        StringBuilder out=new StringBuilder("{\"version\":\"1.21.1\",\"poses\":{");
        boolean first=true;
        for(boolean baby:new boolean[]{false,true})for(int pose=0;pose<4;pose++) {
            Object[] values=model("fvm","ae");Object model=values[0];field(model.getClass(),"e").setBoolean(model,baby);
            NativePoseFox entity=(NativePoseFox)allocate(NativePoseFox.class);entity.pose=pose;
            Class.forName("fvm").getMethod("a",Class.forName("cfo"),float.class,float.class,float.class).invoke(model,entity,0f,0f,0f);
            Class.forName("fvm").getMethod("a",Class.forName("cfo"),float.class,float.class,float.class,float.class,float.class).invoke(model,entity,0f,0f,0f,0f,0f);
            if(!first)out.append(',');first=false;out.append('"').append("fox-"+(baby?"baby-":"adult-")+pose).append("\":");parts(out,values[1]);
        }
        for(boolean sitting:new boolean[]{false,true}) {
            Object[] values=model("fuv","u");Object model=values[0];
            NativePoseCat entity=(NativePoseCat)allocate(NativePoseCat.class);entity.sitting=sitting;
            Class.forName("fuv").getMethod("a",Class.forName("cfh"),float.class,float.class,float.class).invoke(model,entity,0f,0f,0f);
            Class.forName("fuv").getMethod("a",Class.forName("cfh"),float.class,float.class,float.class,float.class,float.class).invoke(model,entity,0f,0f,0f,0f,0f);
            out.append(',').append('"').append("cat-"+(sitting?"sitting":"standing")).append("\":");parts(out,values[1]);
        }
        for(String pose:new String[]{"b","c"}) {
            Object[] values=model("fwk","aH");Object model=values[0];Class<?> state=Class.forName("fwk$a");Object selected=state.getField(pose).get(null);
            Method prepare=Class.forName("fwk").getDeclaredMethod("a",state);prepare.setAccessible(true);prepare.invoke(model,selected);
            Method setup=Class.forName("fwk").getDeclaredMethod("a",state,int.class,float.class,float.class,float.class,float.class,float.class);setup.setAccessible(true);setup.invoke(model,selected,0,0f,0f,0f,0f,0f);
            out.append(',').append('"').append("parrot-"+(pose.equals("c")?"sitting":"standing")).append("\":");parts(out,values[1]);
        }
        for(boolean resting:new boolean[]{false,true}) {
            Object[] values=model("fun","h");Object model=values[0];
            NativePoseBat entity=(NativePoseBat)allocate(NativePoseBat.class);entity.resting=resting;
            bsm flying=new bsm(),rest=new bsm();
            field(cez.class,"d").set(entity,flying);field(cez.class,"e").set(entity,rest);
            (resting?rest:flying).a(0);
            Class.forName("fun").getMethod("a",Class.forName("cez"),float.class,float.class,float.class,float.class,float.class).invoke(model,entity,0f,0f,0f,0f,0f);
            out.append(',').append('"').append("bat-"+(resting?"resting":"flying")).append("\":");parts(out,values[1]);
        }
        for(boolean carrying:new boolean[]{false,true}) {
            Object[] values=model("fvi","Y");
            field(values[0].getClass(),"a").setBoolean(values[0],carrying);
            Object entity=allocate(NativePoseHumanoid.class);
            Class.forName("fvi").getMethod("a",Class.forName("btn"),float.class,float.class,float.class,float.class,float.class).invoke(values[0],entity,0f,0f,0f,0f,0f);
            out.append(',').append('"').append("enderman-"+(carrying?"carrying":"standing")).append("\":");parts(out,values[1]);
        }
        NativePoseBlockRenderer renderer=(NativePoseBlockRenderer)allocate(NativePoseBlockRenderer.class);
        gnw layer=new gnw(null,renderer);
        layer.a(new fbi(),null,0,(NativePoseEnderman)allocate(NativePoseEnderman.class),0f,0f,0f,0f,0f,0f);
        out.append("},\"endermanCarriedBlockTransform\":[");
        for(int i=0;i<16;i++) { if(i>0)out.append(',');out.append(renderer.matrix[i]); }
        out.append("],\"shulker\":");shulker(out);
        Class.forName("akt").getMethod("a",String.class).invoke(null,out.append('}').toString());
    }
}
