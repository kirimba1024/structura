import com.google.gson.*;
import java.lang.reflect.*;
class NativeNamedEntity extends cfh {
    wz name;
    NativeNamedEntity() { super(null,null); }
    @Override public boolean ai() { return name != null; }
    @Override public wz ah() { return name; }
    @Override public bua at() { return bua.a; }
    @Override public boolean fn() { return false; }
    @Override public boolean cp() { return false; }
}
public class ExtractNamedPose {
    public static void main(String[] args) throws Exception {
        ab.a(); akt.a();
        Field access=sun.misc.Unsafe.class.getDeclaredField("theUnsafe");access.setAccessible(true);sun.misc.Unsafe unsafe=(sun.misc.Unsafe)access.get(null);
        Object renderer=unsafe.allocateInstance(gmj.class);
        Method rotation=glk.class.getDeclaredMethod("a",btn.class,fbi.class,float.class,float.class,float.class,float.class);
        java.lang.invoke.MethodHandle rotate=java.lang.invoke.MethodHandles.privateLookupIn(glk.class,java.lang.invoke.MethodHandles.lookup()).unreflectSpecial(rotation,glk.class).bindTo(renderer);
        Method component=Class.forName("wz$a").getMethod("a",String.class,Class.forName("jo$a"));
        Object lookup=Class.forName("pd").getMethod("a").invoke(null);
        Field dimensions=bsr.class.getDeclaredField("bd");dimensions.setAccessible(true);
        JsonObject out=new JsonObject();JsonArray names=new JsonArray();
        String[] raw={"\"Dinnerbone\"","{\"text\":\"Grumm\"}","{\"text\":\"Dinne\",\"extra\":[{\"text\":\"rbone\"}]}","\"§aDinnerbone\"","\"dinnerbone\"","\"DinnerboneX\"","\" Dinnerbone\"","Dinnerbone","{\"translate\":\"Dinnerbone\"}","[\"Din\",\"nerbone\"]","{\"text\":\"Grumm\",\"extra\":[{\"text\":\"!\"}]}","{broken"};
        for(String text:raw) {
            JsonObject value=new JsonObject();value.addProperty("raw",text);NativeNamedEntity entity=(NativeNamedEntity)unsafe.allocateInstance(NativeNamedEntity.class);
            try { entity.name=(wz)component.invoke(null,text,lookup);value.addProperty("plain",entity.name.getString());value.addProperty("inverted",glk.e(entity)); }
            catch(Exception error) { value.addProperty("invalid",true);value.addProperty("error",error.toString()+" "+error.getCause()); }
            names.add(value);
        }
        out.add("names",names);JsonObject heights=new JsonObject();
        for(bsx<?> type:lt.f) { heights.addProperty(lt.f.b(type).toString(),type.n().b()); }
        out.add("heights",heights);JsonObject matrices=new JsonObject();
        float[][] presets={{1.4f,1f},{0.7f,1f},{1.95f,1f},{0.975f,0.5f},{4f,4.5f}};
        for(int i=0;i<presets.length;i++) for(int yaw:new int[]{0,90,237}) {
            NativeNamedEntity entity=(NativeNamedEntity)unsafe.allocateInstance(NativeNamedEntity.class);entity.name=wz.b("Dinnerbone");dimensions.set(entity,bsu.b(1f,presets[i][0]));
            fbi stack=new fbi();try { rotate.invokeWithArguments(entity,stack,0f,(float)yaw,0f,1f); } catch(Throwable error) { throw new RuntimeException(error); }stack.b(-1f,-1f,1f);stack.b(presets[i][1],presets[i][1],presets[i][1]);stack.a(0f,-1.501f,0f);stack.b(0.0625f,0.0625f,0.0625f);
            JsonArray matrix=new JsonArray();for(float value:stack.c().a().get(new float[16]))matrix.add(value);matrices.add(i+"-"+yaw,matrix);
        }
        out.add("matrices",matrices);akt.a("NAMED_POSE="+out);
    }
}
