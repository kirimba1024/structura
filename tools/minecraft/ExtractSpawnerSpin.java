package dev.structura.tools;

import com.google.gson.*;
import java.io.*;
import java.lang.invoke.MethodHandles;
import java.lang.reflect.*;

public final class ExtractSpawnerSpin {
    static void utf(DataOutputStream out, String text) throws Exception { out.writeByte(1); out.writeUTF(text); }
    static Class<?> world(Class<?> parent) throws Exception {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream(); DataOutputStream out = new DataOutputStream(bytes);
        out.writeInt(0xcafebabe); out.writeShort(0); out.writeShort(61); out.writeShort(19);
        utf(out,"NativeSpawnerWorldInput"); out.writeByte(7); out.writeShort(1);
        utf(out,parent.getName()); out.writeByte(7); out.writeShort(3);
        utf(out,"near"); utf(out,"Z"); out.writeByte(12); out.writeShort(5); out.writeShort(6);
        out.writeByte(9); out.writeShort(2); out.writeShort(7);
        utf(out,"random"); utf(out,"Layw;"); out.writeByte(12); out.writeShort(9); out.writeShort(10);
        out.writeByte(9); out.writeShort(2); out.writeShort(11);
        utf(out,"a"); utf(out,"(DDDD)Z"); utf(out,"E_"); utf(out,"()Layw;"); utf(out,"(Llk;DDDDDD)V"); utf(out,"Code");
        out.writeShort(0x21); out.writeShort(2); out.writeShort(4); out.writeShort(0);
        out.writeShort(2);
        for (int[] field : new int[][]{{5,6},{9,10}}) { out.writeShort(1); out.writeShort(field[0]); out.writeShort(field[1]); out.writeShort(0); }
        out.writeShort(3);
        method(out,13,14,1,9,new byte[]{0x2a,(byte)0xb4,0,8,(byte)0xac});
        method(out,15,16,1,1,new byte[]{0x2a,(byte)0xb4,0,12,(byte)0xb0});
        method(out,13,17,0,14,new byte[]{(byte)0xb1});
        out.writeShort(0);
        return MethodHandles.privateLookupIn(parent,MethodHandles.lookup()).defineHiddenClass(bytes.toByteArray(),true).lookupClass();
    }
    static void method(DataOutputStream out,int name,int descriptor,int stack,int locals,byte[] code) throws Exception {
        out.writeShort(1); out.writeShort(name); out.writeShort(descriptor); out.writeShort(1); out.writeShort(18);
        out.writeInt(12+code.length); out.writeShort(stack); out.writeShort(locals); out.writeInt(code.length); out.write(code); out.writeShort(0); out.writeShort(0);
    }
    static Field field(Class<?> type,String name) throws Exception { Field result=type.getDeclaredField(name); result.setAccessible(true); return result; }
    static void number(JsonObject out,String name,double value) { if(Double.isFinite(value))out.addProperty(name,value); else out.addProperty(name,Double.toString(value)); }
    public static void main(String[] args) throws Exception {
        Class.forName("ab").getMethod("a").invoke(null); Class.forName("akt").getMethod("a").invoke(null);
        Field access=Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe"); access.setAccessible(true); Object memory=access.get(null);
        Method allocate=memory.getClass().getMethod("allocateInstance",Class.class);
        Class<?> spawner=Class.forName("dby"), level=Class.forName("dcw"), input=world(level), pos=Class.forName("jd"), pose=Class.forName("fbi");
        Object world=allocate.invoke(memory,input); input.getField("random").set(world,Class.forName("ayw").getMethod("a").invoke(null));
        Object position=pos.getConstructor(int.class,int.class,int.class).newInstance(0,0,0);
        Object entity=allocate.invoke(memory,Class.forName("ckw"));
        Object type=((java.util.Optional<?>)Class.forName("bsx").getMethod("a",String.class).invoke(null,"minecraft:zombie")).orElseThrow();
        field(Class.forName("bsr"),"bd").set(entity,Class.forName("bsx").getMethod("n").invoke(type));
        Method render=Class.forName("ghp").getMethod("a",float.class,pose,Class.forName("gez"),int.class,Class.forName("bsr"),Class.forName("gkh"),double.class,double.class);
        JsonArray samples=new JsonArray();
        for(int delay:new int[]{-200,-1,0,1,20,200,800,32767})for(boolean interrupted:new boolean[]{false,true}) {
            Object value=allocate.invoke(memory,Class.forName("drw$1")); field(spawner,"d").setInt(value,delay); field(spawner,"n").setInt(value,16); field(spawner,"l").set(value,entity);
            for(int tick=0;tick<=24;tick++) {
                boolean near=!interrupted||tick<4||tick>=9&&tick<13||tick>=20;
                input.getField("near").setBoolean(world,near);
                if(tick>0)spawner.getMethod("a",level,pos).invoke(value,world,position);
                double previous=field(spawner,"h").getDouble(value), current=field(spawner,"g").getDouble(value);
                JsonObject sample=new JsonObject(); sample.addProperty("initial_delay",delay); sample.addProperty("interrupted",interrupted); sample.addProperty("tick",tick); sample.addProperty("near",near);
                sample.addProperty("delay",field(spawner,"d").getInt(value)); number(sample,"previous",previous); number(sample,"spin",current);
                JsonArray matrices=new JsonArray();
                if(Double.isFinite(previous)&&Double.isFinite(current))for(float partial:new float[]{0,0.5f,1}) {
                    Object stack=pose.getConstructor().newInstance();
                    try { render.invoke(null,partial,stack,null,0,entity,null,previous,current); throw new IllegalStateException("Expected dispatcher boundary"); }
                    catch(InvocationTargetException error) { if(!(error.getCause() instanceof NullPointerException)||!error.getCause().getStackTrace()[0].getClassName().equals("ghp"))throw error; }
                    Object last=pose.getMethod("c").invoke(stack), matrix=last.getClass().getMethod("a").invoke(last);
                    float[] values=(float[])matrix.getClass().getMethod("get",float[].class).invoke(matrix,new float[16]);
                    JsonObject frame=new JsonObject(); frame.addProperty("partial",partial); JsonArray transform=new JsonArray(); for(float component:values)transform.add(component);
                    frame.add("matrix",transform); matrices.add(frame);
                }
                sample.add("frames",matrices); samples.add(sample);
            }
        }
        JsonObject result=new JsonObject(); result.addProperty("version","1.21.1"); result.add("samples",samples);
        System.out.println("STRUCTURA_SPAWNER_SPIN="+result);
    }
}
