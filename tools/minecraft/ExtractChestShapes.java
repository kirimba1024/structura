package dev.structura.tools;

import java.lang.invoke.MethodHandles;
import java.lang.reflect.*;
import java.util.*;
import jdk.internal.org.objectweb.asm.*;
import jdk.internal.org.objectweb.asm.Type;
import sun.misc.Unsafe;

public final class ExtractChestShapes {
    public static final Map<Object,Object> world = new HashMap<>();
    public static Object air, origin, level, look, hit;
    static Method fluid;
    public static Object read(Object position) { return world.getOrDefault(position,air); }
    public static Object water(Object position) throws Exception { return fluid.invoke(read(position)); }
    static String quote(Object value) { return "\""+value.toString().replace("\\","\\\\").replace("\"","\\\"")+"\""; }
    static String identifier(Object state) { return state.toString().replace("Block{","").replace("}",""); }
    static String property(Object state,String name) {
        return Arrays.stream(identifier(state).split("[\\[\\],]")).filter(p -> p.startsWith(name+"=")).findFirst().orElseThrow().split("=")[1];
    }
    static Object instance(Class<?> type,Map<String,String> getters,Class<?> state,Class<?> position,Class<?> fluidType) throws Exception {
        String name="StructuraChest"+type.getSimpleName();
        ClassWriter writer=new ClassWriter(ClassWriter.COMPUTE_MAXS);
        writer.visit(Opcodes.V17,Opcodes.ACC_PUBLIC,name,null,Type.getInternalName(type),null);
        Set<String> defined=new HashSet<>();
        for(Method method:type.getMethods()) {
            String descriptor=Type.getMethodDescriptor(method),field=getters.get(method.getName()+descriptor);
            boolean read=method.getReturnType()==state && Arrays.equals(method.getParameterTypes(),new Class<?>[]{position});
            boolean water=method.getReturnType()==fluidType && Arrays.equals(method.getParameterTypes(),new Class<?>[]{position});
            if(field==null && !read && !water || !defined.add(method.getName()+descriptor)) continue;
            MethodVisitor code=writer.visitMethod(Opcodes.ACC_PUBLIC,method.getName(),descriptor,null,null);
            code.visitCode();
            if(field!=null && field.equals("false")) { code.visitInsn(Opcodes.ICONST_0); code.visitInsn(Opcodes.IRETURN); }
            else {
                if(field!=null) code.visitFieldInsn(Opcodes.GETSTATIC,Type.getInternalName(ExtractChestShapes.class),field,"Ljava/lang/Object;");
                else {
                    code.visitVarInsn(Opcodes.ALOAD,1);
                    code.visitMethodInsn(Opcodes.INVOKESTATIC,Type.getInternalName(ExtractChestShapes.class),read?"read":"water","(Ljava/lang/Object;)Ljava/lang/Object;",false);
                }
                code.visitTypeInsn(Opcodes.CHECKCAST,Type.getInternalName(method.getReturnType())); code.visitInsn(Opcodes.ARETURN);
            }
            code.visitMaxs(0,0);code.visitEnd();
        }
        writer.visitEnd();
        Class<?> generated=MethodHandles.privateLookupIn(type,MethodHandles.lookup()).defineClass(writer.toByteArray());
        Field unsafe=Unsafe.class.getDeclaredField("theUnsafe");unsafe.setAccessible(true);
        return ((Unsafe)unsafe.get(null)).allocateInstance(generated);
    }
    public static void main(String[] args) throws Exception {
        String[] names=args[0].split(",");
        Class.forName(names[0]).getMethod("a").invoke(null);Class.forName(names[1]).getMethod("a").invoke(null);
        Class<?> block=Class.forName(names[2]),state=Class.forName(names[4]),position=Class.forName(names[5]);
        Map<String,Object> blocks=new TreeMap<>();Map<String,List<?>> states=new TreeMap<>();
        for(Field field:Class.forName(names[3]).getFields()) if(field.getType()==block && Modifier.isStatic(field.getModifiers())) {
            Object value=field.get(null);String id=value.toString().replace("Block{","").replace("}","");
            blocks.put(id,value);Object definition=block.getMethod(names[8]).invoke(value);
            states.put(id,(List<?>)definition.getClass().getMethod("a").invoke(definition));
        }
        air=block.getMethod("o").invoke(blocks.get("minecraft:air"));origin=position.getConstructor(int.class,int.class,int.class).newInstance(0,0,0);
        Object chest=blocks.get("minecraft:chest");
        Method update=Arrays.stream(chest.getClass().getDeclaredMethods()).filter(m -> m.getReturnType()==state && m.getParameterCount()==6).findFirst().orElseThrow();update.setAccessible(true);
        Class<?> direction=update.getParameterTypes()[1],accessor=update.getParameterTypes()[3];
        Map<String,Object> sides=new HashMap<>();for(Object side:direction.getEnumConstants()) sides.put(side.toString(),side);
        Method placement=Arrays.stream(chest.getClass().getDeclaredMethods()).filter(m -> m.getReturnType()==state && m.getParameterCount()==1).findFirst().orElseThrow();
        Class<?> context=placement.getParameterTypes()[0];Class<?> levelType=context.getMethod("q").getReturnType();
        Class<?> fluidType=levelType.getMethod("b_",position).getReturnType();
        fluid=Arrays.stream(state.getMethods()).filter(m -> m.getReturnType()==fluidType && m.getParameterCount()==0).findFirst().orElseThrow();
        level=instance(levelType,Map.of(),state,position,fluidType);
        Map<String,String> getters=new HashMap<>();
        for(var entry:Map.of("a","origin","q","level","g","look","k","hit","h","false").entrySet()) {
            Method method=context.getMethod(entry.getKey());getters.put(method.getName()+Type.getMethodDescriptor(method),entry.getValue());
        }
        Object input=instance(context,getters,state,position,fluidType);hit=sides.get("up");
        Object view=Proxy.newProxyInstance(accessor.getClassLoader(),new Class<?>[]{accessor},(proxy,method,arguments) -> {
            if(method.getReturnType()==void.class) return null;
            throw new IllegalStateException("Unexpected chest update context: "+method);
        });
        List<Object> all=new ArrayList<>();all.add(air);all.add(block.getMethod("o").invoke(blocks.get("minecraft:stone")));all.add(block.getMethod("o").invoke(blocks.get("minecraft:water")));
        for(String kind:List.of("minecraft:chest","minecraft:trapped_chest","minecraft:ender_chest")) all.addAll(states.get(kind));
        Map<Object,Integer> indices=new HashMap<>();for(int i=0;i<all.size();i++)indices.put(all.get(i),i);
        List<Integer> targets=new ArrayList<>(),neighbours=new ArrayList<>(),placed=new ArrayList<>();
        for(int i=0;i<all.size();i++) {
            Object s=all.get(i);String id=identifier(s);
            if(!id.contains("waterlogged=true") && !id.startsWith("minecraft:water")) neighbours.add(i);
            if(id.startsWith("minecraft:chest[") || id.startsWith("minecraft:trapped_chest[")) {
                if(property(s,"waterlogged").equals("false"))targets.add(i);
                if(property(s,"type").equals("single"))placed.add(i);
            }
        }
        List<String> directions=List.of("north","east","south","west","up","down");
        byte[] updates=new byte[targets.size()*directions.size()*neighbours.size()];int cursor=0;
        for(int target:targets)for(String side:directions)for(int neighbour:neighbours) {
            Object own=all.get(target);Object owner=blocks.get(identifier(own).split("\\[")[0]);
            Object result=update.invoke(owner,own,sides.get(side),all.get(neighbour),view,origin,origin);
            updates[cursor++]=indices.get(result).byteValue();
        }
        byte[] placements=new byte[placed.size()*neighbours.size()*neighbours.size()];cursor=0;
        String[] horizontal={"north","east","south","west"};
        Constructor<?> pos=position.getConstructor(int.class,int.class,int.class);
        int[] xs={0,1,0,-1},zs={-1,0,1,0};
        for(int target:placed) {
            Object own=all.get(target),owner=blocks.get(identifier(own).split("\\[")[0]);String facing=property(own,"facing");
            int facingIndex=Arrays.asList(horizontal).indexOf(facing);look=sides.get(horizontal[(facingIndex+2)%4]);
            int right=(facingIndex+1)%4,left=(facingIndex+3)%4;
            for(int a:neighbours)for(int b:neighbours) {
                world.clear();world.put(origin,property(own,"waterlogged").equals("true")?all.get(2):air);
                world.put(pos.newInstance(xs[right],0,zs[right]),all.get(a));world.put(pos.newInstance(xs[left],0,zs[left]),all.get(b));
                Object result=placement.invoke(owner,input);placements[cursor++]=indices.get(result).byteValue();
            }
        }
        StringJoiner encoded=new StringJoiner(",","[","]");for(Object s:all)encoded.add(quote(identifier(s)));
        String result="{\"states\":"+encoded+",\"targets\":"+targets+",\"neighbours\":"+neighbours+",\"placed\":"+placed+",\"updates\":"+quote(Base64.getEncoder().encodeToString(updates))+",\"placements\":"+quote(Base64.getEncoder().encodeToString(placements))+"}";
        Class.forName(names[1]).getMethod("a",String.class).invoke(null,"CHEST_CASES="+result);
    }
}
