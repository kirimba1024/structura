import java.lang.reflect.*;
import java.util.*;
class NativeArmadillo extends cgn {
    cgn.a state;
    NativeArmadillo() { super(null,null); }
    @Override public cgn.a gl() { return state; }
}
public class ExtractArmadilloPose {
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
    static String babyModel(fui model) throws Exception {
        model.e=true;StringBuilder vertices=new StringBuilder("[");boolean[] first={true};int[] count={0};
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
        if(count[0]==0 || count[0]%4!=0)throw new IllegalStateException("Invalid native baby mesh");
        return vertices.append(']').toString();
    }
    public static void main(String[] args) throws Exception {
        ab.a();akt.a();Field access=sun.misc.Unsafe.class.getDeclaredField("theUnsafe");access.setAccessible(true);sun.misc.Unsafe unsafe=(sun.misc.Unsafe)access.get(null);
        Map<?,?> definitions=fyh.a();Method states=cgn.class.getDeclaredMethod("gw");states.setAccessible(true);
        StringBuilder out=new StringBuilder("ARMADILLO={\"version\":\"1.21.1\",\"poses\":{");StringBuilder babies=new StringBuilder();boolean first=true;
        for(String state:new String[]{"idle","scared","rolling","unrolling","rolled","unknown"}) for(float pitch:new float[]{-90,-22.5f,0,25,90}) {
            fyk root=((fyq)definitions.get(fyj.b)).a();fui model=new fui(root);
            NativeArmadillo entity=(NativeArmadillo)unsafe.allocateInstance(NativeArmadillo.class);entity.state=(cgn.a)Class.forName("cgn$a").getMethod("a",String.class).invoke(null,state);
            for(String name:new String[]{"cg","ch","ci"})field(cgn.class,name).set(entity,new bsm());
            states.invoke(entity);model.a(entity,0,0,0,0,pitch);
            if(!first){out.append(',');babies.append(',');}first=false;out.append('"').append(state).append('-').append(pitch).append("\":");parts(out,root,new fbi());
            babies.append('"').append(state).append('-').append(pitch).append("\":").append(babyModel(model));
        }
        fui model=new fui(((fyq)definitions.get(fyj.b)).a());
        float scale=field(fue.class,"a").getFloat(model),offset=field(fue.class,"b").getFloat(model);
        akt.a(out.append("},\"young_transform\":[0,").append(scale*offset).append(",0,0,0,0,").append(scale).append(',').append(scale).append(',').append(scale)
            .append("],\"baby_models\":{").append(babies).append("}}").toString());
    }
}
