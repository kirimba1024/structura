import com.google.gson.*;
import java.lang.reflect.*;
import java.lang.invoke.*;
import java.util.*;
class NativeNamedCamel extends NativeCamel {
    boolean baby;
    wz name;
    NativeNamedCamel(){super();}
    @Override public boolean ai(){return name!=null;}
    @Override public wz ah(){return name;}
    @Override public bua at(){return sitting?bua.k:bua.a;}
    @Override public boolean fn(){return false;}
    @Override public boolean cp(){return false;}
    @Override public boolean o_(){return baby;}
}
public class ExtractCamelDimensions {
    static JsonArray values(float... values){JsonArray result=new JsonArray();for(float value:values)result.add(value);return result;}
    static JsonArray mesh(fuu<?> model,fbi stack)throws Exception{
        JsonArray result=new JsonArray();JsonArray[] face={new JsonArray()};int[] count={0};
        fbm sink=(fbm)Proxy.newProxyInstance(fbm.class.getClassLoader(),new Class<?>[]{fbm.class},(proxy,method,args)->{
            if(method.getName().equals("a")&&args!=null&&args.length==11){
                face[0].add(values((float)args[0],(float)args[1],(float)args[2],(float)args[4],(float)args[5]));
                if(++count[0]%4==0){result.add(face[0]);face[0]=new JsonArray();}return null;
            }
            if(method.isDefault())return InvocationHandler.invokeDefault(proxy,method,args);
            if(method.getReturnType().isInstance(proxy))return proxy;
            throw new IllegalStateException("Unexpected vertex method: "+method);
        });
        model.a(stack,sink,0,0,-1);if(count[0]!=72*4)throw new IllegalStateException("Invalid Camel face count: "+count[0]);return result;
    }
    public static void main(String[]args)throws Exception{
        ab.a();akt.a();Field access=sun.misc.Unsafe.class.getDeclaredField("theUnsafe");access.setAccessible(true);sun.misc.Unsafe unsafe=(sun.misc.Unsafe)access.get(null);
        Object renderer=unsafe.allocateInstance(gjq.class);Method rotation=glk.class.getDeclaredMethod("a",btn.class,fbi.class,float.class,float.class,float.class,float.class);
        MethodHandle rotate=MethodHandles.privateLookupIn(glk.class,MethodHandles.lookup()).unreflectSpecial(rotation,glk.class).bindTo(renderer);
        Method update=cgv.class.getDeclaredMethod("gV");update.setAccessible(true);
        Object definition=null;for(var entry:fyh.a().entrySet())if(entry.getKey().toString().equals("minecraft:camel#main"))definition=entry.getValue();if(definition==null)throw new IllegalStateException("Camel layer missing");
        JsonObject result=new JsonObject();result.addProperty("version","1.21.1");JsonObject profiles=new JsonObject(),poses=new JsonObject();
        for(boolean sitting:new boolean[]{false,true})for(boolean baby:new boolean[]{false,true}){
            NativeNamedCamel entity=(NativeNamedCamel)unsafe.allocateInstance(NativeNamedCamel.class);entity.sitting=sitting;entity.baby=baby;entity.name=wz.b("Dinnerbone");
            bsu base=sitting?(bsu)ExtractCamelPose.field(cgv.class,"cL").get(null):bsx.o.n();bsu dimensions=base.a(entity.ea());ExtractCamelPose.field(bsr.class,"bd").set(entity,dimensions);
            String profile=sitting+"-"+baby;JsonObject data=new JsonObject();data.add("size",values(dimensions.a(),dimensions.b()));data.addProperty("age_scale",entity.ea());profiles.add(profile,data);
            JsonObject names=new JsonObject();for(String name:new String[]{"Dinnerbone","Grumm","Normal"}){entity.name=wz.b(name);names.addProperty(name,glk.e(entity));}data.add("names",names);entity.name=wz.b("Dinnerbone");
            for(String name:new String[]{"ci","cj","ck","cl","cm"})ExtractCamelPose.field(cgv.class,name).set(entity,new bsm());ExtractCamelPose.field(cgv.class,"cN").setInt(entity,1);update.invoke(entity);
            for(int yaw:new int[]{0,90,237}){
                fyk root=((fyq)definition).a();fuu<NativeNamedCamel> model=new fuu<>(root);model.e=baby;model.a(entity,0,0,0,0,0);
                fbi stack=new fbi();try{rotate.invokeWithArguments(entity,stack,0f,(float)yaw,0f,1f);}catch(Throwable error){throw new RuntimeException(error);}
                stack.b(-1f,-1f,1f);stack.a(0f,-1.501f,0f);stack.a();stack.b(0.0625f,0.0625f,0.0625f);JsonObject pose=new JsonObject();pose.add("matrix",values(stack.c().a().get(new float[16])));stack.b();pose.add("mesh",mesh(model,stack));poses.add(profile+"-"+yaw,pose);
            }
        }
        result.add("profiles",profiles);result.add("poses",poses);akt.a("CAMEL_DIMENSIONS="+result);
    }
}
