package dev.structura.tools;
import java.lang.reflect.*;
import java.util.*;
import com.google.gson.*;
public final class ExtractEntityLayers {
    static Class<?> part,stack,consumer,location;
    static Object sink;
    static final List<float[]> vertices = new ArrayList<>();
    static Object root(String key) throws Exception {
        Object layer = Class.forName("fyj").getField(key).get(null);
        Map<?,?> definitions = (Map<?,?>)Class.forName("fyh").getMethod("a").invoke(null);
        Object value = definitions.get(layer);
        return value.getClass().getMethod("a").invoke(value);
    }
    static Object texture(String value) throws Exception { return location.getMethod("b",String.class).invoke(null,"textures/"+value+".png"); }
    static JsonObject capture(Object root,Object material) throws Exception {
        vertices.clear();part.getMethod("a",stack,consumer,int.class,int.class).invoke(root,stack.getConstructor().newInstance(),sink,0xf000f0,0);
        if(vertices.size()%4!=0)throw new IllegalStateException("Incomplete quads");
        JsonObject out=new JsonObject();out.addProperty("render_type",material.toString());out.addProperty("quads",vertices.size()/4);
        JsonArray faces=new JsonArray();for(int i=0;i<vertices.size();i+=4){JsonArray face=new JsonArray();for(int k=0;k<4;k++){JsonArray point=new JsonArray();for(float x:vertices.get(i+k))point.add(x);face.add(point);}faces.add(face);}out.add("faces",faces);return out;
    }
    static Field field(Class<?> type,String name)throws Exception{Field f=type.getDeclaredField(name);f.setAccessible(true);return f;}
    public static void main(String[] args)throws Exception{
        Class.forName("ab").getMethod("a").invoke(null);Class.forName("akt").getMethod("a").invoke(null);
        part=Class.forName("fyk");stack=Class.forName("fbi");consumer=Class.forName("fbm");location=Class.forName("akr");
        sink=Proxy.newProxyInstance(consumer.getClassLoader(),new Class<?>[]{consumer},(proxy,method,values)->{
            if(method.getName().equals("a")&&values!=null&&values.length==11){vertices.add(new float[]{(Float)values[0],(Float)values[1],(Float)values[2],(Float)values[4],(Float)values[5]});return null;}
            if(method.isDefault())return InvocationHandler.invokeDefault(proxy,method,values);
            if(method.getReturnType()==consumer)return proxy;
            if(method.getName().equals("toString"))return "StructuraFinalLayerCapture";
            if(method.getName().equals("hashCode"))return System.identityHashCode(proxy);
            if(method.getName().equals("equals"))return proxy==values[0];
            throw new IllegalStateException(method.toString());
        });
        JsonObject out=new JsonObject();out.addProperty("version","1.21.1");out.addProperty("client_sha1","30c73b1c5da787909b2f73340419fdf13b9def88");
        Class<?> breeze=Class.forName("fut"),render=Class.forName("gfh");
        Method select=Class.forName("gjp").getMethod("a",breeze,Array.newInstance(part,0).getClass());
        JsonObject layers=new JsonObject();
        for(String name:new String[]{"base","wind","eyes"}){
            Object r=root(name.equals("wind")?"t":"s"),model=breeze.getConstructor(part).newInstance(r);
            Field alloc=Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe");alloc.setAccessible(true);Object memory=alloc.get(null);
            Class<?> breezeEntity=Class.forName("ckz"),state=Class.forName("bsm");Object saved=memory.getClass().getMethod("allocateInstance",Class.class).invoke(memory,breezeEntity);
            for(String f:new String[]{"cc","c","d","e"})field(breezeEntity,f).set(saved,state.getConstructor().newInstance());
            breeze.getMethod("a",breezeEntity,float.class,float.class,float.class,float.class,float.class).invoke(model,saved,0f,0f,0f,0f,0f);
            String[] selectors=name.equals("base")?new String[]{"b","d"}:name.equals("wind")?new String[]{"e"}:new String[]{"b","c"};
            Object enabled=Array.newInstance(part,selectors.length);for(int i=0;i<selectors.length;i++)Array.set(enabled,i,breeze.getMethod(selectors[i]).invoke(model));
            select.invoke(null,model,enabled);
            Object tex=texture("entity/breeze/"+(name.equals("base")?"breeze":"breeze_"+name));
            Object material=name.equals("base")?breeze.getMethod("a",location).invoke(model,tex):name.equals("wind")?render.getMethod("a",location,float.class,float.class).invoke(null,tex,0f,0f):render.getMethod("q",location).invoke(null,tex);
            JsonObject layer=capture(r,material);layer.addProperty("native_visibility_helper","gjp.a(fut,fyk[])");layers.add(name,layer);
        }
        out.add("breeze",layers);
        JsonObject slime=new JsonObject();Object slimeTexture=texture("entity/slime/slime");
        Object inner=root("bt"),outer=root("bu"),model=Class.forName("fxi").getConstructor(part).newInstance(inner);
        slime.add("inner",capture(inner,model.getClass().getMethod("a",location).invoke(model,slimeTexture)));
        slime.add("outer",capture(outer,render.getMethod("i",location).invoke(null,slimeTexture)));out.add("slime",slime);
        Class<?> frog=Class.forName("cgy"),frogModel=Class.forName("fvn"),animation=Class.forName("bsm");
        Field access=Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe");access.setAccessible(true);Object unsafe=access.get(null);
        Object entity=unsafe.getClass().getMethod("allocateInstance",Class.class).invoke(unsafe,frog);
        for(String f:new String[]{"cg","ch","ci","cj"})field(frog,f).set(entity,animation.getConstructor().newInstance());
        field(Class.forName("bsr"),"aj").setBoolean(entity,true);
        JsonObject poses=new JsonObject();
        for(boolean croaking:new boolean[]{false,true}){
            if(croaking)animation.getMethod("a",int.class).invoke(field(frog,"ch").get(entity),0);
            Object r=root("af"),fm=frogModel.getConstructor(part).newInstance(r);
            frogModel.getMethod("a",frog,float.class,float.class,float.class,float.class,float.class).invoke(fm,entity,0f,0f,0f,0f,0f);
            Object croakingPart=field(frogModel,"p").get(fm);
            JsonObject pose=capture(r,frogModel.getMethod("a",location).invoke(fm,texture("entity/frog/temperate_frog")));
            pose.addProperty("croaking_visible",field(part,"k").getBoolean(croakingPart));pose.addProperty("water",true);pose.addProperty("limb_motion",0);poses.add(croaking?"croaking_animation_started":"neutral",pose);
        }
        out.add("frog",poses);Class.forName("akt").getMethod("a",String.class).invoke(null,"STRUCTURA_LAYERS="+out);
    }
}
