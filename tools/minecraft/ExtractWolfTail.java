import java.lang.reflect.*;
import java.util.*;
class TailWolf extends cgh {
    boolean tame,angry,sitting;float health;bus maximum;
    TailWolf(){super(null,null);}
    @Override public boolean s(){return tame;}
    @Override public boolean ad_(){return angry;}
    @Override public boolean x(){return sitting;}
    @Override public float ew(){return health;}
    @Override public double g(jm<bur> value){return maximum.f();}
    @Override public float H(float value){return 0;}
    @Override public float I(float value){return 0;}
    @Override public float g(float a,float b){return 0;}
}
public class ExtractWolfTail {
    static Field field(Class<?> type,String name)throws Exception{
        for(Class<?> c=type;c!=null;c=c.getSuperclass())try{Field f=c.getDeclaredField(name);f.setAccessible(true);return f;}catch(NoSuchFieldException ignored){}
        throw new NoSuchFieldException(name);
    }
    static String quote(String text){return "\""+text.replace("\\","\\\\").replace("\"","\\\"")+"\"";}
    static void parts(StringBuilder out,fyk part,fbi stack)throws Exception{
        stack.a();part.a(stack);out.append("{\"transform\":[");String[] keys={"b","c","d","e","f","g","h","i","j"};
        for(int i=0;i<9;i++){if(i>0)out.append(',');out.append(field(fyk.class,keys[i]).getFloat(part));}
        out.append("],\"matrix\":[");float[] matrix=stack.c().a().get(new float[16]);for(int i=0;i<16;i++){if(i>0)out.append(',');out.append(matrix[i]);}
        out.append("],\"children\":{");boolean first=true;
        for(Map.Entry<?,?> entry:((Map<?,?>)field(fyk.class,"n").get(part)).entrySet()){
            if(!first)out.append(',');first=false;out.append(quote((String)entry.getKey())).append(':');parts(out,(fyk)entry.getValue(),stack);
        }
        out.append("}}");stack.b();
    }
    static fbi stack(fyb<?> model,boolean baby)throws Exception{
        fbi result=new fbi();if(baby){float scale=1/field(fuf.class,"h").getFloat(model),offset=field(fuf.class,"i").getFloat(model);result.b(scale,scale,scale);result.a(0,offset/16,0);}return result;
    }
    static String mesh(fyk tail,fbi stack)throws Exception{
        StringBuilder out=new StringBuilder("[");int[] count={0};
        fbm sink=(fbm)Proxy.newProxyInstance(fbm.class.getClassLoader(),new Class<?>[]{fbm.class},(proxy,method,values)->{
            if(method.getName().equals("a")&&values!=null&&values.length==11){
                if(count[0]%4==0){if(count[0]>0)out.append(',');out.append('[');}else out.append(',');
                out.append('[').append((float)values[0]*16).append(',').append((float)values[1]*16).append(',').append((float)values[2]*16).append(',').append(values[4]).append(',').append(values[5]).append(']');
                if(++count[0]%4==0)out.append(']');return null;
            }
            if(method.isDefault())return InvocationHandler.invokeDefault(proxy,method,values);
            if(method.getReturnType().isInstance(proxy))return proxy;
            throw new IllegalStateException("Unexpected vertex method: "+method);
        });
        tail.a(stack,sink,0,0,-1);if(count[0]!=24)throw new IllegalStateException("Invalid tail vertex count: "+count[0]);return out.append(']').toString();
    }
    static ub attribute(double base,double[][] modifiers)throws Exception{
        ub tag=new ub();tag.a("id","minecraft:generic.max_health");tag.a("base",base);uh values=new uh();
        for(int i=0;i<modifiers.length;i++){
            buu.a operation=(buu.a)Class.forName("buu$a").getEnumConstants()[(int)modifiers[i][0]];
            values.add(new buu(akr.a("fixture","modifier_"+i),modifiers[i][1],operation).a());
        }
        if(!values.isEmpty())tag.a("modifiers",values);return tag;
    }
    public static void main(String[] args)throws Exception{
        ab.a();akt.a();Field access=sun.misc.Unsafe.class.getDeclaredField("theUnsafe");access.setAccessible(true);sun.misc.Unsafe unsafe=(sun.misc.Unsafe)access.get(null);
        Map<String,ub> attributes=new LinkedHashMap<>();attributes.put("base8",attribute(8,new double[][]{}));attributes.put("base40",attribute(40,new double[][]{}));attributes.put("base60",attribute(60,new double[][]{}));attributes.put("modifiers",attribute(40,new double[][]{{0,8},{1,0.25},{2,0.2}}));attributes.put("minimum",attribute(0,new double[][]{}));attributes.put("maximum",attribute(2000,new double[][]{}));
        Object definition=null;for(Map.Entry<?,?> entry:fyh.a().entrySet())if(entry.getKey().toString().equals("minecraft:wolf#main"))definition=entry.getValue();if(definition==null)throw new IllegalStateException("Native wolf layer missing");
        StringBuilder out=new StringBuilder("WOLF_TAIL={\"version\":\"1.21.1\",\"default_maximum\":").append(cgh.gw().a().a(buw.s)).append(",\"attributes\":{");boolean first=true;
        for(Map.Entry<String,ub> entry:attributes.entrySet()){if(!first)out.append(',');first=false;out.append(quote(entry.getKey())).append(':').append(quote(entry.getValue().toString()));}
        out.append("},\"angles\":[");first=true;
        for(Map.Entry<String,ub> entry:attributes.entrySet())for(float requested:new float[]{-10,0,8,20,40,5000})for(boolean tame:new boolean[]{false,true})for(boolean angry:new boolean[]{false,true}){
            bus maximum=new bus(buw.s,value->{});maximum.a(entry.getValue());TailWolf wolf=(TailWolf)unsafe.allocateInstance(TailWolf.class);wolf.tame=tame;wolf.angry=angry;wolf.maximum=maximum;wolf.health=Math.max(0,Math.min(requested,(float)maximum.f()));
            if(!first)out.append(',');first=false;out.append("{\"attribute\":").append(quote(entry.getKey())).append(",\"requested_health\":").append(requested).append(",\"maximum\":").append(maximum.f()).append(",\"health\":").append(wolf.health).append(",\"tame\":").append(tame).append(",\"angry\":").append(angry).append(",\"angle\":").append(wolf.gy()).append('}');
        }
        out.append("],\"poses\":{");first=true;
        String[] names={"wild","hurt","half","healthy","modified","angry"};float[] health={8,0,20,40,36,20};
        for(int sample=0;sample<names.length;sample++)for(boolean sitting:new boolean[]{false,true})for(boolean baby:new boolean[]{false,true}){
            String attribute=sample==0?"base8":sample==4?"modifiers":"base40";bus maximum=new bus(buw.s,value->{});maximum.a(attributes.get(attribute));TailWolf wolf=(TailWolf)unsafe.allocateInstance(TailWolf.class);wolf.maximum=maximum;wolf.health=health[sample];wolf.tame=sample!=0;wolf.angry=sample==5;wolf.sitting=sitting;
            fyk root=((fyq)definition).a();fyb<TailWolf> model=new fyb<>(root);model.e=baby;model.a(wolf,0,0,0);model.a(wolf,0,0,wolf.gy(),0,0);fyk tail=(fyk)((Map<?,?>)field(fyk.class,"n").get(root)).get("tail");
            if(!first)out.append(',');first=false;out.append(quote(names[sample]+"-"+sitting+"-"+baby)).append(":{\"attribute\":").append(quote(attribute)).append(",\"health\":").append(wolf.health).append(",\"tame\":").append(wolf.tame).append(",\"angry\":").append(wolf.angry).append(",\"sitting\":").append(sitting).append(",\"baby\":").append(baby).append(",\"tail\":");parts(out,tail,stack(model,baby));out.append(",\"mesh\":").append(mesh(tail,stack(model,baby))).append('}');
        }
        akt.a(out.append("}}").toString());
    }
}
