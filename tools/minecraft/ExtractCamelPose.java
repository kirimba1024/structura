import java.lang.reflect.*;
import java.util.*;
class NativeCamel extends cgv {
    boolean sitting,saddled,ridden;
    NativeCamel(){super(null,null);}
    @Override public boolean gn(){return sitting;}
    @Override public long gy(){return 64;}
    @Override public boolean i(){return saddled;}
    @Override public boolean bT(){return ridden;}
    @Override public int c(){return 0;}
    @Override public boolean x(){return false;}
}
public class ExtractCamelPose {
    static Field field(Class<?> type,String name) throws Exception {
        for(Class<?> c=type;c!=null;c=c.getSuperclass()) {
            try { Field f=c.getDeclaredField(name);f.setAccessible(true);return f; } catch(NoSuchFieldException ignored) {}
        }
        throw new NoSuchFieldException(name);
    }
    static void parts(StringBuilder out,Object part,fbi stack) throws Exception {
        stack.a();((fyk)part).a(stack);
        out.append("{\"transform\":[");String[] fields={"b","c","d","e","f","g","h","i","j"};
        for(int i=0;i<fields.length;i++) { if(i>0)out.append(',');out.append(field(part.getClass(),fields[i]).getFloat(part)); }
        out.append("],\"matrix\":[");float[] matrix=stack.c().a().get(new float[16]);for(int i=0;i<16;i++){if(i>0)out.append(',');out.append(matrix[i]);}out.append("],\"visible\":").append(field(part.getClass(),"k").getBoolean(part)).append(",\"skipDraw\":").append(field(part.getClass(),"l").getBoolean(part)).append(",\"children\":{");
        boolean first=true;
        for(Map.Entry<?,?> entry:((Map<?,?>)field(part.getClass(),"n").get(part)).entrySet()) {
            if(!first)out.append(',');first=false;out.append('"').append(entry.getKey()).append("\":");parts(out,entry.getValue(),stack);
        }
        out.append("}}");stack.b();
    }
    static String mesh(fuu<?> model) throws Exception {
        StringBuilder vertices=new StringBuilder("[");boolean[] first={true};int[] count={0};
        fbm sink=(fbm)Proxy.newProxyInstance(fbm.class.getClassLoader(),new Class<?>[]{fbm.class},(proxy,method,values)->{
            if(method.getName().equals("a") && values!=null && values.length==11) {
                if(count[0]%4==0){if(!first[0])vertices.append(',');first[0]=false;vertices.append('[');}else vertices.append(',');
                vertices.append('[').append((float)values[0]*16).append(',').append((float)values[1]*16).append(',').append((float)values[2]*16)
                    .append(',').append(values[4]).append(',').append(values[5]).append(']');
                if(++count[0]%4==0)vertices.append(']');return null;
            }
            if(method.isDefault())return InvocationHandler.invokeDefault(proxy,method,values);
            if(method.getReturnType().isInstance(proxy))return proxy;
            throw new IllegalStateException("Unexpected vertex method: "+method);
        });
        model.a(new fbi(),sink,0,0,-1);
        if(count[0]==0 || count[0]%4!=0)throw new IllegalStateException("Invalid native camel mesh");
        return vertices.append(']').toString();
    }
    public static void main(String[] args) throws Exception {
        ab.a();akt.a();Field access=sun.misc.Unsafe.class.getDeclaredField("theUnsafe");access.setAccessible(true);sun.misc.Unsafe unsafe=(sun.misc.Unsafe)access.get(null);
        Object definition=null;for(Map.Entry<?,?> entry:fyh.a().entrySet())if(entry.getKey().toString().equals("minecraft:camel#main"))definition=entry.getValue();if(definition==null)throw new IllegalStateException("Camel layer missing");
        Method update=cgv.class.getDeclaredMethod("gV");update.setAccessible(true);
        StringBuilder out=new StringBuilder("CAMEL={\"version\":\"1.21.1\",\"pose_clock\":64,\"young_transform\":[0,").append(0.45f*1.834375f*16).append(",0,0,0,0,0.45,0.45,0.45],\"poses\":{");boolean first=true;
        for(boolean sitting:new boolean[]{false,true})for(boolean saddle:new boolean[]{false,true})for(boolean ridden:new boolean[]{false,true})for(boolean baby:new boolean[]{false,true})for(float pitch:new float[]{-90,-25,0,45,90}) {
            fyk root=((fyq)definition).a();fuu<NativeCamel> model=new fuu<>(root);model.e=baby;
            NativeCamel entity=(NativeCamel)unsafe.allocateInstance(NativeCamel.class);entity.sitting=sitting;entity.saddled=saddle;entity.ridden=ridden;
            for(String name:new String[]{"ci","cj","ck","cl","cm"})field(cgv.class,name).set(entity,new bsm());
            field(cgv.class,"cN").setInt(entity,1);update.invoke(entity);model.a(entity,0,0,0,0,pitch);
            if(!first)out.append(',');first=false;
            out.append('"').append(sitting).append('-').append(saddle).append('-').append(ridden).append('-').append(baby).append('-').append(pitch).append("\":{\"parts\":");
            fbi stack=new fbi();if(baby){stack.b(0.45f,0.45f,0.45f);stack.a(0,1.834375f,0);}parts(out,root,stack);
            out.append(",\"mesh\":").append(mesh(model)).append('}');
        }
        akt.a(out.append("}}").toString());
    }
}
