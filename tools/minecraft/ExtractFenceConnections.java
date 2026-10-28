package dev.structura.tools;
import java.lang.reflect.*;
import java.util.*;
public final class ExtractFenceConnections {
 static String q(Object x){return "\""+x.toString().replace("\\","\\\\").replace("\"","\\\"")+"\"";}
 static String props(Object s){String v=s.toString();if(!v.contains("["))return "";String[] p=v.substring(v.indexOf('[')+1,v.length()-1).split(",");Arrays.sort(p);return String.join(",",p);}
 public static void main(String[] args)throws Exception{
  String[] c=args[0].split(",");Class.forName(c[0]).getMethod("a").invoke(null);Class.forName(c[1]).getMethod("a").invoke(null);
  Class<?> block=Class.forName(c[2]),state=Class.forName(c[4]),pos=Class.forName(c[5]);
  Map<String,Object> blocks=new TreeMap<>();
  for(Field f:Class.forName(c[3]).getFields())if(f.getType()==block&&Modifier.isStatic(f.getModifiers())){Object b=f.get(null);blocks.put(b.toString().replace("Block{","").replace("}",""),b);}
  Object oak=blocks.get("minecraft:oak_fence"),nether=blocks.get("minecraft:nether_brick_fence");
  Method connect=Arrays.stream(oak.getClass().getMethods()).filter(m->m.getReturnType()==boolean.class&&m.getParameterCount()==3&&m.getParameterTypes()[0]==state&&m.getParameterTypes()[1]==boolean.class&&m.getParameterTypes()[2].isEnum()).findFirst().orElseThrow();
  Class<?> direction=connect.getParameterTypes()[2];Object[] dirs=new Object[4];String[] names={"north","east","south","west"};
  for(Object d:direction.getEnumConstants())for(int i=0;i<4;i++)if(d.toString().equals(names[i]))dirs[i]=d;
  Object fenceTag=null,woodTag=null;
  for(Field f:Class.forName(c[7]).getFields())if(Modifier.isStatic(f.getModifiers())){Object t=f.get(null);if(t==null)continue;String text=t.toString();if(text.endsWith("/ minecraft:fences]"))fenceTag=t;if(text.endsWith("/ minecraft:wooden_fences]"))woodTag=t;}
  if(fenceTag==null||woodTag==null)throw new IllegalStateException("Fence tags unavailable");
  Set<String> wood=new HashSet<>(Arrays.asList(args[1].split(",")));
  Method holder=Arrays.stream(block.getMethods()).filter(m->{if(m.getParameterCount()!=0)return false;return Arrays.stream(m.getReturnType().getDeclaredMethods()).anyMatch(x->x.getParameterCount()==1&&x.getParameterTypes()[0]==Collection.class);}).findFirst().orElseThrow();
  for(var e:blocks.entrySet())if(e.getKey().endsWith("_fence")){
   Object h=holder.invoke(e.getValue());Method bind=Arrays.stream(h.getClass().getDeclaredMethods()).filter(m->m.getParameterCount()==1&&m.getParameterTypes()[0]==Collection.class).findFirst().orElseThrow();bind.setAccessible(true);bind.invoke(h,wood.contains(e.getKey())?List.of(fenceTag,woodTag):List.of(fenceTag));
  }
  Object empty=Class.forName(c[6]).getField("a").get(null),zero=pos.getConstructor(int.class,int.class,int.class).newInstance(0,0,0);
  Method support=Arrays.stream(state.getMethods()).filter(m->m.getReturnType()==boolean.class&&m.getParameterCount()==3&&m.getParameterTypes()[1]==pos&&m.getParameterTypes()[2]==direction).findFirst().orElseThrow();
  boolean[] reads={false};Class<?> getter=support.getParameterTypes()[0];Object probe=Proxy.newProxyInstance(getter.getClassLoader(),new Class<?>[]{getter},(proxy,m,a)->{if(m.getDeclaringClass()!=Object.class)reads[0]=true;return m.invoke(empty,a);});StringJoiner result=new StringJoiner(",","{","}");int count=0;
  for(var e:blocks.entrySet()){
   Object b=e.getValue(),def=block.getMethod("o").invoke(b),definition=block.getMethod(c[8]).invoke(b);List<?> states=(List<?>)definition.getClass().getMethod("a").invoke(definition);
   Map<String,Integer> values=new TreeMap<>();int defaultMask=-1;
   for(Object s:states){int mask=0;for(int i=0;i<4;i++){
    boolean a=(Boolean)connect.invoke(oak,s,false,dirs[i]),b1=(Boolean)connect.invoke(oak,s,true,dirs[i]);
    boolean d=(Boolean)connect.invoke(nether,s,false,dirs[i]),e1=(Boolean)connect.invoke(nether,s,true,dirs[i]);
    boolean sturdy=false;reads[0]=false;
    if(a!=b1||d!=e1)sturdy=(Boolean)support.invoke(s,probe,zero,dirs[(i+2)%4]);
    if(reads[0]){if(a!=b1)mask|=1<<(i+8);if(d!=e1)mask|=1<<(i+12);}
    if(a==b1?a:sturdy)mask|=1<<i;
    if(d==e1?d:sturdy)mask|=1<<(i+4);
   }values.put(props(s),mask);if(s.equals(def))defaultMask=mask;count++;}
   if(defaultMask<0)throw new IllegalStateException("Default state unavailable");
   StringJoiner variants=new StringJoiner(",","{","}");for(var v:values.entrySet())if(v.getValue()!=defaultMask)variants.add(q(v.getKey())+":"+v.getValue());
   result.add(q(e.getKey())+":{\"mask\":"+defaultMask+",\"variants\":"+variants+"}");
  }
  Class.forName(c[1]).getMethod("a",String.class).invoke(null,"FENCE_PROFILE={\"states\":"+count+",\"blocks\":"+result+"}");
 }
}
