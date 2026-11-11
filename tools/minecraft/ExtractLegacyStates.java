package dev.structura.tools;
import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;
import com.mojang.serialization.*;
import com.mojang.datafixers.*;
import com.google.gson.*;
public class ExtractLegacyStates {
 private enum Profile {
  LEAVES(32), HEADS(120), DISTANCE(9), INCOMPLETE(133);
  final int cases;
  Profile(int cases) { this.cases=cases; }
 }
 public static void main(String[] args) throws Exception {
  Class.forName("ab").getMethod("a").invoke(null);
  Field field=Class.forName("bbh").getDeclaredField("c"); field.setAccessible(true);
  Dynamic<?>[] states=(Dynamic<?>[])field.get(null);
  DataFixer fixer=(DataFixer)Class.forName("azx").getMethod("a").invoke(null);
  DSL.TypeReference type=()->"block_state";
  JsonObject result=new JsonObject();
  for(int i=0;i<states.length;i++) if(states[i]!=null) {
   Dynamic<?> state=fixer.update(type,states[i],1451,3955);
   result.add(Integer.toString(i),state.convert(JsonOps.INSTANCE).getValue());
  }
  Files.writeString(Path.of(args[0]),new Gson().toJson(result));
  if(args.length>1) captureContext(states[0].getOps(),fixer,Path.of(args[1]));
  System.out.println(result.size());System.exit(0);
 }
 private static void captureContext(DynamicOps ops,DataFixer fixer,Path output) throws Exception {
  JsonObject result=new JsonObject();
  for(Profile profile:Profile.values()) {
   JsonObject level=new JsonObject();level.addProperty("xPos",0);level.addProperty("zPos",0);
   JsonArray sections=new JsonArray();JsonObject section=new JsonObject();section.addProperty("Y",0);
   byte[] ids=new byte[4096],meta=new byte[2048];JsonArray objects=new JsonArray();
   List<String> keys=new ArrayList<>();
   int cases=profile.cases;
   for(int i=0;i<cases;i++) {
    int id,md;
    if(profile==Profile.LEAVES){id=i<16?18:161;md=i%16;keys.add("leaf:"+id+":"+md);}
    else if(profile==Profile.HEADS){id=144;int kind=i/20,sub=i%20;md=sub<16?1:sub-14;
     JsonObject te=new JsonObject();te.addProperty("id","Skull");te.addProperty("x",i%16);te.addProperty("y",i/256);te.addProperty("z",i/16%16);te.addProperty("SkullType",(byte)kind);te.addProperty("Rot",(byte)(sub%16));objects.add(te);keys.add("skull:"+kind+":"+md+":"+(sub%16));}
    else if(profile==Profile.DISTANCE){id=i==0?17:18;md=0;keys.add("distance:"+i);}
    else {int[] doors={64,71,193,194,195,196,197};id=i<112?doors[i/16]:i<128?175:144;md=i<128?i%16:i-127;keys.add("incomplete:"+id+":"+md);}
    ids[i]=(byte)id;meta[i/2]|=(byte)(md<<((i%2)*4));
   }
   JsonArray blocks=new JsonArray(),data=new JsonArray();for(byte b:ids)blocks.add(b);for(byte b:meta)data.add(b);
   section.add("Blocks",blocks);section.add("Data",data);sections.add(section);level.add("Sections",sections);
   level.add("Entities",new JsonArray());level.add("TileEntities",objects);
   JsonObject root=new JsonObject();root.add("Level",level);root.addProperty("DataVersion",1343);
   Dynamic<?> upgraded=fixer.update(()->"chunk",new Dynamic<>(JsonOps.INSTANCE,root).convert(ops),1343,3955);
   JsonObject modern=upgraded.convert(JsonOps.INSTANCE).getValue().getAsJsonObject();
   JsonObject stateData=modern.getAsJsonArray("sections").get(0).getAsJsonObject().getAsJsonObject("block_states");
   JsonArray palette=stateData.getAsJsonArray("palette"),packed=stateData.getAsJsonArray("data");int bits=Math.max(4,32-Integer.numberOfLeadingZeros(palette.size()-1)),per=64/bits;
   for(int i=0;i<cases;i++){int index=packed==null?0:(int)((packed.get(i/per).getAsLong()>>>((i%per)*bits))&((1L<<bits)-1));result.add(keys.get(i),palette.get(index));}
  }
  Field names=Class.forName("bbh").getDeclaredField("f");names.setAccessible(true);JsonObject context=new JsonObject();context.add("names",new Gson().toJsonTree(names.get(null)));context.add("states",result);Files.writeString(output,new Gson().toJson(context));
 }
}
